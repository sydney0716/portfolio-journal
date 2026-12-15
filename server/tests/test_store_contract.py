from datetime import UTC, datetime, timedelta

import pytest
from support import InMemoryPortfolioStore
from test_migrations import isolated_database  # noqa: F401

from app.migrate import apply_migrations
from app.store import (
    HISTORY_ARCHIVE_RANGE,
    HistoryCoverage,
    HistoryTarget,
    MarketUniverseMember,
    PostgresPortfolioStore,
    StoredMarketCandle,
    StoredMarketUniverse,
)


@pytest.fixture(params=["memory", "postgres"])
def contract_store(request):
    if request.param == "memory":
        yield InMemoryPortfolioStore()
        return
    url = request.getfixturevalue("isolated_database")
    apply_migrations(url)
    store = PostgresPortfolioStore(url)
    store.open()
    try:
        yield store
    finally:
        store.close()


def test_overlapping_cache_ranges_share_updated_candles(contract_store):
    now = datetime(2026, 8, 8, tzinfo=UTC)

    def write(range_name, days, price):
        candles = [
            StoredMarketCandle(
                time=now - timedelta(days=day),
                open=price,
                high=price,
                low=price,
                close=price,
                volume=1,
            )
            for day in days
        ]
        return contract_store.upsert_market_candles(
            provider="yfinance",
            provider_symbol="AAPL",
            interval="1d",
            adjusted=True,
            range_name=range_name,
            currency="USD",
            fetched_at=now,
            candles=candles,
        )

    write("6M", [1, 40], 100)
    returned = write("1M", [1], 200)
    assert len(returned.candles) == 1
    longer = contract_store.get_market_candles(
        provider="yfinance",
        provider_symbols=("AAPL",),
        interval="1d",
        adjusted=True,
        range_name="6M",
        start_time=now - timedelta(days=186),
    )
    assert [(c.close) for c in longer.candles] == [100, 200]
    shorter = contract_store.get_market_candles(
        provider="yfinance",
        provider_symbols=("AAPL",),
        interval="1d",
        adjusted=True,
        range_name="1M",
        start_time=now - timedelta(days=31),
    )
    assert [c.close for c in shorter.candles] == [200]

    lookup = {
        "provider": "yfinance",
        "provider_symbols": ("AAPL",),
        "interval": "1d",
        "adjusted": True,
        "range_name": None,
        "start_time": now - timedelta(days=2),
    }
    completed = contract_store.get_market_candles(**lookup, min_fetched_at=now)
    assert completed is not None
    assert [c.close for c in completed.candles] == [200]
    assert (
        contract_store.get_market_candles(
            **lookup, min_fetched_at=now + timedelta(seconds=1)
        )
        is None
    )


def test_archive_coverage_retires_targets_without_removing_shared_candles(
    contract_store,
):
    now = datetime(2026, 8, 8, tzinfo=UTC)
    day = now - timedelta(days=1)
    target = HistoryTarget("yfinance", "ABC", True, "US", "USD")
    contract_store.set_history_targets([target], complete=True)
    coverage = HistoryCoverage(target, day.date(), day.date(), now)
    candles = [StoredMarketCandle(day, 100, 101, 99, 100, 100)]
    contract_store.save_history_coverage(coverage, candles=candles, fetched_at=now)
    assert contract_store.history_targets() == [coverage]
    assert contract_store.history_status().covered == 1
    contract_store.upsert_market_candles(
        provider="yfinance",
        provider_symbol="ABC",
        interval="1d",
        adjusted=True,
        range_name="1M",
        currency="USD",
        candles=[StoredMarketCandle(day, 50, 51, 49, 50, 100)],
        fetched_at=now - timedelta(seconds=1),
    )
    contract_store.set_history_targets([], complete=True)
    assert contract_store.history_targets() == []
    assert contract_store.history_coverage("yfinance", "ABC", True) == coverage
    assert contract_store.history_status().candle_rows == 1
    batch = contract_store.get_market_candles(
        provider="yfinance",
        provider_symbols=("ABC",),
        interval="1d",
        adjusted=True,
        range_name=HISTORY_ARCHIVE_RANGE,
        start_time=day,
    )
    assert batch is not None and batch.candles == candles


def test_retry_after_later_write_is_same_effect(contract_store):
    first = {
        "owner_id": "primary",
        "expected_revision": 0,
        "ledger": {"value": 1},
        "idempotency_key": "first",
    }
    contract_store.replace(**first)
    contract_store.replace(
        owner_id="primary",
        expected_revision=1,
        ledger={"value": 2},
        idempotency_key="second",
    )
    retry = contract_store.replace(**first)
    assert retry.revision == 2
    assert retry.ledger == {"value": 2}


def test_market_universe_round_trip_and_replacement(contract_store):
    built = datetime(2026, 8, 8, 16, 15, tzinfo=UTC)
    brk = MarketUniverseMember("BRK.B", "Berkshire Hathaway", "Financials", 8.9e11)
    aapl = MarketUniverseMember("AAPL", "Apple", "Information Technology", 3.4e12)

    assert contract_store.get_market_universe("US") is None
    first = StoredMarketUniverse("US", built, (brk, aapl))
    contract_store.upsert_market_universe(first)
    assert contract_store.get_market_universe("US") == first
    assert contract_store.get_market_universe("KR") is None

    second = StoredMarketUniverse("US", built + timedelta(days=8), (aapl,))
    contract_store.upsert_market_universe(second)
    assert contract_store.get_market_universe("US") == second
