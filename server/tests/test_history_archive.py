from datetime import UTC, date, datetime, timedelta
from threading import Event
from types import SimpleNamespace

import pandas as pd
import pytest
from support import InMemoryPortfolioStore

from app import history_archive, history_status
from app.history_archive import HistoryArchiveWorker, discover_targets
from app.market_types import ProviderCandle
from app.store import HistoryCoverage, HistoryTarget
from app.toss import TossSector, TossSectorStock

NOW = datetime(2026, 6, 3, tzinfo=UTC)


def bar(day, close=50):
    timestamp = datetime.combine(day, datetime.min.time(), UTC)
    return ProviderCandle(timestamp, close, close, close, close, 100)


def seed(store, target, last_day, *, full_at=NOW):
    store.save_history_coverage(
        HistoryCoverage(
            target, first_date=last_day, last_date=last_day, last_full_at=full_at
        ),
        candles=[bar(last_day)],
        fetched_at=full_at,
    )


@pytest.mark.parametrize("use_toss", [False, True])
def test_targets_include_catalog_indicators_sp_share_classes_and_kr_top_50(
    monkeypatch, use_toss
):
    store = InMemoryPortfolioStore()
    store.replace(
        owner_id="primary",
        expected_revision=0,
        idempotency_key="initial",
        ledger={
            "assets": [
                {
                    "ticker": "005930",
                    "type": "stock",
                    "currency": "KRW",
                    "market": "KR",
                },
                {"ticker": "VOO", "type": "etf", "currency": "USD", "market": "US"},
                {
                    "ticker": "DOGE",
                    "type": "crypto",
                    "currency": "KRW",
                    "market": "Upbit",
                },
                {"ticker": "USD", "type": "cash", "currency": "USD", "market": "US"},
            ]
        },
    )
    monkeypatch.setattr(
        history_archive,
        "_load_constituents",
        lambda: [
            SimpleNamespace(ticker="GOOG"),
            SimpleNamespace(ticker="GOOGL"),
            SimpleNamespace(ticker="BRK.B"),
        ],
    )
    calls = []

    def sector_stocks(sector, market):
        assert market == "KR"
        calls.append(sector)
        numbers = range(1, 56) if sector == "1" else range(50, 56)
        return [TossSectorStock(f"{i:06d}", str(i), i, "KRW") for i in numbers]

    toss = (
        SimpleNamespace(
            sectors=lambda: [
                TossSector("1", "One", 0, None),
                TossSector("2", "Two", 0, None),
                TossSector("3", "Child", 1, "1"),
            ],
            sector_stocks=sector_stocks,
            stocks=lambda codes: {code: "KOSDAQ" for code in codes},
        )
        if use_toss
        else None
    )
    korea = history_archive.KoreanYahooSymbols(toss) if toss else None
    targets, complete = discover_targets(store, "primary", toss, korea)
    assert complete
    symbols = {target.symbol: target for target in targets}
    assert {
        s for s, target in symbols.items() if target.adjusted and target.market == "US"
    } == {"VOO", "GOOG", "GOOGL", "BRK-B", "SPY", "ONEQ", "AGG"}
    assert {s for s, target in symbols.items() if not target.adjusted} == {
        "^GSPC",
        "^IXIC",
        "^KS11",
        "^KQ11",
        "KRW=X",
        "KRW-DOGE",
    }
    assert symbols["KRW-DOGE"].provider == "upbit"
    korean = {
        s for s, target in symbols.items() if target.adjusted and target.market == "KR"
    }
    if use_toss:
        assert korean == {"005930.KQ", *(f"{i:06d}.KQ" for i in range(6, 56))}
        assert calls == ["1", "2"]
    else:
        assert korean == {"005930.KS", "005930.KQ"}
        assert calls == []


def test_backfill_records_success_failure_retry_and_leaves_retired_candles(monkeypatch):
    store = InMemoryPortfolioStore()
    clock = SimpleNamespace(now=NOW)
    equity = HistoryTarget("yfinance", "ABC", True, "US", "USD")
    crypto = HistoryTarget("upbit", "KRW-XYZ", False, "CRYPTO", "KRW")
    active = [equity, crypto]
    monkeypatch.setattr(history_archive, "discover_targets", lambda *_: (active, True))
    monkeypatch.setattr(history_archive, "_FULL_PAUSE_SECONDS", 0)
    calls = []

    def yahoo(symbol, period, interval, adjusted):
        calls.append(symbol)
        assert (period, interval, adjusted) == ("ALL", "1d", True)
        return [bar(date(2010, 5, 4)), bar(date(2026, 6, 2))]

    def upbit(symbol, count, before):
        calls.append(symbol)
        assert count is None
        if calls.count(symbol) == 1:
            raise OSError("provider returned private ticker information")
        return [bar(date(2018, 3, 4)), bar(date(2026, 6, 2))]

    monkeypatch.setattr(history_archive, "_load_yfinance_daily_candles", yahoo)
    monkeypatch.setattr(history_archive, "_collect_upbit_daily_candles", upbit)
    worker = HistoryArchiveWorker(store, "primary", now=lambda: clock.now)
    worker.run_once(Event())
    first = store.history_coverage("yfinance", "ABC", True)
    failed = store.history_coverage("upbit", "KRW-XYZ", False)
    assert (first.first_date, first.last_full_at) == (date(2010, 5, 4), NOW)
    assert failed.last_full_at is None
    assert failed.last_error == "full-download"
    assert failed.retry_at == NOW + timedelta(hours=6)
    assert calls.count("ABC") == calls.count("KRW-XYZ") == 1
    clock.now = failed.retry_at - timedelta(seconds=1)
    worker.run_once(Event())
    assert calls.count("KRW-XYZ") == 1
    clock.now = failed.retry_at
    worker.run_once(Event())
    assert store.history_status().covered == 2
    assert calls.count("KRW-XYZ") == 2
    assert store.history_coverage("upbit", "KRW-XYZ", False).last_error is None

    active.remove(crypto)
    clock.now += timedelta(days=1)
    # Target discovery commits before the worker checks the stop flag for downloads.
    stopped = Event()
    stopped.set()
    worker.run_once(stopped)
    assert store.history_targets()[0].target == equity
    assert store.history_status().targets == 1
    assert store.history_status().candle_rows == 4
    assert store.history_coverage("upbit", "KRW-XYZ", False).first_date == date(
        2018, 3, 4
    )


def test_top_up_uses_exchange_cutoffs_and_batches_at_most_50(monkeypatch):
    store = InMemoryPortfolioStore()
    clock = SimpleNamespace(now=NOW + timedelta(minutes=29))
    stocks = [
        HistoryTarget("yfinance", f"{i:06d}.KS", True, "KR", "KRW") for i in range(51)
    ]
    us = HistoryTarget("yfinance", "ABC", True, "US", "USD")
    fx = HistoryTarget("yfinance", "KRW=X", False, "FX", "KRW")
    crypto = HistoryTarget("upbit", "KRW-BTC", False, "CRYPTO", "KRW")
    targets = [*stocks, us, fx, crypto]
    store.set_history_targets(targets, complete=True)
    for target in targets:
        seed(store, target, date(2026, 6, 1 if target == crypto else 2))
    monkeypatch.setattr(history_archive, "discover_targets", lambda *_: (targets, True))
    yahoo_calls = []
    upbit_calls = []

    def yahoo(symbols, **options):
        yahoo_calls.append((list(symbols), options))
        return pd.DataFrame(
            {
                (symbol, field): [51, 52]
                for symbol in symbols
                for field in ("Open", "High", "Low", "Close", "Volume")
            },
            index=pd.to_datetime(["2026-06-02", "2026-06-03"]),
        )

    def upbit(symbol, count, before):
        upbit_calls.append((symbol, count, before))
        return [bar(date(2026, 6, 2))]

    monkeypatch.setattr(history_archive.yfinance, "download", yahoo)
    monkeypatch.setattr(history_archive, "_collect_upbit_daily_candles", upbit)
    worker = HistoryArchiveWorker(store, "primary", now=lambda: clock.now)
    worker.run_once(Event())
    assert not yahoo_calls and not upbit_calls
    clock.now += timedelta(minutes=1)
    worker.run_once(Event())
    assert upbit_calls == [("KRW-BTC", 10, NOW)]
    assert not yahoo_calls

    clock.now = NOW.replace(hour=7, minute=29)
    worker.run_once(Event())
    assert not yahoo_calls
    clock.now += timedelta(minutes=1)
    worker.run_once(Event())
    assert [len(symbols) for symbols, _ in yahoo_calls] == [50, 1]
    assert {symbol for symbols, _ in yahoo_calls for symbol in symbols} == {
        t.symbol for t in stocks
    }
    assert all(
        options["start"] == "2026-05-25" and options["end"] == "2026-06-04"
        for _, options in yahoo_calls
    )

    clock.now = NOW.replace(hour=21, minute=29)
    worker.run_once(Event())
    assert len(yahoo_calls) == 2
    clock.now += timedelta(minutes=1)
    worker.run_once(Event())
    assert {
        (tuple(symbols), options["auto_adjust"]) for symbols, options in yahoo_calls[2:]
    } == {(("ABC",), True), (("KRW=X",), False)}
    # A replacement worker reads the saved schedule.
    HistoryArchiveWorker(store, "primary", now=lambda: clock.now).run_once(Event())
    assert len(yahoo_calls) == 4
    assert len(upbit_calls) == 1


def test_rolling_refresh_selects_oldest_seventh_and_persists_daily_budget(monkeypatch):
    store = InMemoryPortfolioStore()
    targets = [HistoryTarget("yfinance", f"E{i}", True, "US", "USD") for i in range(8)]
    store.set_history_targets(targets, complete=True)
    for i, target in enumerate(targets, start=1):
        seed(store, target, date(2026, 6, 2), full_at=NOW - timedelta(days=i))
    monkeypatch.setattr(history_archive, "discover_targets", lambda *_: (targets, True))
    monkeypatch.setattr(history_archive, "_FULL_PAUSE_SECONDS", 0)
    calls = []

    def yahoo(symbol, *args):
        calls.append(symbol)
        return [bar(date(2026, 6, 2), 60)]

    monkeypatch.setattr(history_archive, "_load_yfinance_daily_candles", yahoo)
    for _ in range(2):
        HistoryArchiveWorker(store, "primary", now=lambda: NOW).run_once(Event())
    assert calls == ["E7", "E6"]


def test_status_cli_outputs_counts_and_dates_without_symbols(monkeypatch, capsys):
    store = InMemoryPortfolioStore()
    target = HistoryTarget("yfinance", "PRIVATE_TICKER", True, "US", "USD")
    store.set_history_targets([target], complete=True)
    seed(store, target, date(2026, 6, 2))
    monkeypatch.setenv("DATABASE_URL", "test-only")
    monkeypatch.setattr(history_status, "PostgresPortfolioStore", lambda _: store)
    history_status.main()
    assert capsys.readouterr().out.splitlines() == [
        "Target symbols: 1",
        "Covered: 1",
        "Pending: 0",
        "Failed: 0",
        "Total candle rows: 1",
        "Oldest date: 2026-06-02",
        "Newest date: 2026-06-02",
    ]
