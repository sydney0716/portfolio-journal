from __future__ import annotations

import json
import math
import urllib.parse
import urllib.request
from collections.abc import Callable, Iterable, Mapping
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from typing import Any, Protocol

import yfinance
from yfinance.exceptions import YFException

from .config import Settings
from .models import (
    DailyMarketCandleResponse,
    MarketAssetRequest,
    MarketDataHistoryRequest,
    MarketDataHistoryResponse,
    MarketDataSnapshotRequest,
    MarketDataSnapshotResponse,
    MarketHistoryAssetRequest,
    MarketHistoryFreshnessResponse,
    MarketIndicatorResponse,
    MarketQuoteResponse,
)
from .store import MarketCandleStore, StoredMarketCandle, StoredMarketCandleBatch

_INDEX_METADATA = {
    "^GSPC": ("SP500", "S&P 500"),
    "^IXIC": ("NASDAQ", "NASDAQ"),
    "^KS11": ("KOSPI", "KOSPI"),
    "^KQ11": ("KOSDAQ", "KOSDAQ"),
}
_USD_KRW_SYMBOL = "KRW=X"
_HISTORY_CACHE_TTL = timedelta(hours=12)
_HISTORY_RANGE_DAYS = {
    "1M": 31,
    "3M": 93,
    "6M": 186,
    "1Y": 366,
}
_YFINANCE_PERIODS = {
    "1M": "1mo",
    "3M": "3mo",
    "6M": "6mo",
    "1Y": "1y",
}
_UPBIT_SUPPORTED_MARKETS = {"KRW-BTC", "KRW-ETH"}
_UPBIT_DAYS_URL = "https://api.upbit.com/v1/candles/days"
_UPBIT_MAX_DAY_CANDLES = 200


class MarketDataUnavailable(Exception):
    pass


@dataclass(frozen=True)
class ProviderQuote:
    price: float
    previous_close: float | None
    currency: str
    market_time: datetime


@dataclass(frozen=True)
class ProviderCandle:
    time: datetime
    open: float
    high: float
    low: float
    close: float
    volume: float


@dataclass(frozen=True)
class ProviderHistoryQuery:
    provider: str
    candidate_symbols: tuple[str, ...]
    interval: str
    range_name: str
    currency: str
    adjusted: bool


@dataclass(frozen=True)
class ProviderHistoryResult:
    provider: str
    provider_symbol: str
    interval: str
    range_name: str
    currency: str
    adjusted: bool
    candles: list[ProviderCandle]


QuoteLoader = Callable[[Iterable[str]], Mapping[str, ProviderQuote]]
HistoryLoader = Callable[[str, str, str], Iterable[ProviderCandle]]


class MarketDataProvider(Protocol):
    def fetch_snapshot(
        self,
        request: MarketDataSnapshotRequest,
    ) -> MarketDataSnapshotResponse: ...

    def resolve_history_query(
        self,
        request: MarketDataHistoryRequest,
    ) -> ProviderHistoryQuery: ...

    def fetch_history(
        self,
        query: ProviderHistoryQuery,
    ) -> ProviderHistoryResult: ...


class DisabledMarketDataProvider:
    def fetch_snapshot(
        self,
        request: MarketDataSnapshotRequest,
    ) -> MarketDataSnapshotResponse:
        raise MarketDataUnavailable("Server market data is disabled.")

    def resolve_history_query(
        self,
        request: MarketDataHistoryRequest,
    ) -> ProviderHistoryQuery:
        raise MarketDataUnavailable("Server market data is disabled.")

    def fetch_history(
        self,
        query: ProviderHistoryQuery,
    ) -> ProviderHistoryResult:
        raise MarketDataUnavailable("Server market data is disabled.")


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
                    "Provider refresh failed; returning cached daily candles. "
                    f"{error}"
                ),
                failed_symbols=[request.asset.ticker],
            )

        stored_candles = [
            StoredMarketCandle(
                time=candle.time,
                open=candle.open,
                high=candle.high,
                low=candle.low,
                close=candle.close,
                volume=candle.volume,
            )
            for candle in provider_candles
        ]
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


class YFinanceMarketDataProvider:
    def __init__(
        self,
        *,
        index_symbols: Iterable[str],
        quote_loader: QuoteLoader | None = None,
        history_loader: HistoryLoader | None = None,
        upbit_history_loader: HistoryLoader | None = None,
    ) -> None:
        self._index_symbols = tuple(dict.fromkeys(index_symbols))
        self._quote_loader = quote_loader or _load_yfinance_quotes
        self._history_loader = history_loader or _load_yfinance_daily_candles
        self._upbit_history_loader = (
            upbit_history_loader or _load_upbit_daily_candles
        )

    def fetch_snapshot(
        self,
        request: MarketDataSnapshotRequest,
    ) -> MarketDataSnapshotResponse:
        asset_candidates = {
            asset.ticker.upper(): _provider_symbols_for(asset)
            for asset in request.assets
        }
        requested_symbols = {
            symbol for candidates in asset_candidates.values() for symbol in candidates
        }
        if request.include_exchange_rates:
            requested_symbols.add(_USD_KRW_SYMBOL)
        if request.include_indices:
            requested_symbols.update(self._index_symbols)
        if not requested_symbols:
            now = datetime.now(UTC)
            return MarketDataSnapshotResponse(
                provider="yfinance",
                quotes=[],
                exchangeRates={"KRW": 1.0},
                indicators=[],
                asOf=now,
                failedSymbols=[],
            )

        try:
            loaded = {
                symbol.upper(): quote
                for symbol, quote in self._quote_loader(
                    sorted(requested_symbols)
                ).items()
            }
        except Exception as error:
            raise MarketDataUnavailable(
                "yfinance could not retrieve market data."
            ) from error

        now = datetime.now(UTC)
        quotes: list[MarketQuoteResponse] = []
        failed_symbols: list[str] = []
        for asset in request.assets:
            provider_symbol, quote = _first_quote(
                loaded,
                asset_candidates[asset.ticker.upper()],
            )
            if quote is None:
                failed_symbols.append(asset.ticker)
                continue
            quotes.append(
                MarketQuoteResponse(
                    symbol=asset.ticker.upper(),
                    providerSymbol=provider_symbol,
                    price=quote.price,
                    currency=quote.currency or asset.currency.upper(),
                    dayChangePercent=_day_change(quote),
                    marketTime=quote.market_time,
                )
            )

        exchange_rates = {"KRW": 1.0}
        indicators: list[MarketIndicatorResponse] = []
        if request.include_exchange_rates:
            fx_quote = loaded.get(_USD_KRW_SYMBOL)
            if fx_quote is None:
                failed_symbols.append(_USD_KRW_SYMBOL)
            else:
                exchange_rates["USD"] = fx_quote.price
                indicators.append(
                    _indicator(
                        identifier="USD_KRW",
                        label="USD/KRW",
                        indicator_type="exchangeRate",
                        quote=fx_quote,
                    )
                )

        if request.include_indices:
            for symbol in self._index_symbols:
                quote = loaded.get(symbol.upper())
                if quote is None:
                    failed_symbols.append(symbol)
                    continue
                identifier, label = _INDEX_METADATA.get(
                    symbol.upper(),
                    (symbol.upper(), symbol.upper()),
                )
                indicators.append(
                    _indicator(
                        identifier=identifier,
                        label=label,
                        indicator_type="equityIndex",
                        quote=quote,
                    )
                )

        response_times = [
            quote.market_time for quote in loaded.values() if quote.market_time
        ]
        return MarketDataSnapshotResponse(
            provider="yfinance",
            quotes=quotes,
            exchangeRates=exchange_rates,
            indicators=indicators,
            asOf=max(response_times, default=now),
            failedSymbols=list(dict.fromkeys(failed_symbols)),
        )

    def resolve_history_query(
        self,
        request: MarketDataHistoryRequest,
    ) -> ProviderHistoryQuery:
        asset = request.asset
        if asset.type in {"stock", "etf"}:
            return ProviderHistoryQuery(
                provider="yfinance",
                candidate_symbols=_provider_symbols_for(asset),
                interval=request.interval,
                range_name=request.range,
                currency=asset.currency.strip().upper(),
                adjusted=True,
            )
        if asset.type == "crypto":
            if asset.currency.strip().upper() != "KRW":
                raise MarketDataUnavailable(
                    "Server history supports only KRW Upbit crypto candles."
                )
            provider_symbol = _upbit_market_for_symbol(asset.ticker)
            if provider_symbol not in _UPBIT_SUPPORTED_MARKETS:
                raise MarketDataUnavailable(
                    "Server history supports only BTC and ETH Upbit KRW candles."
                )
            return ProviderHistoryQuery(
                provider="upbit",
                candidate_symbols=(provider_symbol,),
                interval=request.interval,
                range_name=request.range,
                currency="KRW",
                adjusted=False,
            )
        raise MarketDataUnavailable("Asset type is not supported for history.")

    def fetch_history(
        self,
        query: ProviderHistoryQuery,
    ) -> ProviderHistoryResult:
        if query.provider == "yfinance":
            return self._fetch_yfinance_history(query)
        if query.provider == "upbit":
            return self._fetch_upbit_history(query)
        raise MarketDataUnavailable("Market history provider is not supported.")

    def _fetch_yfinance_history(
        self,
        query: ProviderHistoryQuery,
    ) -> ProviderHistoryResult:
        last_error: Exception | None = None
        for symbol in query.candidate_symbols:
            try:
                candles = list(
                    self._history_loader(symbol, query.range_name, query.interval)
                )
            except (
                AttributeError,
                KeyError,
                OSError,
                TypeError,
                ValueError,
                YFException,
            ) as error:
                last_error = error
                continue
            if candles:
                return ProviderHistoryResult(
                    provider=query.provider,
                    provider_symbol=symbol,
                    interval=query.interval,
                    range_name=query.range_name,
                    currency=query.currency,
                    adjusted=query.adjusted,
                    candles=sorted(candles, key=lambda candle: candle.time),
                )
        if last_error is not None:
            raise MarketDataUnavailable(
                "yfinance could not retrieve daily candles."
            ) from last_error
        raise MarketDataUnavailable(
            "yfinance returned no daily candles for the requested asset."
        )

    def _fetch_upbit_history(
        self,
        query: ProviderHistoryQuery,
    ) -> ProviderHistoryResult:
        symbol = query.candidate_symbols[0]
        try:
            candles = list(
                self._upbit_history_loader(symbol, query.range_name, query.interval)
            )
        except (
            MarketDataUnavailable,
            OSError,
            TimeoutError,
            TypeError,
            ValueError,
        ) as error:
            raise MarketDataUnavailable(
                "Upbit could not retrieve daily candles."
            ) from error
        if not candles:
            raise MarketDataUnavailable(
                "Upbit returned no daily candles for the requested asset."
            )
        return ProviderHistoryResult(
            provider=query.provider,
            provider_symbol=symbol,
            interval=query.interval,
            range_name=query.range_name,
            currency=query.currency,
            adjusted=query.adjusted,
            candles=sorted(candles, key=lambda candle: candle.time),
        )


def create_market_data_provider(settings: Settings) -> MarketDataProvider:
    if settings.market_data_provider == "disabled":
        return DisabledMarketDataProvider()
    return YFinanceMarketDataProvider(
        index_symbols=settings.market_index_symbols,
    )


def _provider_symbols_for(
    asset: MarketAssetRequest | MarketHistoryAssetRequest,
) -> tuple[str, ...]:
    ticker = asset.ticker.strip().upper()
    if asset.market.strip().upper() == "KR" and not ticker.endswith((".KS", ".KQ")):
        return (f"{ticker}.KS", f"{ticker}.KQ")
    return (ticker,)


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
    days = _HISTORY_RANGE_DAYS[range_name]
    return now - timedelta(days=days)


def _ensure_utc(value: datetime) -> datetime:
    if value.utcoffset() is None:
        return value.replace(tzinfo=UTC)
    return value.astimezone(UTC)


def _upbit_market_for_symbol(symbol: str) -> str:
    normalized = symbol.strip().upper()
    if "-" in normalized:
        return normalized
    if normalized in {"BTC", "ETH"}:
        return f"KRW-{normalized}"
    return normalized


def _first_quote(
    loaded: Mapping[str, ProviderQuote],
    candidates: Iterable[str],
) -> tuple[str, ProviderQuote | None]:
    for candidate in candidates:
        quote = loaded.get(candidate.upper())
        if quote is not None:
            return candidate.upper(), quote
    return "", None


def _indicator(
    *,
    identifier: str,
    label: str,
    indicator_type: str,
    quote: ProviderQuote,
) -> MarketIndicatorResponse:
    return MarketIndicatorResponse(
        id=identifier,
        label=label,
        value=quote.price,
        dayChangePercent=_day_change(quote) or 0,
        type=indicator_type,
        source="yfinance",
        asOf=quote.market_time,
    )


def _day_change(quote: ProviderQuote) -> float | None:
    previous_close = quote.previous_close
    if previous_close is None or previous_close <= 0:
        return None
    return quote.price / previous_close - 1


def _load_yfinance_quotes(
    symbols: Iterable[str],
) -> Mapping[str, ProviderQuote]:
    requested = tuple(dict.fromkeys(symbol.upper() for symbol in symbols))
    tickers = yfinance.Tickers(" ".join(requested)).tickers
    fetched_at = datetime.now(UTC)
    quotes: dict[str, ProviderQuote] = {}
    for symbol in requested:
        ticker = tickers.get(symbol)
        if ticker is None:
            continue
        try:
            fast_info = ticker.fast_info
            price = _finite_positive(
                _mapping_value(fast_info, "last_price", "lastPrice")
            )
            if price is None:
                continue
            previous_close = _finite_positive(
                _mapping_value(
                    fast_info,
                    "previous_close",
                    "previousClose",
                )
            )
            currency = _mapping_value(fast_info, "currency")
            quotes[symbol] = ProviderQuote(
                price=price,
                previous_close=previous_close,
                currency=str(currency or ""),
                market_time=fetched_at,
            )
        except (
            AttributeError,
            KeyError,
            OSError,
            TypeError,
            ValueError,
            YFException,
        ):
            continue
    return quotes


def _load_yfinance_daily_candles(
    symbol: str,
    range_name: str,
    interval: str,
) -> Iterable[ProviderCandle]:
    history = yfinance.Ticker(symbol).history(
        period=_YFINANCE_PERIODS[range_name],
        interval=interval,
        auto_adjust=True,
        actions=False,
    )
    if getattr(history, "empty", True):
        return []
    candles: list[ProviderCandle] = []
    for index, row in history.iterrows():
        candle = _provider_candle_from_yfinance_row(index, row)
        if candle is not None:
            candles.append(candle)
    return candles


def _provider_candle_from_yfinance_row(
    index: Any,
    row: Any,
) -> ProviderCandle | None:
    open_price = _finite_positive(_mapping_value(row, "Open", "open"))
    high_price = _finite_positive(_mapping_value(row, "High", "high"))
    low_price = _finite_positive(_mapping_value(row, "Low", "low"))
    close_price = _finite_positive(_mapping_value(row, "Close", "close"))
    volume = _finite_non_negative(_mapping_value(row, "Volume", "volume"))
    time = _daily_candle_time(index)
    if (
        open_price is None
        or high_price is None
        or low_price is None
        or close_price is None
        or volume is None
        or time is None
    ):
        return None
    return ProviderCandle(
        time=time,
        open=open_price,
        high=high_price,
        low=low_price,
        close=close_price,
        volume=volume,
    )


def _load_upbit_daily_candles(
    symbol: str,
    range_name: str,
    interval: str,
) -> Iterable[ProviderCandle]:
    if interval != "1d":
        return []
    remaining = _HISTORY_RANGE_DAYS[range_name]
    to_time: datetime | None = None
    candles: dict[datetime, ProviderCandle] = {}
    while remaining > 0:
        count = min(remaining, _UPBIT_MAX_DAY_CANDLES)
        page = _fetch_upbit_daily_candle_page(
            symbol=symbol,
            count=count,
            to_time=to_time,
        )
        parsed = _parse_upbit_daily_candles(page)
        if not parsed:
            break
        candles.update({candle.time: candle for candle in parsed})
        oldest = min(candle.time for candle in parsed)
        to_time = oldest - timedelta(seconds=1)
        remaining -= len(parsed)
        if len(parsed) < count:
            break
    return sorted(candles.values(), key=lambda candle: candle.time)


def _fetch_upbit_daily_candle_page(
    *,
    symbol: str,
    count: int,
    to_time: datetime | None,
) -> Any:
    params = {"market": symbol, "count": str(count)}
    if to_time is not None:
        params["to"] = _ensure_utc(to_time).strftime("%Y-%m-%dT%H:%M:%SZ")
    url = f"{_UPBIT_DAYS_URL}?{urllib.parse.urlencode(params)}"
    request = urllib.request.Request(
        url,
        headers={
            "Accept": "application/json",
            "User-Agent": "portfolio-journal/1.0",
        },
    )
    with urllib.request.urlopen(request, timeout=10) as response:
        if response.status != 200:
            raise MarketDataUnavailable(f"Upbit returned HTTP {response.status}.")
        return json.loads(response.read().decode("utf-8"))


def _parse_upbit_daily_candles(payload: Any) -> list[ProviderCandle]:
    if not isinstance(payload, list):
        raise TypeError("Upbit candle response was not a JSON array.")
    candles: list[ProviderCandle] = []
    for item in payload:
        if not isinstance(item, dict):
            continue
        time = _parse_upbit_candle_time(item.get("candle_date_time_utc"))
        open_price = _finite_positive(item.get("opening_price"))
        high_price = _finite_positive(item.get("high_price"))
        low_price = _finite_positive(item.get("low_price"))
        close_price = _finite_positive(item.get("trade_price"))
        volume = _finite_non_negative(item.get("candle_acc_trade_volume"))
        if (
            time is None
            or open_price is None
            or high_price is None
            or low_price is None
            or close_price is None
            or volume is None
        ):
            continue
        candles.append(
            ProviderCandle(
                time=time,
                open=open_price,
                high=high_price,
                low=low_price,
                close=close_price,
                volume=volume,
            )
        )
    return sorted(candles, key=lambda candle: candle.time)


def _parse_upbit_candle_time(value: Any) -> datetime | None:
    if not isinstance(value, str) or not value.strip():
        return None
    raw = value.strip()
    if raw.endswith("Z"):
        raw = raw[:-1] + "+00:00"
    elif "+" not in raw and raw.count("-") >= 2:
        raw = f"{raw}+00:00"
    try:
        return _daily_candle_time(datetime.fromisoformat(raw))
    except ValueError:
        return None


def _daily_candle_time(value: Any) -> datetime | None:
    if hasattr(value, "to_pydatetime"):
        value = value.to_pydatetime()
    if not isinstance(value, datetime):
        return None
    normalized = _ensure_utc(value)
    return datetime(normalized.year, normalized.month, normalized.day, tzinfo=UTC)


def _mapping_value(mapping: Any, *keys: str) -> Any:
    for key in keys:
        try:
            value = mapping[key]
        except (KeyError, TypeError):
            value = getattr(mapping, key, None)
        if value is not None:
            return value
    return None


def _finite_positive(value: Any) -> float | None:
    if not isinstance(value, (int, float)):
        return None
    normalized = float(value)
    if not math.isfinite(normalized) or normalized <= 0:
        return None
    return normalized


def _finite_non_negative(value: Any) -> float | None:
    if not isinstance(value, (int, float)):
        return None
    normalized = float(value)
    if not math.isfinite(normalized) or normalized < 0:
        return None
    return normalized
