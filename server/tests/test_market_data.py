import json
from datetime import UTC, datetime
from io import BytesIO
from types import SimpleNamespace

import pytest

from app import market_data
from app.market_data import (
    MarketDataUnavailable,
    ProviderCandle,
    ProviderQuote,
    YFinanceMarketDataProvider,
    _parse_upbit_daily_candles,
)
from app.models import MarketDataHistoryRequest, MarketDataSnapshotRequest
from app.toss import TossIndicatorPrice, TossPrice, TossUnavailable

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


def snapshot_assets(*entries):
    return [
        {"ticker": ticker, "type": kind, "market": market, "currency": currency}
        for ticker, kind, market, currency in entries
    ]


def test_mixed_snapshot_uses_toss_yahoo_and_upbit(monkeypatch):
    kr_time = datetime.fromisoformat("2026-07-28T15:30:00+09:00")
    # In New York the quote is still on July 27.
    us_time = datetime.fromisoformat("2026-07-28T04:00:00+09:00")
    yahoo_calls = []

    def toss_prices(symbols):
        assert list(symbols) == ["069500", "AAPL"]
        return {
            "069500": TossPrice(110, "KRW", kr_time),
            "AAPL": TossPrice(210, "USD", us_time),
        }

    def previous_closes(queries):
        values = {
            "069500.KS": 100,
            "AAPL": 200,
            "KRW=X": 1375,
            "^KS11": 3200,
            "^KQ11": 850,
        }
        result = {}
        for query in queries:
            if query.symbol == "AAPL":
                assert query.session_date.day == 27
            elif query.symbol != "KRW=X":
                assert query.session_date.day == 28
            assert query.adjusted == (query.symbol in {"069500.KS", "AAPL"})
            result[query] = values[query.symbol]
        return result

    def toss_indices(symbols):
        assert list(symbols) == ["KOSPI", "KOSDAQ"]
        return {
            "KOSPI": TossIndicatorPrice(3300, kr_time),
            "KOSDAQ": TossIndicatorPrice(900, kr_time),
        }

    def load_yahoo(symbols):
        yahoo_calls.append(list(symbols))
        return {
            "^GSPC": quote(6400, previous_close=6350),
            "^IXIC": quote(22100, previous_close=22000),
        }

    def call_upbit(request, timeout):
        assert request.full_url == "https://api.upbit.com/v1/ticker?markets=KRW-BTC"
        assert timeout == 10
        payload = [
            {
                "market": "KRW-BTC",
                "trade_price": 100_000_000,
                "prev_closing_price": 90_000_000,
                "trade_timestamp": int(AS_OF.timestamp() * 1000),
            },
            {"market": "KRW-ETH", "trade_price": 2000},
        ]
        response = BytesIO(json.dumps(payload).encode())
        response.status = 200
        return response

    monkeypatch.setattr(market_data.urllib.request, "urlopen", call_upbit)
    provider = YFinanceMarketDataProvider(
        index_symbols=["^GSPC", "^IXIC", "^KS11", "^KQ11"],
        quote_loader=load_yahoo,
        previous_closes=previous_closes,
        toss=SimpleNamespace(
            prices=toss_prices,
            stocks=lambda symbols: (
                {"069500": "KOSPI"} if list(symbols) == ["069500"] else {}
            ),
            indicator_prices=toss_indices,
            exchange_rate=lambda base, quote: {("USD", "KRW"): 1390}[(base, quote)],
        ),
    )
    response = provider.fetch_snapshot(
        MarketDataSnapshotRequest(
            assets=snapshot_assets(
                ("069500.KS", "etf", "KR", "KRW"),
                ("AAPL", "stock", "US", "USD"),
                ("BTC", "crypto", "KR", "KRW"),
            )
        )
    )
    assert yahoo_calls == [["^GSPC", "^IXIC"]]
    assert response.provider == "toss"
    assert response.exchange_rates == {"KRW": 1.0, "USD": 1390}
    assert response.failed_symbols == []
    assert [(row.provider_symbol, row.source) for row in response.quotes] == [
        ("069500", "toss"),
        ("AAPL", "toss"),
        ("KRW-BTC", "upbit"),
    ]
    assert [row.day_change_percent for row in response.quotes] == pytest.approx(
        [0.10, 0.05, 100 / 90 - 1]
    )
    assert response.quotes[2].market_time == AS_OF
    assert response.as_of == kr_time
    fx, sp500, nasdaq, kospi, kosdaq = response.indicators
    assert [(row.id, row.source) for row in response.indicators] == [
        ("USD_KRW", "toss"),
        ("SP500", "yfinance"),
        ("NASDAQ", "yfinance"),
        ("KOSPI", "toss"),
        ("KOSDAQ", "toss"),
    ]
    assert fx.as_of is None
    assert [
        fx.day_change_percent,
        kospi.day_change_percent,
        kosdaq.day_change_percent,
    ] == (pytest.approx([1390 / 1375 - 1, 3300 / 3200 - 1, 900 / 850 - 1]))
    assert sp500.value == 6400 and nasdaq.value == 22100


@pytest.mark.parametrize("toss_fails", [False, True])
def test_toss_live_failure_never_uses_yahoo_substitutes(toss_fails):
    def unavailable(*args):
        raise TossUnavailable("network")

    def load_yahoo(symbols):
        assert list(symbols) == ["^GSPC"]
        # Even if Yahoo produces an unsolicited substitute, Toss owns these symbols.
        return {
            "^GSPC": quote(6400, previous_close=6350),
            "000660.KQ": quote(110, currency="KRW"),
            "MSFT": quote(400),
            "KRW=X": quote(1300, previous_close=1250),
            "^KS11": quote(3000, previous_close=2999),
        }

    provider = YFinanceMarketDataProvider(
        index_symbols=["^KS11", "^KQ11", "^GSPC"],
        toss=SimpleNamespace(
            prices=unavailable
            if toss_fails
            else lambda _: {"MSFT": TossPrice(410, "USD", AS_OF)},
            indicator_prices=unavailable if toss_fails else lambda _: {},
            exchange_rate=unavailable,
        ),
        quote_loader=load_yahoo,
    )
    response = provider.fetch_snapshot(
        MarketDataSnapshotRequest(
            assets=snapshot_assets(
                ("000660", "stock", "KR", "KRW"),
                ("MSFT", "stock", "US", "USD"),
                ("GONE", "stock", "US", "USD"),
            )
        )
    )
    missing = ["000660", "GONE", "KRW=X", "^KS11", "^KQ11"]
    if toss_fails:
        assert response.quotes == []
        missing.insert(1, "MSFT")
    else:
        assert [
            (item.price, item.source, item.day_change_percent)
            for item in response.quotes
        ] == [(410, "toss", None)]
    assert response.failed_symbols == missing
    assert response.exchange_rates == {"KRW": 1.0}
    assert [(row.id, row.source) for row in response.indicators] == [
        ("SP500", "yfinance")
    ]


def test_toss_preserves_rates_when_the_previous_close_is_unavailable():
    provider = YFinanceMarketDataProvider(
        index_symbols=["^KS11"],
        previous_closes=lambda _: {},
        toss=SimpleNamespace(
            indicator_prices=lambda _: {"KOSPI": TossIndicatorPrice(3300, AS_OF)},
            exchange_rate=lambda *_: 1390,
        ),
    )
    response = provider.fetch_snapshot(MarketDataSnapshotRequest(assets=[]))
    assert response.exchange_rates["USD"] == 1390
    assert response.indicators == []
    assert response.failed_symbols == ["^KS11"]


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
                "ticker": "BTC-DOGE",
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
