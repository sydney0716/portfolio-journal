from __future__ import annotations

import logging
import math
from collections import defaultdict
from collections.abc import Callable
from concurrent.futures import Future, ThreadPoolExecutor
from dataclasses import dataclass
from datetime import UTC, datetime, time, timedelta
from threading import Lock, Thread
from zoneinfo import ZoneInfo

import requests
import yfinance
from bs4 import BeautifulSoup
from yfinance.exceptions import YFRateLimitError

from .market_data import _YFINANCE_ERRORS, MarketDataUnavailable, _finite_number
from .models import MarketMapResponse, MarketMapSector, MarketMapTile
from .store import MarketUniverseMember, MarketUniverseStore, StoredMarketUniverse

_CONSTITUENTS_URL = "https://en.wikipedia.org/wiki/List_of_S%26P_500_companies"
_UNIVERSE_TTL = timedelta(days=7)
_UNIVERSE_RETRY_DELAY = timedelta(hours=1)
_QUOTE_TTL = timedelta(minutes=5)
_NEW_YORK = ZoneInfo("America/New_York")
_OPEN = time(9, 30)
_CLOSE = time(16)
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


class MarketMapService:
    def __init__(
        self,
        store: MarketUniverseStore,
        *,
        now: Callable[[], datetime] | None = None,
        run_build: Callable[[Callable[[], None]], None] = _start_background_build,
    ) -> None:
        self._store = store
        self._now = now or (lambda: datetime.now(UTC))
        self._run_build = run_build
        self._batch: _QuoteBatch | None = None
        self._lock = Lock()
        self._in_flight: Future[MarketMapResponse] | None = None
        self._rebuilding_universe = False
        self._universe_retry_at: datetime | None = None

    def fetch_map(self, market: str) -> MarketMapResponse:
        if market != "US":
            raise MarketDataUnavailable(_UNAVAILABLE)

        with self._lock:
            in_flight = self._in_flight
            is_leader = in_flight is None
            if in_flight is None:
                in_flight = self._in_flight = Future()
        if not is_leader:
            return in_flight.result()

        try:
            result = self._fetch_us()
            in_flight.set_result(result)
            return result
        except BaseException as error:
            in_flight.set_exception(error)
            raise
        finally:
            with self._lock:
                self._in_flight = None

    def _fetch_us(self) -> MarketMapResponse:
        universe = self._get_universe()
        now = self._now()
        session_open = _session_open(now)
        batch = self._batch
        if batch is None or (
            session_open is not None
            and (
                batch.requested_at < session_open
                or now - batch.requested_at >= _QUOTE_TTL
                or batch.universe_built_at != universe.built_at
            )
        ):
            batch = self._batch = _QuoteBatch(
                requested_at=now,
                universe_built_at=universe.built_at,
                sectors=_fetch_sectors(universe.members),
                as_of=self._now(),
            )
        return MarketMapResponse(
            market="US",
            as_of=batch.as_of,
            is_open=_session_open(self._now()) is not None,
            sectors=batch.sectors,
        )

    def _get_universe(self) -> StoredMarketUniverse:
        with self._lock:
            # Keep the snapshot and scheduling decision together as a build finishes.
            universe = self._store.get_market_universe("US")
            now = self._now()
            stale = universe is None or now - universe.built_at > _UNIVERSE_TTL
            start_build = (
                stale
                and not self._rebuilding_universe
                and (self._universe_retry_at is None or now >= self._universe_retry_at)
            )
            if start_build:
                self._rebuilding_universe = True

        if start_build:
            try:
                self._run_build(self._rebuild_universe)
            except Exception:
                self._record_rebuild_failure()
                _logger.exception("Could not start US market map universe rebuild")
        if universe is None:
            raise MarketDataUnavailable(_UNAVAILABLE)
        return universe

    def _rebuild_universe(self) -> None:
        try:
            members = _build_universe()
            self._store.upsert_market_universe(
                StoredMarketUniverse("US", self._now(), members)
            )
        except Exception:
            self._record_rebuild_failure()
            _logger.exception("US market map universe rebuild failed")
        else:
            with self._lock:
                self._universe_retry_at = None
                self._rebuilding_universe = False

    def _record_rebuild_failure(self) -> None:
        with self._lock:
            self._universe_retry_at = self._now() + _UNIVERSE_RETRY_DELAY
            self._rebuilding_universe = False


def _session_open(now: datetime) -> datetime | None:
    local = now.astimezone(_NEW_YORK)
    if local.weekday() < 5 and _OPEN <= local.time() < _CLOSE:
        return datetime.combine(local.date(), _OPEN, _NEW_YORK).astimezone(UTC)
    return None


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


def _build_universe() -> tuple[MarketUniverseMember, ...]:
    try:
        constituents = _load_constituents()
        symbols = [_yahoo_symbol(stock.ticker) for stock in constituents]
        # yfinance does not include capitalization in its batched history download.
        with ThreadPoolExecutor(max_workers=8) as executor:
            pending = [executor.submit(_load_market_cap, symbol) for symbol in symbols]
            try:
                caps = [future.result() for future in pending]
            except YFRateLimitError:
                for future in pending:
                    future.cancel()
                raise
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

    sectors: dict[str, list[MarketUniverseMember]] = defaultdict(list)
    for member in sorted(
        by_issuer.values(), key=lambda stock: (-stock.market_cap, stock.ticker)
    ):
        tiles = sectors[member.sector]
        if len(tiles) < 15:
            tiles.append(member)
    if not sectors:
        raise MarketDataUnavailable(_UNAVAILABLE)
    return tuple(member for tiles in sectors.values() for member in tiles)


def _fetch_sectors(members: tuple[MarketUniverseMember, ...]) -> list[MarketMapSector]:
    try:
        frame = yfinance.download(
            [_yahoo_symbol(member.ticker) for member in members],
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
    tiles_by_sector: dict[str, list[MarketMapTile]] = defaultdict(list)
    for member in members:
        symbol = _yahoo_symbol(member.ticker)
        price = _finite_number(latest.get(symbol))
        previous_close = _finite_number(previous.get(symbol))
        if price is None or previous_close is None:
            continue
        change = price / previous_close - 1
        if math.isfinite(change):
            tiles_by_sector[member.sector].append(
                MarketMapTile(
                    ticker=member.ticker,
                    name=member.name,
                    market_cap=member.market_cap,
                    price=price,
                    change_percent=change,
                    currency="USD",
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
    return sorted(sectors, key=lambda sector: (-sector.market_cap, sector.name))
