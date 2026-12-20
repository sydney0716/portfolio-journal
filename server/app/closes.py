from __future__ import annotations

from collections.abc import Callable, Iterator
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, date, datetime, time, timedelta
from functools import partial
from threading import BoundedSemaphore, Lock
from typing import Any
from urllib.parse import quote
from weakref import WeakValueDictionary

from yfinance.data import YfData

from .market_data import (
    _EXCHANGE_ZONES,
    _YFINANCE_ERRORS,
    MarketDataUnavailable,
    _finite_number,
)
from .market_types import _ensure_utc, last_history_session
from .models import (
    DailyMarketCloseResponse,
    MarketCloseAssetRequest,
    MarketCloseSeriesResponse,
    MarketDataClosesRequest,
    MarketDataClosesResponse,
)
from .store import MarketCloseStore
from .symbols import KoreanYahooSymbols, korean_listing_code, provider_symbols_for

_DAY = timedelta(days=1)
_MISSING_TAIL_TTL = timedelta(hours=1)


class MarketClosesService:
    def __init__(
        self,
        store: MarketCloseStore,
        *,
        enabled: bool = True,
        korean_symbols: KoreanYahooSymbols | None = None,
        now: Callable[[], datetime] | None = None,
        max_workers: int = 8,
    ) -> None:
        self._store = store
        self._enabled = enabled
        self._korean_symbols = korean_symbols
        self._now = now or (lambda: datetime.now(UTC))
        self._max_workers = min(8, max_workers)
        self._asset_slots = BoundedSemaphore(self._max_workers)
        self._lock = Lock()
        self._listing_locks: WeakValueDictionary[tuple[str, str], Lock] = (
            WeakValueDictionary()
        )
        self._missing_tails: dict[tuple[str, str, date, date], datetime] = {}

    def fetch(self, request: MarketDataClosesRequest) -> MarketDataClosesResponse:
        now = _ensure_utc(self._now())
        with self._lock:
            self._missing_tails = {
                gap: expires
                for gap, expires in self._missing_tails.items()
                if expires > now
            }
        load = partial(self._load_asset, start=request.start, now=now)
        with ThreadPoolExecutor(
            max_workers=min(self._max_workers, len(request.assets) or 1)
        ) as executor:
            results = list(executor.map(load, request.assets))
        series = []
        failed = {}
        for asset, (closes, complete) in zip(request.assets, results, strict=True):
            series.append(
                MarketCloseSeriesResponse(
                    **asset.model_dump(),
                    closes=[
                        DailyMarketCloseResponse(date=day, close=price)
                        for day, price in closes
                    ],
                )
            )
            if not complete:
                failed[asset.ticker] = None
        return MarketDataClosesResponse(series=series, failed_symbols=list(failed))

    def _load_asset(
        self, asset: MarketCloseAssetRequest, *, start: date, now: datetime
    ) -> tuple[list[tuple[date, float]], bool]:
        end = last_history_session(asset.market, now) + _DAY
        if start >= end:
            return [], True
        with self._asset_slots:
            return self._fetch_asset(asset, start, end, now)

    def _fetch_asset(
        self, asset: MarketCloseAssetRequest, start: date, end: date, now: datetime
    ) -> tuple[list[tuple[date, float]], bool]:
        currency = asset.currency.strip().upper()
        ticker = (
            asset.ticker.replace(".", "-") if asset.market == "US" else asset.ticker
        )
        symbols = provider_symbols_for(ticker, asset.market)
        for symbol in symbols:
            if self._store.market_close_coverage(symbol, currency):
                return self._fetch_symbol(
                    asset.market, symbol, currency, start, end, now
                )

        if not self._enabled:
            return [], False
        if len(symbols) > 1 and self._korean_symbols is not None:
            code = korean_listing_code(ticker)
            preferred = self._korean_symbols.resolve((code,)).get(code)
            if preferred is not None:
                symbols = (preferred,)
        for symbol in symbols:
            closes, complete = self._fetch_symbol(
                asset.market, symbol, currency, start, end, now
            )
            if closes or complete:
                return closes, complete
        return [], False

    def _fetch_symbol(
        self,
        market: str,
        symbol: str,
        currency: str,
        start: date,
        end: date,
        now: datetime,
    ) -> tuple[list[tuple[date, float]], bool]:
        with self._lock:
            key = (symbol, currency)
            lock = self._listing_locks.get(key)
            if lock is None:
                self._listing_locks[key] = lock = Lock()
        # Aliases can share storage. Read coverage after any in-flight write.
        with lock:
            coverage = self._store.market_close_coverage(symbol, currency)
            return self._fill_gaps(market, symbol, currency, start, end, now, coverage)

    def _fill_gaps(
        self,
        market: str,
        symbol: str,
        currency: str,
        start: date,
        end: date,
        now: datetime,
        coverage: list[tuple[date, date]],
    ) -> tuple[list[tuple[date, float]], bool]:
        complete = True
        latest_covered_end = max((upper for _, upper in coverage), default=start)
        for first, stop in _missing_ranges(start, end, coverage):
            if not self._enabled:
                complete = False
                break
            with self._lock:
                expires = self._missing_tails.get((symbol, currency, first, stop))
            if expires is not None and expires > _ensure_utc(self._now()):
                complete = False
                continue
            try:
                closes = _download_closes(symbol, currency, market, first, stop, now)
            except (
                *_YFINANCE_ERRORS,
                MarketDataUnavailable,
                IndexError,
                OverflowError,
            ):
                complete = False
                continue

            # A later observation bounds historical gaps. A missing tail stays
            # outside stored coverage so it can be retried after the cooldown.
            covered_end = (
                stop
                if stop <= latest_covered_end
                else (max(closes) + _DAY if closes else first)
            )
            if first < covered_end:
                self._store.save_market_closes(
                    symbol, currency, first, covered_end, closes
                )
            if covered_end < stop:
                complete = False
                with self._lock:
                    for tail_start, tail_stop in _missing_ranges(covered_end, stop, []):
                        self._missing_tails[
                            (symbol, currency, tail_start, tail_stop)
                        ] = _ensure_utc(self._now()) + _MISSING_TAIL_TTL

        return self._store.get_market_closes(symbol, currency, start, end), complete


def _missing_ranges(
    start: date, end: date, coverage: list[tuple[date, date]]
) -> Iterator[tuple[date, date]]:
    for lower, upper in [*coverage, (end, end)]:
        stop = min(lower, end)
        while start < stop and start.weekday() >= 5:
            start += _DAY
        while start < stop and (stop - _DAY).weekday() >= 5:
            stop -= _DAY
        if start < stop:
            yield start, stop
        start = max(start, upper)
        if start >= end:
            break


def _download_closes(
    symbol: str, currency: str, market: str, start: date, end: date, now: datetime
) -> dict[date, float]:
    zone = _EXCHANGE_ZONES[market]
    first = int(datetime.combine(start, time.min, zone).timestamp())
    stop = int(min(datetime.combine(end, time.min, zone), now).timestamp())
    daily = _yahoo_chart(symbol, currency, first, stop, "1d")
    timestamps = daily.get("timestamp", [])
    prices = daily["indicators"]["quote"][0].get("close", [])
    closes = {}
    for stamp, price in zip(timestamps, prices, strict=True):
        day = datetime.fromtimestamp(stamp, zone).date()
        if (
            first <= stamp < stop
            and start <= day < end
            and (valid_price := _finite_number(price)) is not None
        ):
            closes[day] = valid_price
    if not closes:
        return {}

    splits = _split_events(daily, first, stop)
    observed_at = int(now.timestamp())
    if stop < observed_at:
        # Yahoo's daily Close is already in today's share units. Request split
        # events beyond the gap with a coarse chart, without reloading daily bars.
        tail_start = int(datetime.combine(max(closes), time.min, zone).timestamp())
        tail = _yahoo_chart(symbol, currency, tail_start, observed_at, "3mo")
        splits.update(_split_events(tail, stop, observed_at))

    # A split affects prices strictly before its exchange-local effective day.
    later_splits = sorted(splits.items())
    factor = 1.0
    for day in sorted(closes, reverse=True):
        while (
            later_splits
            and datetime.fromtimestamp(later_splits[-1][0], zone).date() > day
        ):
            _, ratio = later_splits.pop()
            factor *= ratio
        price = _finite_number(closes[day] * factor)
        if price is None:
            raise MarketDataUnavailable("Invalid split-adjusted close.")
        closes[day] = price
    return closes


def _yahoo_chart(
    symbol: str, currency: str, start: int, end: int, interval: str
) -> dict[str, Any]:
    # Use yfinance's authenticated Yahoo transport. Coarse chart bars aggregate
    # prices, but the raw split events still carry their exact timestamps.
    payload = YfData().get_raw_json(
        f"https://query2.finance.yahoo.com/v8/finance/chart/{quote(symbol, safe='')}",
        params={
            "period1": start,
            "period2": end,
            "interval": interval,
            "events": "splits",
            "includePrePost": "false",
        },
        timeout=10,
    )
    chart = payload["chart"]
    result = chart["result"]
    if chart.get("error") or not result or result[0]["meta"]["currency"] != currency:
        raise MarketDataUnavailable("Yahoo closes unavailable for the listing.")
    return result[0]


def _split_events(result: dict[str, Any], start: int, end: int) -> dict[int, float]:
    splits = {}
    for event in result.get("events", {}).get("splits", {}).values():
        stamp = event["date"]
        if start <= stamp < end:
            numerator = _finite_number(event["numerator"])
            denominator = _finite_number(event["denominator"])
            if numerator is None or denominator is None:
                raise MarketDataUnavailable("Invalid Yahoo split event.")
            splits[stamp] = numerator / denominator
    return splits
