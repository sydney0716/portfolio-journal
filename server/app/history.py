from __future__ import annotations

from collections.abc import Callable, Iterable, Mapping
from dataclasses import replace
from datetime import UTC, date, datetime, time, timedelta
from threading import Lock
from zoneinfo import ZoneInfo

import yfinance

from .market_data import (
    _YFINANCE_ERRORS,
    MarketDataProvider,
    MarketDataUnavailable,
    _finite_number,
    _provider_candle_from_yfinance_row,
)
from .market_types import (
    HISTORY_RANGE_DAYS,
    PreviousCloseQuery,
    ProviderCandle,
    _ensure_utc,
    last_history_session,
)
from .models import (
    DailyMarketCandleResponse,
    MarketDataHistoryRequest,
    MarketDataHistoryResponse,
    MarketHistoryFreshnessResponse,
)
from .store import (
    HISTORY_ARCHIVE_RANGE,
    HistoryArchiveStore,
    MarketCandleStore,
    StoredMarketCandleBatch,
)

_HISTORY_CACHE_TTL = timedelta(hours=12)
_PREVIOUS_CLOSE_RANGE = "previous-close"
_CLOSE_LOOKBACK = timedelta(days=14)


class MarketPreviousCloses:
    def __init__(
        self, store: MarketCandleStore, *, now: Callable[[], datetime] | None = None
    ) -> None:
        self._store = store
        self._now = now or (lambda: datetime.now(UTC))
        self._lock = Lock()
        self._recent: dict[tuple[str, str, bool], tuple[date, float]] = {}

    def load(
        self, queries: Iterable[PreviousCloseQuery]
    ) -> dict[PreviousCloseQuery, float]:
        closes = {}
        missing: dict[bool, list[PreviousCloseQuery]] = {}
        with self._lock:
            for query in dict.fromkeys(queries):
                key = (query.symbol, query.currency, query.adjusted)
                known = self._recent.get(key)
                if known is not None and known[0] == query.session_date:
                    closes[query] = known[1]
                    continue
                prior_day = _previous_weekday(query.session_date)
                batch = self._store.get_market_candles(
                    provider="yfinance",
                    provider_symbols=(query.symbol,),
                    interval="1d",
                    adjusted=query.adjusted,
                    range_name=None,
                    start_time=datetime.combine(prior_day, time.min, UTC),
                    min_fetched_at=_session_close(query.symbol, prior_day),
                )
                candle = (
                    _prior_candle(batch.candles, query.session_date) if batch else None
                )
                if candle is not None:
                    closes[query] = candle.close
                else:
                    missing.setdefault(query.adjusted, []).append(query)

            for adjusted, requests in missing.items():
                symbols = tuple(dict.fromkeys(query.symbol for query in requests))
                try:
                    batches = _download_daily_candles(symbols, adjusted)
                except _YFINANCE_ERRORS:
                    continue
                fetched_at = _ensure_utc(self._now())
                for query in requests:
                    candle = _prior_candle(
                        batches.get(query.symbol, ()), query.session_date
                    )
                    if candle is None:
                        continue
                    self._store.upsert_market_candles(
                        provider="yfinance",
                        provider_symbol=query.symbol,
                        interval="1d",
                        adjusted=adjusted,
                        range_name=_PREVIOUS_CLOSE_RANGE,
                        currency=query.currency,
                        candles=[candle],
                        fetched_at=fetched_at,
                    )
                    closes[query] = candle.close
            for query, close in closes.items():
                key = (query.symbol, query.currency, query.adjusted)
                self._recent[key] = (query.session_date, close)
        return closes


def _prior_candle(
    candles: Iterable[ProviderCandle], session_date: date
) -> ProviderCandle | None:
    return max(
        (
            candle
            for candle in candles
            if session_date - _CLOSE_LOOKBACK <= candle.time.date() < session_date
            and _finite_number(candle.close) is not None
        ),
        key=lambda candle: candle.time,
        default=None,
    )


def _previous_weekday(day: date) -> date:
    candidate = day - timedelta(days=1)
    while candidate.weekday() >= 5:
        candidate -= timedelta(days=1)
    return candidate


def _session_close(symbol: str, day: date) -> datetime:
    if symbol.endswith((".KS", ".KQ")) or symbol in {"^KS11", "^KQ11"}:
        return datetime.combine(day, time(15, 30), ZoneInfo("Asia/Seoul"))
    hour = 17 if symbol == "KRW=X" else 16
    return datetime.combine(day, time(hour), ZoneInfo("America/New_York"))


def _download_daily_candles(
    symbols: tuple[str, ...], adjusted: bool
) -> Mapping[str, list[ProviderCandle]]:
    frame = yfinance.download(
        list(symbols),
        period="1mo",
        interval="1d",
        auto_adjust=adjusted,
        prepost=False,
        progress=False,
        threads=8,
        multi_level_index=True,
        group_by="ticker",
    )
    result = {}
    for symbol in symbols:
        series = frame.get(symbol)
        if series is not None:
            result[symbol] = [
                candle
                for index, row in series.iterrows()
                if (candle := _provider_candle_from_yfinance_row(index, row))
                is not None
            ]
    return result


class MarketHistoryService:
    def __init__(
        self,
        *,
        provider: MarketDataProvider,
        store: HistoryArchiveStore,
        cache_ttl: timedelta = _HISTORY_CACHE_TTL,
        now: Callable[[], datetime] | None = None,
    ) -> None:
        self._provider = provider
        self._store = store
        self._cache_ttl = cache_ttl
        self._now = now or (lambda: datetime.now(UTC))

    def fetch_history(
        self,
        request: MarketDataHistoryRequest,
    ) -> MarketDataHistoryResponse:
        query = self._provider.resolve_history_query(request)
        now = _ensure_utc(self._now())
        start_time = _history_start(request.range, now)
        for symbol in query.candidate_symbols:
            coverage = self._store.history_coverage(
                query.provider, symbol, query.adjusted
            )
            if (
                coverage is not None
                and coverage.last_full_at is not None
                and coverage.last_date is not None
                and coverage.last_date
                >= last_history_session(coverage.target.market, now)
            ):
                archived = self._store.get_market_candles(
                    provider=query.provider,
                    provider_symbols=(symbol,),
                    interval=query.interval,
                    adjusted=query.adjusted,
                    range_name=HISTORY_ARCHIVE_RANGE,
                    start_time=start_time,
                )
                if archived is not None:
                    return _history_response_from_batch(
                        batch=replace(
                            archived, range_name=request.range, currency=query.currency
                        ),
                        status="cached",
                        message=None,
                        failed_symbols=[],
                    )
        cached = self._store.get_market_candles(
            provider=query.provider,
            provider_symbols=query.candidate_symbols,
            interval=query.interval,
            adjusted=query.adjusted,
            range_name=query.range_name,
            start_time=start_time,
        )
        if cached is not None and request.asset.type == "indicator":
            # Indicator requests share native candles and supply their own currency label.
            cached = replace(cached, currency=query.currency)
        if cached is not None and now - cached.fetched_at <= self._cache_ttl:
            return _history_response_from_batch(
                batch=cached,
                status="cached",
                message=None,
                failed_symbols=[],
            )

        try:
            result = self._provider.fetch_history(query)
            provider_candles = _filter_provider_candles(
                result.candles,
                start_time=start_time,
            )
            if not provider_candles:
                raise MarketDataUnavailable(
                    "Provider returned no daily candles for the requested asset."
                )
        except MarketDataUnavailable as error:
            if cached is None:
                raise
            return _history_response_from_batch(
                batch=cached,
                status="stale",
                message=(
                    f"Provider refresh failed; returning cached daily candles. {error}"
                ),
                failed_symbols=[request.asset.ticker],
            )

        batch = self._store.upsert_market_candles(
            provider=result.provider,
            provider_symbol=result.provider_symbol,
            interval=result.interval,
            adjusted=result.adjusted,
            range_name=result.range_name,
            currency=result.currency,
            candles=provider_candles,
            fetched_at=now,
        )
        return _history_response_from_batch(
            batch=batch,
            status="fresh",
            message=None,
            failed_symbols=[],
        )


def _history_response_from_batch(
    *,
    batch: StoredMarketCandleBatch,
    status: str,
    message: str | None,
    failed_symbols: list[str],
) -> MarketDataHistoryResponse:
    candles = [
        DailyMarketCandleResponse(
            time=candle.time,
            open=candle.open,
            high=candle.high,
            low=candle.low,
            close=candle.close,
            volume=candle.volume,
        )
        for candle in batch.candles
    ]
    as_of = max(candle.time for candle in batch.candles)
    return MarketDataHistoryResponse(
        provider=batch.provider,
        providerSymbol=batch.provider_symbol,
        interval=batch.interval,
        range=batch.range_name,
        currency=batch.currency,
        adjusted=batch.adjusted,
        asOf=as_of,
        freshness=MarketHistoryFreshnessResponse(
            status=status,
            asOf=batch.fetched_at,
            message=message,
        ),
        candles=candles,
        failedSymbols=failed_symbols,
    )


def _filter_provider_candles(
    candles: Iterable[ProviderCandle],
    *,
    start_time: datetime,
) -> list[ProviderCandle]:
    return [candle for candle in candles if candle.time >= start_time]


def _history_start(range_name: str, now: datetime) -> datetime:
    days = HISTORY_RANGE_DAYS[range_name]
    return (
        now - timedelta(days=days)
        if days is not None
        else datetime.min.replace(tzinfo=UTC)
    )
