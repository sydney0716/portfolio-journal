from datetime import UTC, datetime, timedelta

import pytest
from support import InMemoryPortfolioStore
from test_migrations import isolated_database  # noqa: F401

from app.migrate import apply_migrations
from app.store import (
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
