from datetime import UTC, datetime

import pytest

from app.market_data import (
    MarketDataUnavailable,
    ProviderCandle,
    ProviderQuote,
    YFinanceMarketDataProvider,
    _parse_upbit_daily_candles,
)
from app.models import MarketDataHistoryRequest, MarketDataSnapshotRequest

AS_OF = datetime(2026, 7, 28, tzinfo=UTC)


def quote(
    price: float,
    *,
    previous_close: float | None = None,
    currency: str = "USD",
) -> ProviderQuote:
    return ProviderQuote(
        price=price,
        previous_close=previous_close,
        currency=currency,
        market_time=AS_OF,
    )


def candle(close: float = 200) -> ProviderCandle:
    return ProviderCandle(
        time=AS_OF,
        open=190,
        high=205,
        low=188,
        close=close,
        volume=1000,
    )


def test_maps_us_and_korean_assets_fx_and_indices() -> None:
    requested_symbols: list[str] = []

    def load(symbols):
        requested_symbols.extend(symbols)
        return {
            "AAPL": quote(200, previous_close=190),
            "005930.KS": quote(
                82000,
                previous_close=80000,
                currency="KRW",
            ),
            "KRW=X": quote(1380, previous_close=1375, currency="KRW"),
            "^GSPC": quote(6400, previous_close=6350),
        }

    provider = YFinanceMarketDataProvider(
        index_symbols=["^GSPC"],
        quote_loader=load,
    )
    response = provider.fetch_snapshot(
        MarketDataSnapshotRequest.model_validate(
            {
                "assets": [
                    {
                        "ticker": "AAPL",
                        "type": "stock",
                        "market": "US",
                        "currency": "USD",
                    },
                    {
                        "ticker": "005930",
                        "type": "stock",
                        "market": "KR",
                        "currency": "KRW",
                    },
                ],
                "includeExchangeRates": True,
                "includeIndices": True,
            }
        )
    )

    assert set(requested_symbols) == {
        "AAPL",
        "005930.KS",
        "005930.KQ",
        "KRW=X",
        "^GSPC",
    }
    assert [item.symbol for item in response.quotes] == ["AAPL", "005930"]
    assert response.quotes[1].provider_symbol == "005930.KS"
    assert response.quotes[1].currency == "KRW"
    assert response.exchange_rates == {"KRW": 1.0, "USD": 1380}
    assert [item.id for item in response.indicators] == ["USD_KRW", "SP500"]
    assert response.failed_symbols == []


def test_reports_missing_symbols_without_rejecting_available_quotes() -> None:
    provider = YFinanceMarketDataProvider(
        index_symbols=[],
        quote_loader=lambda _: {"AAPL": quote(200)},
    )
    response = provider.fetch_snapshot(
        MarketDataSnapshotRequest.model_validate(
            {
                "assets": [
                    {
                        "ticker": "AAPL",
                        "type": "stock",
                        "market": "US",
                        "currency": "USD",
                    },
                    {
                        "ticker": "MISSING",
                        "type": "etf",
                        "market": "US",
                        "currency": "USD",
                    },
                ],
                "includeExchangeRates": False,
                "includeIndices": False,
            }
        )
    )

    assert [item.symbol for item in response.quotes] == ["AAPL"]
    assert response.failed_symbols == ["MISSING"]
    assert response.exchange_rates == {"KRW": 1.0}


def test_history_tries_korean_yfinance_suffix_candidates() -> None:
    calls: list[tuple[str, str, str, bool]] = []

    def load(symbol: str, range_name: str, interval: str, adjusted: bool):
        calls.append((symbol, range_name, interval, adjusted))
        if symbol == "005930.KQ":
            return [candle(close=82000)]
        return []

    provider = YFinanceMarketDataProvider(
        index_symbols=[],
        history_loader=load,
    )
    request = MarketDataHistoryRequest.model_validate(
        {
            "asset": {
                "ticker": "005930",
                "type": "stock",
                "market": "KR",
                "currency": "KRW",
            },
            "range": "3M",
            "interval": "1d",
        }
    )

    query = provider.resolve_history_query(request)
    result = provider.fetch_history(query)

    assert query.candidate_symbols == ("005930.KS", "005930.KQ")
    assert calls == [
        ("005930.KS", "3M", "1d", True),
        ("005930.KQ", "3M", "1d", True),
    ]
    assert result.provider == "yfinance"
    assert result.provider_symbol == "005930.KQ"
    assert result.adjusted is True
    assert result.candles[0].close == 82000


@pytest.mark.parametrize(
    "identifier,symbol,currency",
    [
        ("SP500", "^GSPC", "USD"),
        ("NASDAQ", "^IXIC", "USD"),
        ("KOSPI", "^KS11", "KRW"),
        ("KOSDAQ", "^KQ11", "KRW"),
        ("USD_KRW", "KRW=X", "KRW"),
    ],
)
def test_indicator_history_maps_dashboard_id_to_unadjusted_yfinance_symbol(
    identifier: str, symbol: str, currency: str
) -> None:
    calls: list[tuple[str, str, str, bool]] = []

    def load(symbol: str, range_name: str, interval: str, adjusted: bool):
        calls.append((symbol, range_name, interval, adjusted))
        return [candle()]

    provider = YFinanceMarketDataProvider(index_symbols=[], history_loader=load)
    request = MarketDataHistoryRequest.model_validate(
        {
            "asset": {
                "ticker": identifier,
                "type": "indicator",
                "market": "Upbit",
                "currency": currency,
            },
            "range": "1Y",
            "interval": "1d",
        }
    )

    query = provider.resolve_history_query(request)
    result = provider.fetch_history(query)

    assert query.candidate_symbols == (symbol,)
    assert calls == [(symbol, "1Y", "1d", False)]
    assert result.provider == "yfinance"
    assert result.provider_symbol == symbol
    assert result.currency == currency
    assert result.adjusted is False
    assert result.candles == [candle()]


def test_history_maps_supported_crypto_to_upbit_and_parses_payload() -> None:
    requested_symbols: list[str] = []

    def load(symbol: str, range_name: str, interval: str):
        requested_symbols.append(symbol)
        return [candle(close=103_500_000)]

    provider = YFinanceMarketDataProvider(
        index_symbols=[],
        upbit_history_loader=load,
    )
    request = MarketDataHistoryRequest.model_validate(
        {
            "asset": {
                "ticker": "BTC",
                "type": "crypto",
                "market": "Upbit",
                "currency": "KRW",
            },
            "range": "1M",
            "interval": "1d",
        }
    )

    query = provider.resolve_history_query(request)
    result = provider.fetch_history(query)
    parsed = _parse_upbit_daily_candles(
        [
            {
                "candle_date_time_utc": "2026-08-07T00:00:00",
                "opening_price": 102_000_000,
                "high_price": 104_000_000,
                "low_price": 101_000_000,
                "trade_price": 103_500_000,
                "candle_acc_trade_volume": 1234.5,
            }
        ]
    )

    assert query.provider == "upbit"
    assert query.candidate_symbols == ("KRW-BTC",)
    assert query.adjusted is False
    assert requested_symbols == ["KRW-BTC"]
    assert result.provider_symbol == "KRW-BTC"
    assert result.currency == "KRW"
    assert parsed == [
        ProviderCandle(
            time=datetime(2026, 8, 7, tzinfo=UTC),
            open=102_000_000,
            high=104_000_000,
            low=101_000_000,
            close=103_500_000,
            volume=1234.5,
        )
    ]


def test_history_rejects_unsupported_upbit_crypto_symbol() -> None:
    provider = YFinanceMarketDataProvider(index_symbols=[])
    request = MarketDataHistoryRequest.model_validate(
        {
            "asset": {
                "ticker": "KRW-DOGE",
                "type": "crypto",
                "market": "Upbit",
                "currency": "KRW",
            },
            "range": "1M",
            "interval": "1d",
        }
    )

    with pytest.raises(MarketDataUnavailable):
        provider.resolve_history_query(request)
