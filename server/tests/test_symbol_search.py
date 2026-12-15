import pytest

from app.market_data import MarketDataUnavailable
from app.symbol_search import search_symbols


def test_search_maps_supported_listings_and_filters_duplicates():
    quotes = [
        {
            "symbol": "aapl",
            "longname": "Apple Inc.",
            "exchange": "NMS",
            "quoteType": "EQUITY",
            "sector": "Technology",
        },
        {"symbol": "AAPL", "exchange": "NYQ", "quoteType": "EQUITY"},
        {
            "symbol": "VOO",
            "shortname": "Vanguard S&P 500 ETF",
            "exchange": "PCX",
            "quoteType": "ETF",
        },
        {"symbol": "005930.KS", "exchange": "KSC", "quoteType": "EQUITY"},
        {"symbol": "247540.KQ", "exchange": "KOE", "quoteType": "EQUITY"},
        {"symbol": "0700.HK", "exchange": "HKG", "quoteType": "EQUITY"},
        {"symbol": "VFIAX", "exchange": "NMS", "quoteType": "MUTUALFUND"},
        {"symbol": "BTC-USD", "exchange": "CCC", "quoteType": "CRYPTOCURRENCY"},
        {"symbol": "005930", "exchange": "KSC", "quoteType": "EQUITY"},
    ]

    def load(query):
        assert query == "example"
        return quotes

    results = search_symbols(" example ", load_quotes=load)
    assert [
        (asset.ticker, asset.type, asset.market, asset.currency) for asset in results
    ] == [
        ("AAPL", "stock", "US", "USD"),
        ("VOO", "etf", "US", "USD"),
        ("005930", "stock", "KR", "KRW"),
        ("247540", "stock", "KR", "KRW"),
    ]
    assert [asset.name for asset in results] == [
        "Apple Inc.",
        "Vanguard S&P 500 ETF",
        "005930",
        "247540",
    ]
    assert [asset.sector for asset in results] == ["Technology", "", "", ""]


def test_search_limits_supported_results_in_provider_order():
    quotes = [
        {"symbol": f"TEST{index}", "exchange": "NYQ", "quoteType": "EQUITY"}
        for index in range(12)
    ]
    assert [
        result.ticker for result in search_symbols("test", load_quotes=lambda _: quotes)
    ] == [f"TEST{index}" for index in range(10)]


def test_provider_failure_is_wrapped():
    def fail(_):
        raise OSError("provider offline")

    with pytest.raises(MarketDataUnavailable, match="could not search"):
        search_symbols("test", load_quotes=fail)
