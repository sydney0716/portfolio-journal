from collections.abc import Callable, Iterable, Mapping

import yfinance

from .market_data import MarketDataUnavailable
from .models import SymbolSearchResult

_US_EXCHANGES = {"NMS", "NGM", "NCM", "NYQ", "ASE", "PCX", "BTS", "IEX"}
_KOREAN_SUFFIXES = {"KSC": ".KS", "KOE": ".KQ"}

Quote = Mapping[str, object]


def _load_quotes(query: str) -> Iterable[Quote]:
    search = yfinance.Search(
        query, max_results=25, news_count=0, lists_count=0, include_cb=False, timeout=5
    )
    if not isinstance(search.response.get("quotes"), list):
        raise TypeError("Missing quotes in the symbol search response.")
    return search.quotes


def search_symbols(
    query: str, *, load_quotes: Callable[[str], Iterable[Quote]] | None = None
) -> list[SymbolSearchResult]:
    query = query.strip()
    if not query:
        return []
    try:
        quotes = list((load_quotes or _load_quotes)(query))
    except Exception as error:
        raise MarketDataUnavailable("yfinance could not search for symbols.") from error

    results: dict[str, SymbolSearchResult] = {}
    for quote in quotes:
        result = _map_quote(quote)
        if result is not None:
            results.setdefault(result.ticker, result)
            if len(results) == 10:
                break
    return list(results.values())


def _map_quote(quote: Quote) -> SymbolSearchResult | None:
    match quote.get("quoteType"):
        case "EQUITY":
            asset_type = "stock"
        case "ETF":
            asset_type = "etf"
        case _:
            return None

    ticker = _text(quote, "symbol").upper()
    exchange = _text(quote, "exchange")
    suffix = _KOREAN_SUFFIXES.get(exchange)
    if suffix and ticker.endswith(suffix):
        ticker = ticker.removesuffix(suffix)
        market, currency = "KR", "KRW"
    elif exchange in _US_EXCHANGES:
        market, currency = "US", "USD"
    else:
        return None
    if not ticker or len(ticker) > 64:
        return None
    name = _text(quote, "longname") or _text(quote, "shortname") or ticker
    return SymbolSearchResult(
        ticker=ticker,
        name=name[:200],
        type=asset_type,
        market=market,
        currency=currency,
        sector=_text(quote, "sector")[:100],
    )


def _text(quote: Quote, key: str) -> str:
    value = quote.get(key)
    return value.strip() if isinstance(value, str) else ""
