from datetime import UTC, date, datetime, timedelta
from types import SimpleNamespace

from support import InMemoryPortfolioStore

from app import history
from app.history import MarketPreviousCloses
from app.market_types import PreviousCloseQuery, ProviderCandle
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
