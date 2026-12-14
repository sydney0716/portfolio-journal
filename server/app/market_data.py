from __future__ import annotations

import json
import math
import urllib.parse
import urllib.request
from collections.abc import Callable, Iterable, Mapping
from datetime import UTC, datetime, timedelta
from typing import Any, Protocol

import yfinance
from yfinance.exceptions import YFException

from .config import Settings
from .market_types import (
    HISTORY_RANGE_DAYS,
    ProviderCandle,
    ProviderHistoryQuery,
    ProviderHistoryResult,
    ProviderQuote,
    _ensure_utc,
)
from .models import (
    MarketDataHistoryRequest,
    MarketDataSnapshotRequest,
    MarketDataSnapshotResponse,
    MarketIndicatorResponse,
    MarketQuoteResponse,
)
from .symbols import provider_symbols_for

_INDEX_METADATA = {
    "^GSPC": ("SP500", "S&P 500"),
    "^IXIC": ("NASDAQ", "NASDAQ"),
    "^KS11": ("KOSPI", "KOSPI"),
    "^KQ11": ("KOSDAQ", "KOSDAQ"),
}
_USD_KRW_SYMBOL = "KRW=X"
_USD_KRW_ID = "USD_KRW"
_INDICATOR_SYMBOLS_BY_ID = {
    identifier: symbol for symbol, (identifier, _) in _INDEX_METADATA.items()
} | {_USD_KRW_ID: _USD_KRW_SYMBOL}
_YFINANCE_PERIODS = {
    "1M": "1mo",
    "3M": "3mo",
    "6M": "6mo",
    "1Y": "1y",
}
_YFINANCE_ERRORS = (
    AttributeError,
    KeyError,
    OSError,
    TypeError,
    ValueError,
    YFException,
)
_UPBIT_SUPPORTED_MARKETS = {"KRW-BTC", "KRW-ETH"}
_UPBIT_DAYS_URL = "https://api.upbit.com/v1/candles/days"
_UPBIT_MAX_DAY_CANDLES = 200


class MarketDataUnavailable(Exception):
    pass


QuoteLoader = Callable[[Iterable[str]], Mapping[str, ProviderQuote]]
HistoryLoader = Callable[[str, str, str], Iterable[ProviderCandle]]
YFinanceHistoryLoader = Callable[[str, str, str, bool], Iterable[ProviderCandle]]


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


class YFinanceMarketDataProvider:
    def __init__(
        self,
        *,
        index_symbols: Iterable[str],
        quote_loader: QuoteLoader | None = None,
        history_loader: YFinanceHistoryLoader | None = None,
        upbit_history_loader: HistoryLoader | None = None,
    ) -> None:
        self._index_symbols = tuple(dict.fromkeys(index_symbols))
        self._quote_loader = quote_loader or _load_yfinance_quotes
        self._history_loader = history_loader or _load_yfinance_daily_candles
        self._upbit_history_loader = upbit_history_loader or _load_upbit_daily_candles

    def fetch_snapshot(
        self,
        request: MarketDataSnapshotRequest,
    ) -> MarketDataSnapshotResponse:
        asset_candidates = {
            asset.ticker.upper(): provider_symbols_for(asset.ticker, asset.market)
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
                asOf=None,
                fetchedAt=now,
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
                    fetchedAt=quote.fetched_at,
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
                        identifier=_USD_KRW_ID,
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
            asOf=max(response_times, default=None),
            fetchedAt=now,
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
                candidate_symbols=provider_symbols_for(asset.ticker, asset.market),
                interval=request.interval,
                range_name=request.range,
                currency=asset.currency.strip().upper(),
                adjusted=True,
            )
        if asset.type == "indicator":
            symbol = _INDICATOR_SYMBOLS_BY_ID.get(asset.ticker.strip().upper())
            if symbol is None:
                raise MarketDataUnavailable("Market indicator history is unavailable.")
            return ProviderHistoryQuery(
                provider="yfinance",
                candidate_symbols=(symbol,),
                interval=request.interval,
                range_name=request.range,
                currency=asset.currency.strip().upper(),
                adjusted=False,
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
                    self._history_loader(
                        symbol, query.range_name, query.interval, query.adjusted
                    )
                )
            except _YFINANCE_ERRORS as error:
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
        fetchedAt=quote.fetched_at,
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
            price = _finite_number(_mapping_value(fast_info, "last_price", "lastPrice"))
            if price is None:
                continue
            previous_close = _finite_number(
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
                market_time=_quote_observation_time(ticker),
                fetched_at=fetched_at,
            )
        except _YFINANCE_ERRORS:
            continue
    return quotes


def _quote_observation_time(ticker: Any) -> datetime | None:
    """Do not substitute network retrieval time for a market observation."""
    try:
        metadata = ticker.history_metadata
        raw = (
            metadata.get("regularMarketTime") if isinstance(metadata, Mapping) else None
        )
        if type(raw) in (int, float) and math.isfinite(raw) and raw > 0:
            return datetime.fromtimestamp(raw, tz=UTC)
    except (*_YFINANCE_ERRORS, OverflowError):
        pass
    return None


def _load_yfinance_daily_candles(
    symbol: str,
    range_name: str,
    interval: str,
    adjusted: bool,
) -> Iterable[ProviderCandle]:
    history = yfinance.Ticker(symbol).history(
        period=_YFINANCE_PERIODS[range_name],
        interval=interval,
        auto_adjust=adjusted,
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
    return _build_provider_candle(
        _daily_candle_time(index),
        _mapping_value(row, "Open", "open"),
        _mapping_value(row, "High", "high"),
        _mapping_value(row, "Low", "low"),
        _mapping_value(row, "Close", "close"),
        _mapping_value(row, "Volume", "volume"),
    )


def _build_provider_candle(
    time: datetime | None,
    open_price: Any,
    high_price: Any,
    low_price: Any,
    close_price: Any,
    volume: Any,
) -> ProviderCandle | None:
    open_price = _finite_number(open_price)
    high_price = _finite_number(high_price)
    low_price = _finite_number(low_price)
    close_price = _finite_number(close_price)
    volume = _finite_number(volume, allow_zero=True)
    if (
        time is None
        or open_price is None
        or high_price is None
        or low_price is None
        or close_price is None
        or volume is None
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
    remaining = HISTORY_RANGE_DAYS[range_name]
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
        candle = _build_provider_candle(
            _parse_upbit_candle_time(item.get("candle_date_time_utc")),
            item.get("opening_price"),
            item.get("high_price"),
            item.get("low_price"),
            item.get("trade_price"),
            item.get("candle_acc_trade_volume"),
        )
        if candle is not None:
            candles.append(candle)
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
    return datetime(value.year, value.month, value.day, tzinfo=UTC)


def _mapping_value(mapping: Any, *keys: str) -> Any:
    for key in keys:
        try:
            value = mapping[key]
        except (KeyError, TypeError):
            value = getattr(mapping, key, None)
        if value is not None:
            return value
    return None


def _finite_number(value: Any, *, allow_zero: bool = False) -> float | None:
    if not isinstance(value, (int, float)):
        return None
    normalized = float(value)
    if (
        not math.isfinite(normalized)
        or normalized < 0
        or (not allow_zero and normalized == 0)
    ):
        return None
    return normalized
