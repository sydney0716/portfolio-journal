"""Maintain daily history for the ledger and shared market symbols."""

from __future__ import annotations

import logging
from collections import defaultdict
from collections.abc import Callable
from dataclasses import replace
from datetime import UTC, date, datetime, time, timedelta
from itertools import batched
from math import ceil
from threading import Event, get_ident

import yfinance

from .market_data import (
    _YFINANCE_ERRORS,
    MarketDataUnavailable,
    _collect_upbit_daily_candles,
    _finite_number,
    _load_yfinance_daily_candles,
    _provider_candle_from_yfinance_row,
)
from .market_map import _load_constituents, _yahoo_symbol
from .market_types import ProviderCandle, last_history_session
from .store import ApplicationStore, HistoryCoverage, HistoryTarget
from .symbols import (
    KoreanYahooSymbols,
    korean_listing_code,
    provider_symbols_for,
    upbit_history_symbol,
)
from .toss import TossClient, TossUnavailable

_RETRY_DELAY = timedelta(hours=6)
_FULL_PAUSE_SECONDS = 2
_POLL_SECONDS = 60
_TOP_UP_DAYS = 10
_BATCH_SIZE = 50
_logger = logging.getLogger(__name__)

_INDICATORS = (
    ("^GSPC", "US", "USD"),
    ("^IXIC", "US", "USD"),
    ("^KS11", "KR", "KRW"),
    ("^KQ11", "KR", "KRW"),
    ("KRW=X", "FX", "KRW"),
)
# The dashboard compares the portfolio with these funds, dividends included.
_BENCHMARKS = ("SPY", "ONEQ", "AGG")


def _top_korean_stocks(toss: TossClient) -> list[str]:
    caps: dict[str, float] = {}
    for sector in toss.sectors():
        if sector.depth == 0:
            for stock in toss.sector_stocks(sector.sector_id, "KR"):
                cap = _finite_number(stock.market_capitalization)
                if cap is not None:
                    code = korean_listing_code(stock.symbol)
                    caps[code] = max(caps.get(code, 0), cap)
    if not caps:
        raise MarketDataUnavailable("Korean archive universe is unavailable.")
    return sorted(caps, key=lambda code: (-caps[code], code))[:50]


def discover_targets(
    store: ApplicationStore,
    owner_id: str,
    toss: TossClient | None,
    korea: KoreanYahooSymbols | None,
) -> tuple[list[HistoryTarget], bool]:
    targets: dict[tuple[str, str, bool], HistoryTarget] = {}
    korean: dict[str, str] = {}

    def add(
        provider: str, symbol: str, adjusted: bool, market: str, currency: str
    ) -> None:
        targets[provider, symbol, adjusted] = HistoryTarget(
            provider, symbol, adjusted, market, currency
        )

    for symbol, market, currency in _INDICATORS:
        add("yfinance", symbol, False, market, currency)
    for symbol in _BENCHMARKS:
        add("yfinance", symbol, True, "US", "USD")
    complete = True
    try:
        constituents = _load_constituents()
        if not constituents:
            raise MarketDataUnavailable("S&P 500 archive universe is unavailable.")
    except (*_YFINANCE_ERRORS, MarketDataUnavailable):
        complete = False
    else:
        for stock in constituents:
            add("yfinance", _yahoo_symbol(stock.ticker), True, "US", "USD")

    stored = store.get(owner_id)
    for asset in stored.ledger.get("assets", []) if stored else ():
        ticker = asset["ticker"]
        currency = asset["currency"]
        if asset["type"] == "crypto":
            symbol = upbit_history_symbol(ticker, currency)
            if symbol:
                add("upbit", symbol, False, "CRYPTO", currency)
        elif asset["type"] in {"stock", "etf"}:
            market = asset["market"].upper()
            if market == "KR" and korea is not None:
                korean[korean_listing_code(ticker)] = currency
            else:
                for symbol in provider_symbols_for(ticker, market):
                    if market != "KR":
                        symbol = _yahoo_symbol(symbol)
                    add(
                        "yfinance",
                        symbol,
                        True,
                        "KR" if market == "KR" else "US",
                        currency,
                    )

    if toss is not None and korea is not None:
        try:
            for code in _top_korean_stocks(toss):
                korean.setdefault(code, "KRW")
        except (TossUnavailable, MarketDataUnavailable):
            complete = False
        listed = korea.resolve(korean)
        if len(listed) != len(korean):
            complete = False
        for code, symbol in listed.items():
            add("yfinance", symbol, True, "KR", korean[code])
    return list(targets.values()), complete


class HistoryArchiveWorker:
    def __init__(
        self,
        store: ApplicationStore,
        owner_id: str,
        *,
        toss: TossClient | None = None,
        korean_symbols: KoreanYahooSymbols | None = None,
        now: Callable[[], datetime] | None = None,
    ) -> None:
        self._store = store
        self._owner_id = owner_id
        self._toss = toss
        self._korea = korean_symbols or (KoreanYahooSymbols(toss) if toss else None)
        self._now = now or (lambda: datetime.now(UTC))
        self._next_discovery: datetime | None = None

    def run(self, stop: Event) -> None:
        worker_thread = get_ident()
        yahoo_logger = logging.getLogger("yfinance")

        def other_threads(record: logging.LogRecord) -> bool:
            # yfinance logs failed request symbols, which can identify ledger assets.
            return record.thread != worker_thread

        yahoo_logger.addFilter(other_threads)
        try:
            while not stop.is_set():
                try:
                    self.run_once(stop)
                except Exception:  # noqa: BLE001 - keep the worker alive and redact provider errors
                    _logger.warning("Market history archive pass failed.")
                stop.wait(_POLL_SECONDS)
        finally:
            yahoo_logger.removeFilter(other_threads)

    def run_once(self, stop: Event) -> None:
        now = self._now()
        if self._next_discovery is None or now >= self._next_discovery:
            targets, complete = discover_targets(
                self._store, self._owner_id, self._toss, self._korea
            )
            self._store.set_history_targets(targets, complete=complete)
            self._next_discovery = (
                datetime.combine(
                    now.astimezone(UTC).date() + timedelta(days=1), time.min, UTC
                )
                if complete
                else now + _RETRY_DELAY
            )

        # Plan all work from a single metadata snapshot. Candle lists are scoped to one download.
        coverage = self._store.history_targets()
        covered = [row for row in coverage if row.last_full_at is not None]
        self._top_ups(covered, now, stop)
        # Reload rows after top-ups so rolling downloads cannot overwrite newer coverage metadata.
        coverage = self._store.history_targets()
        today = self._now().astimezone(UTC).date()
        covered_stocks = [
            row
            for row in coverage
            if row.target.adjusted and row.last_full_at is not None
        ]
        rolling = self._rolling_targets(covered_stocks, today, self._now())
        pending = [
            row
            for row in coverage
            if row.last_full_at is None
            and (row.retry_at is None or row.retry_at <= self._now())
        ]
        for row in rolling:
            if stop.is_set():
                return
            self._full_download(row, rolling_day=today)
            if stop.wait(_FULL_PAUSE_SECONDS):
                return
        for row in pending:
            if stop.is_set():
                return
            self._full_download(row)
            if stop.wait(_FULL_PAUSE_SECONDS):
                return

    @staticmethod
    def _rolling_targets(
        covered: list[HistoryCoverage], today: date, now: datetime
    ) -> list[HistoryCoverage]:
        retries = [
            row
            for row in covered
            if row.last_rolling == today
            and row.last_error == "rolling-download"
            and row.retry_at is not None
            and row.retry_at <= now
        ]
        due = [
            row
            for row in covered
            if row.last_rolling != today
            and row.last_full_at.astimezone(UTC).date() != today
            and (row.retry_at is None or row.retry_at <= now)
        ]
        due.sort(key=lambda row: (row.last_full_at, row.target.symbol))
        used = sum(row.last_rolling == today for row in covered)
        return [*retries, *due[: max(0, ceil(len(covered) / 7) - used)]]

    def _full_download(
        self, row: HistoryCoverage, rolling_day: date | None = None
    ) -> None:
        target = row.target
        limit = last_history_session(target.market, self._now())
        try:
            if target.provider == "upbit":
                candles = _collect_upbit_daily_candles(
                    target.symbol,
                    None,
                    datetime.combine(limit + timedelta(days=1), time.min, UTC),
                )
            else:
                candles = _load_yfinance_daily_candles(
                    target.symbol, "ALL", "1d", target.adjusted
                )
            completed = [bar for bar in candles if bar.time.date() <= limit]
        except (*_YFINANCE_ERRORS, MarketDataUnavailable):
            completed = []
        self._save(row, completed, rolling_day=rolling_day, full=True)

    def _top_ups(
        self, covered: list[HistoryCoverage], now: datetime, stop: Event
    ) -> None:
        batches: dict[tuple[date, bool], list[HistoryCoverage]] = defaultdict(list)
        for row in covered:
            if stop.is_set():
                return
            if row.last_error == "rolling-download" or (
                row.retry_at is not None and row.retry_at > now
            ):
                continue
            session = last_history_session(row.target.market, now, top_up=True)
            if row.last_top_up is not None and row.last_top_up >= session:
                continue
            if (
                row.last_full_at is not None
                and row.last_date is not None
                and row.last_date >= session
            ):
                continue
            if (
                row.last_date is not None
                and (session - row.last_date).days > _TOP_UP_DAYS
            ):
                # A ten-day fetch cannot close this gap after an extended outage.
                self._full_download(row)
                if stop.wait(_FULL_PAUSE_SECONDS):
                    return
                continue
            if row.target.provider == "upbit":
                self._top_up_batch((row,), session)
            else:
                batches[session, row.target.adjusted].append(row)
        for (session, _), rows in batches.items():
            for batch in batched(rows, _BATCH_SIZE):
                if stop.is_set():
                    return
                self._top_up_batch(batch, session)

    def _top_up_batch(self, batch: tuple[HistoryCoverage, ...], session: date) -> None:
        target = batch[0].target
        try:
            if target.provider == "upbit":
                data = {
                    target.symbol: _collect_upbit_daily_candles(
                        target.symbol,
                        _TOP_UP_DAYS,
                        datetime.combine(session + timedelta(days=1), time.min, UTC),
                    )
                }
            else:
                data = _download_top_up(batch, session)
        except (*_YFINANCE_ERRORS, MarketDataUnavailable):
            data = {}
        earliest = session - timedelta(days=_TOP_UP_DAYS - 1)
        for row in batch:
            completed = [
                bar
                for bar in data.get(row.target.symbol, ())
                if earliest <= bar.time.date() <= session
            ]
            self._save(row, completed, top_up=session)

    def _save(
        self,
        row: HistoryCoverage,
        candles: list[ProviderCandle],
        *,
        full: bool = False,
        rolling_day: date | None = None,
        top_up: date | None = None,
    ) -> None:
        now = self._now()
        if rolling_day is not None:
            row = replace(row, last_rolling=rolling_day)
        if candles:
            first = min(bar.time.date() for bar in candles)
            last = max(bar.time.date() for bar in candles)
            updated = replace(
                row,
                first_date=min(row.first_date, first) if row.first_date else first,
                last_date=max(row.last_date, last) if row.last_date else last,
                last_full_at=now if full else row.last_full_at,
                last_top_up=top_up if top_up else row.last_top_up,
                last_error=None,
                retry_at=None,
            )
        else:
            error = (
                "rolling-download"
                if rolling_day is not None
                else "full-download"
                if full
                else "top-up"
            )
            updated = replace(row, last_error=error, retry_at=now + _RETRY_DELAY)
        self._store.save_history_coverage(updated, candles=candles, fetched_at=now)


def _download_top_up(
    batch: tuple[HistoryCoverage, ...], session: date
) -> dict[str, list[ProviderCandle]]:
    symbols = [row.target.symbol for row in batch]
    frame = yfinance.download(
        symbols,
        start=(session - timedelta(days=_TOP_UP_DAYS - 1)).isoformat(),
        end=(session + timedelta(days=1)).isoformat(),
        interval="1d",
        auto_adjust=batch[0].target.adjusted,
        threads=False,
        progress=False,
        group_by="ticker",
        multi_level_index=True,
    )
    return {
        symbol: [
            candle
            for index, row in series.iterrows()
            if (candle := _provider_candle_from_yfinance_row(index, row)) is not None
        ]
        for symbol in symbols
        if (series := frame.get(symbol)) is not None
    }
