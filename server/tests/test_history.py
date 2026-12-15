from datetime import UTC, date, datetime, timedelta
from types import SimpleNamespace

import pandas as pd
import pytest
from support import InMemoryPortfolioStore

from app import history, market_data
from app.history import MarketHistoryService, MarketPreviousCloses
from app.market_data import YFinanceMarketDataProvider
from app.market_types import PreviousCloseQuery, ProviderCandle
from app.models import MarketDataHistoryRequest
from app.store import HistoryCoverage, HistoryTarget
from app.symbols import KoreanYahooSymbols
from app.toss import TossUnavailable


def test_listing_cache_expires_after_one_day_and_never_guesses():
    clock = SimpleNamespace(now=datetime(2026, 6, 5, tzinfo=UTC))
    calls = []

    def stocks(symbols):
        calls.append(list(symbols))
        if len(calls) == 1:
            return {"247540": "KOSDAQ", "005930": "KOSPI", "111111": "KR_ETC"}
        raise TossUnavailable("network")

    listings = KoreanYahooSymbols(SimpleNamespace(stocks=stocks), now=lambda: clock.now)
    tickers = ["247540.KS", "005930", "111111"]
    expected = {"247540": "247540.KQ", "005930": "005930.KS"}
    assert listings.resolve(tickers) == expected
    clock.now += timedelta(hours=23)
    assert listings.resolve(tickers) == expected
    assert calls == [["247540", "005930", "111111"]]
    clock.now += timedelta(hours=1)
    assert listings.resolve(tickers) == {}
    assert calls == [["247540", "005930", "111111"]] * 2


def test_previous_close_refetches_provisional_candle_and_reuses_completed_cache(
    monkeypatch,
):
    store = InMemoryPortfolioStore()
    session = date(2026, 6, 5)
    previous = datetime(2026, 6, 4, tzinfo=UTC)
    current = datetime(2026, 6, 5, tzinfo=UTC)
    query = PreviousCloseQuery("AAPL", "USD", True, session)
    store.upsert_market_candles(
        provider="yfinance",
        provider_symbol="AAPL",
        interval="1d",
        adjusted=True,
        range_name="3M",
        currency="USD",
        candles=[ProviderCandle(previous, 91, 95, 90, 93, 100)],
        fetched_at=previous.replace(hour=18),
    )
    calls = []

    def download(symbols, adjusted):
        calls.append((symbols, adjusted))
        if len(calls) == 1:
            raise OSError("Yahoo unavailable")
        return {
            "AAPL": [
                ProviderCandle(current, 113, 118, 112, 115, 100),
                ProviderCandle(previous, 91, 101, 90, 100, 100),
            ]
        }

    monkeypatch.setattr(history, "_download_daily_candles", download)
    cache = MarketPreviousCloses(store, now=lambda: current.replace(hour=14))
    assert cache.load([query]) == {}
    assert cache.load([query]) == {query: 100}
    assert cache.load([query]) == {query: 100}
    assert MarketPreviousCloses(store).load([query]) == {query: 100}
    assert calls == [(("AAPL",), True)] * 2


def history_request(range_name):
    return MarketDataHistoryRequest.model_validate(
        {
            "asset": {
                "ticker": "AAPL",
                "type": "stock",
                "market": "US",
                "currency": "USD",
            },
            "range": range_name,
            "interval": "1d",
        }
    )


@pytest.mark.parametrize(
    ("range_name", "included"),
    [("3Y", [105, 108]), ("5Y", [102, 105, 108]), ("ALL", [100, 102, 105, 108])],
)
def test_completed_archive_serves_long_ranges_without_provider(range_name, included):
    store = InMemoryPortfolioStore()
    now = datetime(2026, 6, 5, 14, tzinfo=UTC)
    latest = datetime(2026, 6, 4, tzinfo=UTC)
    target = HistoryTarget("yfinance", "AAPL", True, "US", "USD")
    candles = [
        ProviderCandle(latest - timedelta(days=days), price, price, price, price, 100)
        for days, price in [(1900, 100), (1600, 102), (1000, 105), (0, 108)]
    ]
    store.set_history_targets([target], complete=True)
    store.save_history_coverage(
        HistoryCoverage(
            target, candles[0].time.date(), latest.date(), now - timedelta(days=1)
        ),
        candles=candles,
        fetched_at=now - timedelta(days=1),
    )
    provider = YFinanceMarketDataProvider(
        index_symbols=[],
        history_loader=lambda *_: pytest.fail("Covered history called Yahoo"),
    )
    response = MarketHistoryService(
        provider=provider, store=store, now=lambda: now
    ).fetch_history(history_request(range_name))
    assert response.range == range_name
    assert response.freshness.status == "cached"
    assert [bar.close for bar in response.candles] == included


def test_uncovered_all_downloads_yahoo_max_then_uses_twelve_hour_cache(monkeypatch):
    now = datetime(2026, 6, 5, 14, tzinfo=UTC)
    calls = []

    def download(**options):
        calls.append(options)
        assert options["period"] == "max"
        return pd.DataFrame(
            {field: [100.0] for field in ("Open", "High", "Low", "Close", "Volume")},
            index=pd.to_datetime(["2000-01-03"]),
        )

    monkeypatch.setattr(
        market_data.yfinance, "Ticker", lambda _: SimpleNamespace(history=download)
    )
    service = MarketHistoryService(
        provider=YFinanceMarketDataProvider(index_symbols=[]),
        store=InMemoryPortfolioStore(),
        now=lambda: now,
    )
    assert service.fetch_history(history_request("ALL")).freshness.status == "fresh"
    assert service.fetch_history(history_request("ALL")).freshness.status == "cached"
    assert len(calls) == 1


def test_stale_archive_uses_normal_on_demand_freshness():
    store = InMemoryPortfolioStore()
    now = datetime(2026, 6, 5, 22, tzinfo=UTC)
    day = datetime(2026, 6, 4, tzinfo=UTC)
    target = HistoryTarget("yfinance", "AAPL", True, "US", "USD")
    store.set_history_targets([target], complete=True)
    store.save_history_coverage(
        HistoryCoverage(target, day.date(), day.date(), now - timedelta(days=1)),
        candles=[ProviderCandle(day, 100, 100, 100, 100, 100)],
        fetched_at=now - timedelta(days=1),
    )
    calls = []

    def load(*args):
        calls.append(args)
        return [ProviderCandle(day + timedelta(days=1), 101, 101, 101, 101, 100)]

    service = MarketHistoryService(
        provider=YFinanceMarketDataProvider(index_symbols=[], history_loader=load),
        store=store,
        now=lambda: now,
    )
    first = service.fetch_history(history_request("3Y"))
    second = service.fetch_history(history_request("3Y"))
    assert first.freshness.status == "fresh"
    assert second.freshness.status == "cached"
    assert first.candles[-1].close == second.candles[-1].close == 101
    assert calls == [("AAPL", "3Y", "1d", True)]


def test_upbit_full_history_pages_to_listing(monkeypatch):
    now = datetime(2026, 6, 5, tzinfo=UTC)
    calls = []

    def page(*, symbol, count, to_time):
        assert (symbol, count) == ("KRW-BTC", 2)
        calls.append(to_time)
        dates = {
            now: [now - timedelta(days=1), now - timedelta(days=2)],
            now - timedelta(days=2): [now - timedelta(days=3)],
        }
        return [
            {
                "candle_date_time_utc": day.isoformat(),
                "opening_price": 10,
                "high_price": 11,
                "low_price": 9,
                "trade_price": 10,
                "candle_acc_trade_volume": 100,
            }
            for day in dates[to_time]
        ]

    monkeypatch.setattr(market_data, "_UPBIT_MAX_DAY_CANDLES", 2)
    monkeypatch.setattr(market_data, "sleep", lambda _: None)
    monkeypatch.setattr(market_data, "_fetch_upbit_daily_candle_page", page)
    bars = market_data._collect_upbit_daily_candles("KRW-BTC", None, now)
    assert [bar.time.day for bar in bars] == [2, 3, 4]
    assert calls == [now, now - timedelta(days=2)]
