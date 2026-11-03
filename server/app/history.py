from __future__ import annotations

from collections.abc import Callable, Iterable
from datetime import UTC, datetime, timedelta

from .market_data import MarketDataProvider, MarketDataUnavailable
from .market_types import HISTORY_RANGE_DAYS, ProviderCandle
from .models import (
    DailyMarketCandleResponse,
    MarketDataHistoryRequest,
    MarketDataHistoryResponse,
    MarketHistoryFreshnessResponse,
)
from .store import MarketCandleStore, StoredMarketCandleBatch

_HISTORY_CACHE_TTL = timedelta(hours=12)


def _ensure_utc(value: datetime) -> datetime:
    return (
        value.replace(tzinfo=UTC)
        if value.utcoffset() is None
        else value.astimezone(UTC)
    )


class MarketHistoryService:
    def __init__(
        self,
        *,
        provider: MarketDataProvider,
        store: MarketCandleStore,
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
        cached = self._store.get_market_candles(
            provider=query.provider,
            provider_symbols=query.candidate_symbols,
            interval=query.interval,
            adjusted=query.adjusted,
            range_name=query.range_name,
            start_time=start_time,
        )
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

        stored_candles = provider_candles
        batch = self._store.upsert_market_candles(
            provider=result.provider,
            provider_symbol=result.provider_symbol,
            interval=result.interval,
            adjusted=result.adjusted,
            range_name=result.range_name,
            currency=result.currency,
            candles=stored_candles,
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
    valid = [
        candle
        for candle in candles
        if candle.time >= start_time
        and candle.open > 0
        and candle.high > 0
        and candle.low > 0
        and candle.close > 0
        and candle.volume >= 0
    ]
    return sorted(valid, key=lambda candle: candle.time)


def _history_start(range_name: str, now: datetime) -> datetime:
    days = HISTORY_RANGE_DAYS[range_name]
    return now - timedelta(days=days)
