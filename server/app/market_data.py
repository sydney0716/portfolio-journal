from __future__ import annotations

import json
import math
import urllib.parse
import urllib.request
from collections.abc import Callable, Iterable, Mapping
from dataclasses import replace
from datetime import UTC, datetime, timedelta
from numbers import Real
from time import sleep
from typing import Any, Protocol
from zoneinfo import ZoneInfo

import yfinance
from yfinance.exceptions import YFException

from .config import Settings
from .market_types import (
    HISTORY_RANGE_DAYS,
    PreviousCloseLoader,
    PreviousCloseQuery,
    ProviderCandle,
    ProviderHistoryQuery,
    ProviderHistoryResult,
    ProviderQuote,
    _ensure_utc,
)
from .models import (
    MarketAssetRequest,
    MarketDataHistoryRequest,
    MarketDataSnapshotRequest,
    MarketDataSnapshotResponse,
    MarketIndicatorResponse,
    MarketQuoteResponse,
)
from .symbols import (
    KoreanYahooSymbols,
    korean_listing_code,
    provider_symbols_for,
    upbit_history_symbol,
)
from .toss import TossClient, TossUnavailable

_INDEX_METADATA = {
    "^GSPC": ("SP500", "S&P 500"),
    "^IXIC": ("NASDAQ", "NASDAQ"),
    "^KS11": ("KOSPI", "KOSPI"),
    "^KQ11": ("KOSDAQ", "KOSDAQ"),
}
_TOSS_INDEX_SYMBOLS = {"^KS11": "KOSPI", "^KQ11": "KOSDAQ"}
_EXCHANGE_ZONES = {"KR": ZoneInfo("Asia/Seoul"), "US": ZoneInfo("America/New_York")}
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
    "ALL": "max",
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
_UPBIT_TICKER_URL = "https://api.upbit.com/v1/ticker"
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
        toss: TossClient | None = None,
        korean_symbols: KoreanYahooSymbols | None = None,
        previous_closes: PreviousCloseLoader | None = None,
    ) -> None:
        self._index_symbols = tuple(dict.fromkeys(index_symbols))
        self._quote_loader = quote_loader or _load_yfinance_quotes
        self._history_loader = history_loader or _load_yfinance_daily_candles
        self._upbit_history_loader = upbit_history_loader or _load_upbit_daily_candles
        self._toss = toss
        self._korean_symbols = korean_symbols or (
            KoreanYahooSymbols(toss) if toss else None
        )
        self._previous_closes = previous_closes

    def fetch_snapshot(
        self,
        request: MarketDataSnapshotRequest,
    ) -> MarketDataSnapshotResponse:
        index_symbols = self._index_symbols if request.include_indices else ()
        indicator_symbols = (
            (_USD_KRW_SYMBOL,) if request.include_exchange_rates else ()
        ) + index_symbols
        preferred_assets = self._load_snapshot_asset_quotes(request.assets)
        toss_symbols = {
            symbol.upper()
            for symbol in indicator_symbols
            if self._toss is not None
            and (
                symbol.upper() in _TOSS_INDEX_SYMBOLS
                or symbol.upper() == _USD_KRW_SYMBOL
            )
        }
        toss_indicators = self._load_toss_indicators(
            tuple(
                dict.fromkeys(
                    symbol.upper()
                    for symbol in indicator_symbols
                    if symbol.upper() in toss_symbols
                )
            )
        )
        legacy = self._toss is None and all(
            asset.type != "crypto" for asset in request.assets
        )
        candidates = [
            (
                ()
                if asset.type == "crypto"
                or (self._toss is not None and _is_toss_asset(asset))
                else provider_symbols_for(asset.ticker, asset.market)
            )
            for asset in request.assets
        ]
        requested_symbols = {
            symbol
            for index, options in enumerate(candidates)
            if index not in preferred_assets
            for symbol in options
        }
        requested_symbols.update(
            symbol for symbol in indicator_symbols if symbol.upper() not in toss_symbols
        )

        loaded = {}
        if requested_symbols:
            try:
                loaded = {
                    symbol.upper(): quote
                    for symbol, quote in self._quote_loader(
                        sorted(requested_symbols)
                    ).items()
                }
            except Exception as error:
                if legacy:
                    raise MarketDataUnavailable(
                        "yfinance could not retrieve market data."
                    ) from error

        quotes: list[MarketQuoteResponse] = []
        failed_symbols: list[str] = []
        for index, (asset, options) in enumerate(
            zip(request.assets, candidates, strict=True)
        ):
            pair = preferred_assets.get(index)
            provider_symbol, quote = (
                pair if pair is not None else _first_quote(loaded, options)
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
                    source=None if legacy else quote.source,
                )
            )

        exchange_rates = {"KRW": 1.0}
        indicators: list[MarketIndicatorResponse] = []
        for index, symbol in enumerate(indicator_symbols):
            key = symbol.upper()
            quote = toss_indicators.get(key) if key in toss_symbols else loaded.get(key)
            if quote is None:
                failed_symbols.append(symbol)
                continue
            is_exchange_rate = request.include_exchange_rates and index == 0
            if is_exchange_rate:
                exchange_rates["USD"] = quote.price
                identifier, label = _USD_KRW_ID, "USD/KRW"
            else:
                identifier, label = _INDEX_METADATA.get(key, (key, key))
            if key in toss_symbols and _day_change(quote) is None:
                if not is_exchange_rate:
                    failed_symbols.append(symbol)
                continue
            indicators.append(
                _indicator(
                    identifier=identifier,
                    label=label,
                    indicator_type="exchangeRate"
                    if is_exchange_rate
                    else "equityIndex",
                    quote=quote,
                )
            )

        response_times = (
            [quote.market_time for quote in loaded.values() if quote.market_time]
            if legacy
            else [quote.market_time for quote in quotes if quote.market_time]
            + [indicator.as_of for indicator in indicators if indicator.as_of]
        )
        sources = {quote.source for quote in quotes} | {
            item.source for item in indicators
        }
        provider = "yfinance"
        if (
            "toss" in sources
            or (_USD_KRW_SYMBOL in toss_indicators and "USD" in exchange_rates)
            or (
                not sources
                and self._toss is not None
                and (toss_symbols or any(map(_is_toss_asset, request.assets)))
            )
        ):
            provider = "toss"
        elif sources == {"upbit"}:
            provider = "upbit"
        return MarketDataSnapshotResponse(
            provider=provider,
            quotes=quotes,
            exchangeRates=exchange_rates,
            indicators=indicators,
            asOf=max(response_times, default=None),
            fetchedAt=datetime.now(UTC),
            failedSymbols=list(dict.fromkeys(failed_symbols)),
        )

    def _load_snapshot_asset_quotes(
        self, assets: list[MarketAssetRequest]
    ) -> dict[int, tuple[str, ProviderQuote]]:
        upbit_markets = {
            index: market
            for index, asset in enumerate(assets)
            if asset.type == "crypto"
            and asset.currency.strip().upper() == "KRW"
            and (market := _upbit_market_for_symbol(asset.ticker))
            in _UPBIT_SUPPORTED_MARKETS
        }
        upbit = {}
        if upbit_markets:
            try:
                upbit = _load_upbit_quotes(upbit_markets.values())
            except (*_YFINANCE_ERRORS, MarketDataUnavailable):
                pass
        quotes = {
            index: (market, upbit[market])
            for index, market in upbit_markets.items()
            if market in upbit
        }
        toss = self._toss
        if toss is None:
            return quotes
        candidates = {
            index: key
            for index, asset in enumerate(assets)
            if (key := _toss_asset_key(asset)) is not None
        }
        if not candidates:
            return quotes
        try:
            prices = toss.prices(
                sorted({symbol for symbol, _, _ in candidates.values()})
            )
        except TossUnavailable:
            return quotes

        fetched_at = datetime.now(UTC)
        matched = {
            key: price
            for key in dict.fromkeys(candidates.values())
            if (price := prices.get(key[0])) is not None
            and price.currency == key[2]
            and _finite_number(price.last_price) is not None
        }
        korean = self._korean_symbols.resolve(
            symbol for symbol, market, _ in matched if market == "KR"
        )
        queries = {}
        for key, price in matched.items():
            symbol, market, currency = key
            yahoo_symbol = (
                korean.get(symbol) if market == "KR" else symbol.replace(".", "-")
            )
            if yahoo_symbol is not None:
                day = (
                    (price.timestamp or fetched_at)
                    .astimezone(_EXCHANGE_ZONES[market])
                    .date()
                )
                queries[key] = PreviousCloseQuery(yahoo_symbol, currency, True, day)
        closes = (
            self._previous_closes(queries.values()) if self._previous_closes else {}
        )
        for index, key in candidates.items():
            price = matched.get(key)
            if price is not None:
                quotes[index] = (
                    key[0],
                    ProviderQuote(
                        price=price.last_price,
                        previous_close=closes.get(queries.get(key)),
                        currency=price.currency,
                        market_time=price.timestamp,
                        fetched_at=fetched_at,
                        source="toss",
                    ),
                )
        return quotes

    def _load_toss_indicators(
        self, symbols: tuple[str, ...]
    ) -> dict[str, ProviderQuote]:
        toss = self._toss
        if toss is None:
            return {}
        quotes = {}
        indices = {
            symbol.upper(): _TOSS_INDEX_SYMBOLS[symbol.upper()]
            for symbol in symbols
            if symbol.upper() in _TOSS_INDEX_SYMBOLS
        }
        if indices:
            try:
                prices = toss.indicator_prices(indices.values())
            except TossUnavailable:
                prices = {}
            fetched_at = datetime.now(UTC)
            for symbol, identifier in indices.items():
                price = prices.get(identifier)
                if price is not None and _finite_number(price.last_price) is not None:
                    quotes[symbol] = ProviderQuote(
                        price=price.last_price,
                        previous_close=None,
                        currency="",
                        market_time=price.timestamp,
                        fetched_at=fetched_at,
                        source="toss",
                    )
        if _USD_KRW_SYMBOL in symbols:
            try:
                rate = _finite_number(toss.exchange_rate("USD", "KRW"))
            except TossUnavailable:
                rate = None
            if rate is not None:
                quotes[_USD_KRW_SYMBOL] = ProviderQuote(
                    price=rate,
                    previous_close=None,
                    currency="KRW",
                    market_time=None,
                    fetched_at=datetime.now(UTC),
                    source="toss",
                )
        if self._previous_closes and quotes:
            queries = {
                symbol: PreviousCloseQuery(
                    symbol,
                    "KRW",
                    False,
                    (quote.market_time or quote.fetched_at)
                    .astimezone(
                        _EXCHANGE_ZONES["US" if symbol == _USD_KRW_SYMBOL else "KR"]
                    )
                    .date(),
                )
                for symbol, quote in quotes.items()
            }
            closes = self._previous_closes(queries.values())
            return {
                symbol: replace(quote, previous_close=closes.get(queries[symbol]))
                for symbol, quote in quotes.items()
            }
        return quotes

    def resolve_history_query(
        self,
        request: MarketDataHistoryRequest,
    ) -> ProviderHistoryQuery:
        asset = request.asset
        if asset.type in {"stock", "etf"}:
            return ProviderHistoryQuery(
                provider="yfinance",
                candidate_symbols=self._history_symbols(asset.ticker, asset.market),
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
            provider_symbol = upbit_history_symbol(asset.ticker, asset.currency)
            if provider_symbol is None:
                raise MarketDataUnavailable(
                    "Upbit KRW history is unavailable for this symbol."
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

    def _history_symbols(self, ticker: str, market: str) -> tuple[str, ...]:
        normalized_market = market.strip().upper()
        if normalized_market == "KR" and self._korean_symbols is not None:
            code = korean_listing_code(ticker)
            symbol = self._korean_symbols.resolve((code,)).get(code)
            if symbol is None:
                raise MarketDataUnavailable("Korean listing market is unavailable.")
            return (symbol,)
        if normalized_market == "US":
            ticker = ticker.replace(".", "-")
        return provider_symbols_for(ticker, market)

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


def create_market_data_provider(
    settings: Settings,
    *,
    toss: TossClient | None = None,
    korean_symbols: KoreanYahooSymbols | None = None,
    previous_closes: PreviousCloseLoader | None = None,
) -> MarketDataProvider:
    if settings.market_data_provider == "disabled":
        return DisabledMarketDataProvider()
    return YFinanceMarketDataProvider(
        index_symbols=settings.market_index_symbols,
        toss=toss,
        korean_symbols=korean_symbols,
        previous_closes=previous_closes,
    )


def _is_toss_asset(asset: MarketAssetRequest) -> bool:
    return (
        asset.type in {"stock", "etf"}
        and asset.market.strip().upper() in _EXCHANGE_ZONES
    )


def _toss_asset_key(asset: MarketAssetRequest) -> tuple[str, str, str] | None:
    if not _is_toss_asset(asset):
        return None
    market = asset.market.strip().upper()
    symbol = (
        korean_listing_code(asset.ticker)
        if market == "KR"
        else asset.ticker.strip().upper()
    )
    return (symbol, market, asset.currency.strip().upper()) if symbol else None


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
        source=quote.source,
        asOf=quote.market_time,
        fetchedAt=quote.fetched_at,
    )


def _day_change(quote: ProviderQuote) -> float | None:
    previous_close = quote.previous_close
    if previous_close is None or previous_close <= 0:
        return None
    change = quote.price / previous_close - 1
    return change if math.isfinite(change) else None


def _load_upbit_quotes(symbols: Iterable[str]) -> Mapping[str, ProviderQuote]:
    requested = set(symbols)
    params = urllib.parse.urlencode({"markets": ",".join(sorted(requested))})
    request = urllib.request.Request(
        f"{_UPBIT_TICKER_URL}?{params}",
        headers={"Accept": "application/json", "User-Agent": "portfolio-journal/1.0"},
    )
    with urllib.request.urlopen(request, timeout=10) as response:
        if response.status != 200:
            raise MarketDataUnavailable(f"Upbit returned HTTP {response.status}.")
        payload = json.load(response)
    if not isinstance(payload, list):
        raise MarketDataUnavailable("Upbit ticker response was not a JSON array.")
    fetched_at = datetime.now(UTC)
    quotes = {}
    for row in payload:
        if not isinstance(row, dict):
            continue
        market = row.get("market")
        price = _finite_number(row.get("trade_price"))
        if not isinstance(market, str) or market not in requested or price is None:
            continue
        market_time = None
        timestamp = row.get("trade_timestamp")
        if type(timestamp) is int and timestamp > 0:
            try:
                market_time = datetime.fromtimestamp(timestamp / 1000, UTC)
            except (OverflowError, OSError, ValueError):
                pass
        quotes[market] = ProviderQuote(
            price=price,
            previous_close=_finite_number(row.get("prev_closing_price")),
            currency="KRW",
            market_time=market_time,
            fetched_at=fetched_at,
            source="upbit",
        )
    return quotes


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
    period = _YFINANCE_PERIODS.get(range_name)
    options = (
        {"period": period}
        if period
        else {
            "start": (
                datetime.now(UTC) - timedelta(days=HISTORY_RANGE_DAYS[range_name] + 1)
            )
            .date()
            .isoformat()
        }
    )
    history = yfinance.Ticker(symbol).history(
        **options,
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
    return _collect_upbit_daily_candles(symbol, remaining)


def _collect_upbit_daily_candles(
    symbol: str, remaining: int | None, to_time: datetime | None = None
) -> list[ProviderCandle]:
    candles: dict[datetime, ProviderCandle] = {}
    while remaining is None or remaining > 0:
        count = (
            _UPBIT_MAX_DAY_CANDLES
            if remaining is None
            else min(remaining, _UPBIT_MAX_DAY_CANDLES)
        )
        page = _fetch_upbit_daily_candle_page(
            symbol=symbol,
            count=count,
            to_time=to_time,
        )
        parsed = _parse_upbit_daily_candles(page)
        if not page:
            break
        if len(parsed) != len(page):
            raise MarketDataUnavailable("Upbit returned malformed daily candles.")
        oldest = min(candle.time for candle in parsed)
        if to_time is not None and oldest >= to_time:
            raise MarketDataUnavailable("Upbit candle pagination did not advance.")
        candles.update({candle.time: candle for candle in parsed})
        to_time = oldest
        if remaining is not None:
            remaining -= len(parsed)
        if len(parsed) < count:
            break
        if remaining is None or remaining > 0:
            sleep(0.12)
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
    if isinstance(value, bool) or not isinstance(value, Real):
        return None
    normalized = float(value)
    if (
        not math.isfinite(normalized)
        or normalized < 0
        or (not allow_zero and normalized == 0)
    ):
        return None
    return normalized
