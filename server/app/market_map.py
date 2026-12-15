from __future__ import annotations

import logging
import math
import re
from collections import defaultdict
from collections.abc import Callable, Iterable
from concurrent.futures import Future, ThreadPoolExecutor
from dataclasses import dataclass, field, replace
from datetime import UTC, date, datetime, time, timedelta
from threading import Lock, Thread
from zoneinfo import ZoneInfo

import requests
import yfinance
from bs4 import BeautifulSoup
from yfinance.exceptions import YFRateLimitError

from .kr_sector_groups import GROUP_BY_SECTOR, GROUP_ORDER, GROUP_OVERRIDES, OTHER_GROUP
from .market_data import _YFINANCE_ERRORS, MarketDataUnavailable, _finite_number
from .models import MarketMapResponse, MarketMapSector, MarketMapTile
from .store import MarketUniverseMember, MarketUniverseStore, StoredMarketUniverse
from .symbol_search import _KOREAN_SUFFIXES, _text
from .toss import TossClient, TossUnavailable

_CONSTITUENTS_URL = "https://en.wikipedia.org/wiki/List_of_S%26P_500_companies"
_UNIVERSE_TTL = timedelta(days=7)
_UNIVERSE_RETRY_DELAY = timedelta(hours=1)
_QUOTE_TTL = timedelta(minutes=5)
_UNAVAILABLE = "Market map data is unavailable."
_logger = logging.getLogger(__name__)


def _start_background_build(build: Callable[[], None]) -> None:
    Thread(target=build, name="market-map-universe", daemon=True).start()


@dataclass(frozen=True)
class _Constituent:
    ticker: str
    name: str
    sector: str
    cik: str


@dataclass(frozen=True)
class _QuoteBatch:
    requested_at: datetime
    as_of: datetime
    universe_built_at: datetime
    sectors: list[MarketMapSector]


@dataclass
class _MarketState:
    code: str
    currency: str
    zone: ZoneInfo
    opens_at: time
    closes_at: time
    lock: Lock = field(default_factory=Lock)
    batch: _QuoteBatch | None = None
    in_flight: Future[MarketMapResponse] | None = None
    rebuilding_universe: bool = False
    universe_retry_at: datetime | None = None
    previous_closes: dict[str, tuple[date, float]] = field(default_factory=dict)

    def session_open(self, now: datetime) -> datetime | None:
        local = now.astimezone(self.zone)
        if local.weekday() < 5 and self.opens_at <= local.time() < self.closes_at:
            return datetime.combine(local.date(), self.opens_at, self.zone).astimezone(
                UTC
            )
        return None


class MarketMapService:
    def __init__(
        self,
        store: MarketUniverseStore,
        *,
        toss: TossClient | None = None,
        now: Callable[[], datetime] | None = None,
        run_build: Callable[[Callable[[], None]], None] = _start_background_build,
    ) -> None:
        self._store = store
        self._toss = toss
        self._now = now or (lambda: datetime.now(UTC))
        self._run_build = run_build
        self._markets = {
            "US": _MarketState(
                "US", "USD", ZoneInfo("America/New_York"), time(9, 30), time(16)
            ),
            "KR": _MarketState(
                "KR", "KRW", ZoneInfo("Asia/Seoul"), time(9), time(15, 30)
            ),
        }

    def fetch_map(self, market: str) -> MarketMapResponse:
        state = self._markets.get(market)
        if state is None:
            raise MarketDataUnavailable(_UNAVAILABLE)

        with state.lock:
            in_flight = state.in_flight
            is_leader = in_flight is None
            if in_flight is None:
                in_flight = state.in_flight = Future()
        if not is_leader:
            return in_flight.result()

        try:
            result = self._fetch_market(state)
            in_flight.set_result(result)
            return result
        except BaseException as error:
            in_flight.set_exception(error)
            raise
        finally:
            with state.lock:
                state.in_flight = None

    def _fetch_market(self, state: _MarketState) -> MarketMapResponse:
        universe = self._get_universe(state)
        now = self._now()
        session_open = state.session_open(now)
        batch = state.batch
        if batch is None or (
            session_open is not None
            and (
                batch.requested_at < session_open
                or now - batch.requested_at >= _QUOTE_TTL
                or batch.universe_built_at != universe.built_at
            )
        ):
            batch = state.batch = _QuoteBatch(
                requested_at=now,
                universe_built_at=universe.built_at,
                sectors=self._fetch_sectors(state, universe, now),
                as_of=self._now(),
            )
        return MarketMapResponse(
            market=state.code,
            as_of=batch.as_of,
            is_open=state.session_open(self._now()) is not None,
            sectors=batch.sectors,
        )

    def _get_universe(self, state: _MarketState) -> StoredMarketUniverse:
        with state.lock:
            # Keep the snapshot and scheduling decision together as a build finishes.
            universe = self._store.get_market_universe(state.code)
            if (
                universe is not None
                and universe.source == "toss"
                and (
                    state.code != "KR"
                    or any(
                        member.sector not in GROUP_ORDER for member in universe.members
                    )
                )
            ):
                # Replace incompatible universes left by deployments of 11b.
                universe = None
            now = self._now()
            stale = universe is None or now - universe.built_at > _UNIVERSE_TTL
            retry_toss = (
                state.code == "KR"
                and self._toss is not None
                and universe is not None
                and universe.source == "yahoo"
                and now - universe.built_at >= _UNIVERSE_RETRY_DELAY
            )
            start_build = (
                (stale or retry_toss)
                and not state.rebuilding_universe
                and (state.universe_retry_at is None or now >= state.universe_retry_at)
            )
            if start_build:
                state.rebuilding_universe = True

        if start_build:
            try:
                self._run_build(lambda: self._rebuild_universe(state))
            except Exception:
                self._record_rebuild_failure(state)
                _logger.exception(
                    "Could not start %s market map universe rebuild", state.code
                )
        if universe is None:
            raise MarketDataUnavailable(_UNAVAILABLE)
        return universe

    def _rebuild_universe(self, state: _MarketState) -> None:
        try:
            self._store.upsert_market_universe(self._build_universe(state.code))
        except Exception:
            self._record_rebuild_failure(state)
            _logger.exception("%s market map universe rebuild failed", state.code)
        else:
            with state.lock:
                state.universe_retry_at = None
                state.rebuilding_universe = False

    def _record_rebuild_failure(self, state: _MarketState) -> None:
        with state.lock:
            state.universe_retry_at = self._now() + _UNIVERSE_RETRY_DELAY
            state.rebuilding_universe = False

    def _build_universe(self, market: str) -> StoredMarketUniverse:
        if market == "KR" and self._toss is not None:
            try:
                members = _build_toss_kr_universe(self._toss)
            except (TossUnavailable, MarketDataUnavailable):
                pass
            else:
                return StoredMarketUniverse(market, self._now(), members, "toss")
        members = _build_kr_universe() if market == "KR" else _build_us_universe()
        return StoredMarketUniverse(market, self._now(), members)

    def _fetch_sectors(
        self, state: _MarketState, universe: StoredMarketUniverse, now: datetime
    ) -> list[MarketMapSector]:
        if state.code == "KR" and self._toss is not None:
            try:
                quotes = _fetch_toss_quotes(self._toss, state, universe, now)
            except TossUnavailable:
                pass
            else:
                if quotes:
                    return _map_sectors(universe, state.currency, quotes)
        return _fetch_yahoo_sectors(universe, state.currency)


def _build_toss_kr_universe(toss: TossClient) -> tuple[MarketUniverseMember, ...]:
    assignments: dict[str, tuple[float, MarketUniverseMember]] = {}
    unknown_sectors: set[str] = set()
    for sector in sorted(toss.sectors(), key=lambda sector: sector.sector_id):
        if sector.depth != 0:
            continue
        group = GROUP_BY_SECTOR.get(sector.name, OTHER_GROUP)
        if group == OTHER_GROUP and sector.name not in unknown_sectors:
            _logger.warning(
                "Unmapped Toss sector %r assigned to %s", sector.name, OTHER_GROUP
            )
            unknown_sectors.add(sector.name)
        # Toss's sector stocks endpoint returns common shares, including subsectors.
        stocks = {
            stock.symbol: stock
            for stock in toss.sector_stocks(sector.sector_id, "KR")
            if _finite_number(stock.market_capitalization) is not None
        }
        sector_cap = sum(stock.market_capitalization for stock in stocks.values())
        for stock in stocks.values():
            previous = assignments.get(stock.symbol)
            if previous is None or sector_cap > previous[0]:
                assignments[stock.symbol] = (
                    sector_cap,
                    MarketUniverseMember(
                        stock.symbol,
                        stock.name,
                        group,
                        stock.market_capitalization,
                    ),
                )
    members = _top_members_by_sector(
        replace(member, sector=GROUP_OVERRIDES[member.ticker])
        if member.ticker in GROUP_OVERRIDES
        else member
        for _, member in assignments.values()
    )
    return tuple(sorted(members, key=lambda member: GROUP_ORDER[member.sector]))


def _fetch_toss_quotes(
    toss: TossClient, state: _MarketState, universe: StoredMarketUniverse, now: datetime
) -> dict[str, tuple[float, float]]:
    symbols = {
        member.ticker: member.ticker.split(".")[0] for member in universe.members
    }
    prices = toss.prices(symbols.values())
    trade_days = {
        symbol: (quote.timestamp or now).astimezone(state.zone).date()
        for symbol in symbols.values()
        if (quote := prices.get(symbol)) is not None
        and quote.currency == state.currency
        and _finite_number(quote.last_price) is not None
    }
    closes = {
        symbol: cached
        for symbol, cached in state.previous_closes.items()
        if trade_days.get(symbol) == cached[0]
    }

    def previous_close(symbol: str) -> tuple[str, float | None]:
        day = trade_days[symbol]
        for candle in toss.daily_candles(symbol, 2):
            if candle.timestamp.date() < day and candle.currency == state.currency:
                close = _finite_number(candle.close_price)
                if close is not None:
                    return symbol, close
        return symbol, None

    missing_closes = (symbol for symbol in trade_days if symbol not in closes)
    for symbol, close in _load_in_parallel(previous_close, missing_closes):
        if close is not None:
            closes[symbol] = (trade_days[symbol], close)
    state.previous_closes = closes
    return {
        ticker: (prices[symbol].last_price, closes[symbol][1])
        for ticker, symbol in symbols.items()
        if symbol in closes
    }


def _yahoo_symbol(ticker: str) -> str:
    return ticker.replace(".", "-")


def _load_constituents() -> list[_Constituent]:
    response = requests.get(
        _CONSTITUENTS_URL,
        headers={"User-Agent": "PortfolioJournal/1.0 (S&P 500 market map)"},
        timeout=15,
    )
    response.raise_for_status()
    table = BeautifulSoup(response.content, "html.parser").find(
        "table", id="constituents"
    )
    if table is None:
        raise MarketDataUnavailable(_UNAVAILABLE)
    rows = iter(table.find_all("tr"))
    header = [
        " ".join(cell.get_text(" ", strip=True).split())
        for cell in next(rows, table).find_all("th")
    ]
    columns = [
        header.index(label) for label in ("Symbol", "Security", "GICS Sector", "CIK")
    ]
    constituents = []
    for row in rows:
        cells = [cell.get_text(strip=True) for cell in row.find_all("td")]
        if len(cells) > max(columns):
            ticker, name, sector, cik = (cells[column] for column in columns)
            if ticker and name and sector and cik.isdecimal():
                constituents.append(_Constituent(ticker, name, sector, cik))
    return constituents


def _load_market_cap(symbol: str) -> float | None:
    try:
        return _finite_number(yfinance.Ticker(symbol).fast_info["market_cap"])
    except YFRateLimitError:
        raise
    except _YFINANCE_ERRORS:
        return None


def _load_in_parallel[T](load: Callable[[str], T], symbols: Iterable[str]) -> list[T]:
    with ThreadPoolExecutor(max_workers=8) as executor:
        pending = [executor.submit(load, symbol) for symbol in symbols]
        try:
            return [future.result() for future in pending]
        except Exception:
            for future in pending:
                future.cancel()
            raise


def _build_us_universe() -> tuple[MarketUniverseMember, ...]:
    try:
        constituents = _load_constituents()
        # yfinance does not include capitalization in its batched history download.
        caps = _load_in_parallel(
            _load_market_cap, (_yahoo_symbol(stock.ticker) for stock in constituents)
        )
    except _YFINANCE_ERRORS as error:
        raise MarketDataUnavailable(_UNAVAILABLE) from error

    by_issuer: dict[str, MarketUniverseMember] = {}
    for stock, cap in zip(constituents, caps, strict=True):
        if cap is None:
            continue
        previous = by_issuer.get(stock.cik)
        if previous is None or (cap, stock.ticker) > (
            previous.market_cap,
            previous.ticker,
        ):
            by_issuer[stock.cik] = MarketUniverseMember(
                stock.ticker, stock.name, stock.sector, cap
            )
    return _top_members_by_sector(by_issuer.values())


def _build_kr_universe() -> tuple[MarketUniverseMember, ...]:
    query = yfinance.EquityQuery(
        "and",
        [
            yfinance.EquityQuery("eq", ["region", "kr"]),
            yfinance.EquityQuery("is-in", ["exchange", *_KOREAN_SUFFIXES]),
        ],
    )
    screen = yfinance.screen(
        query, size=250, sortField="intradaymarketcap", sortAsc=False
    )
    candidates = []
    for quote in screen["quotes"][:250]:
        symbol = _text(quote, "symbol").upper()
        suffix = _KOREAN_SUFFIXES.get(_text(quote, "exchange"))
        if suffix is None or not symbol.endswith(suffix):
            continue
        ticker = symbol.removesuffix(suffix)
        cap = _finite_number(quote.get("marketCap"))
        if cap is None or re.fullmatch(r"[0-9]{5}0", ticker) is None:
            continue
        name = _text(quote, "shortName") or _text(quote, "longName") or ticker
        candidates.append((symbol, name, cap))

    sectors = _load_in_parallel(
        _load_kr_sector, (symbol for symbol, _, _ in candidates)
    )
    return _top_members_by_sector(
        MarketUniverseMember(symbol, name, sector, cap)
        for (symbol, name, cap), sector in zip(candidates, sectors, strict=True)
    )


def _load_kr_sector(symbol: str) -> str:
    return _text(yfinance.Ticker(symbol).info, "sector") or "Other"


def _top_members_by_sector(
    members: Iterable[MarketUniverseMember],
) -> tuple[MarketUniverseMember, ...]:
    sectors: dict[str, list[MarketUniverseMember]] = defaultdict(list)
    for member in sorted(members, key=lambda stock: (-stock.market_cap, stock.ticker)):
        tiles = sectors[member.sector]
        if len(tiles) < 15:
            tiles.append(member)
    if not sectors:
        raise MarketDataUnavailable(_UNAVAILABLE)
    return tuple(member for tiles in sectors.values() for member in tiles)


def _yahoo_quote_symbols(ticker: str, market: str) -> tuple[str, ...]:
    if market != "KR":
        return (_yahoo_symbol(ticker),)
    if "." in ticker:
        return (ticker,)
    # The Toss sector feed doesn't identify the exchange for Korean stocks.
    return tuple(ticker + suffix for suffix in _KOREAN_SUFFIXES.values())


def _fetch_yahoo_sectors(
    universe: StoredMarketUniverse, currency: str
) -> list[MarketMapSector]:
    symbol_options = {
        member.ticker: _yahoo_quote_symbols(member.ticker, universe.market)
        for member in universe.members
    }
    symbols = list(
        dict.fromkeys(
            symbol for options in symbol_options.values() for symbol in options
        )
    )
    try:
        frame = yfinance.download(
            symbols,
            period="5d",
            interval="1d",
            auto_adjust=False,
            prepost=False,
            progress=False,
            threads=8,
            multi_level_index=True,
        )
        closes = frame.get("Close")
    except _YFINANCE_ERRORS as error:
        raise MarketDataUnavailable(_UNAVAILABLE) from error
    if closes is None:
        return []
    sessions = closes.dropna(how="all").sort_index().tail(2).to_dict("records")
    if len(sessions) < 2:
        return []

    previous, latest = sessions
    quotes = {}
    for ticker, options in symbol_options.items():
        for symbol in options:
            price = _finite_number(latest.get(symbol))
            previous_close = _finite_number(previous.get(symbol))
            if price is not None and previous_close is not None:
                quotes[ticker] = price, previous_close
                break
    return _map_sectors(universe, currency, quotes)


def _map_sectors(
    universe: StoredMarketUniverse,
    currency: str,
    quotes: dict[str, tuple[float, float]],
) -> list[MarketMapSector]:
    tiles_by_sector: dict[str, list[MarketMapTile]] = defaultdict(list)
    for member in universe.members:
        if (quote := quotes.get(member.ticker)) is None:
            continue
        price, previous_close = quote
        change = price / previous_close - 1
        if math.isfinite(change):
            tiles_by_sector[member.sector].append(
                MarketMapTile(
                    ticker=member.ticker.split(".")[0]
                    if universe.market == "KR"
                    else member.ticker,
                    name=member.name,
                    market_cap=member.market_cap,
                    price=price,
                    change_percent=change,
                    currency=currency,
                )
            )
    sectors = [
        MarketMapSector(
            name=name,
            market_cap=sum(tile.market_cap for tile in tiles),
            tiles=sorted(tiles, key=lambda tile: (-tile.market_cap, tile.ticker)),
        )
        for name, tiles in tiles_by_sector.items()
    ]
    if universe.market == "KR" and universe.source == "toss":
        return sorted(sectors, key=lambda sector: GROUP_ORDER[sector.name])
    return sorted(sectors, key=lambda sector: (-sector.market_cap, sector.name))
