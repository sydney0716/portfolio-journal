from __future__ import annotations

import os
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime
from pathlib import Path
from threading import Barrier

import psycopg
import pytest

from app.store import PostgresPortfolioStore, RevisionConflict, StoredMarketCandle

DATABASE_URL = os.environ.get("TEST_DATABASE_URL")
pytestmark = pytest.mark.skipif(
    not DATABASE_URL,
    reason="TEST_DATABASE_URL is not configured.",
)


@pytest.fixture
def store() -> PostgresPortfolioStore:
    assert DATABASE_URL is not None
    migrations = sorted((Path(__file__).parents[1] / "migrations").glob("*.sql"))
    with psycopg.connect(DATABASE_URL, autocommit=True) as connection:
        for migration in migrations:
            connection.execute(migration.read_text())
        connection.execute(
            """
            TRUNCATE
                market_candle_fetches,
                market_candles,
                portfolio_requests,
                portfolio_state
            """
        )
    result = PostgresPortfolioStore(DATABASE_URL)
    result.open()
    try:
        yield result
    finally:
        result.close()


def ledger(cash: float) -> dict:
    return {
        "ledgerSchemaVersion": 1,
        "calculationPolicyVersion": "financial-calculation-policy-v3",
        "baseCurrency": "KRW",
        "cashBalances": {"KRW": cash, "USD": 0},
        "cashBalancesAreOpeningBalances": True,
        "assets": [],
        "transactions": [],
        "journalEntries": [],
    }


def test_persists_and_reads_portfolio(store: PostgresPortfolioStore) -> None:
    saved = store.replace(
        owner_id="primary",
        expected_revision=0,
        ledger=ledger(100),
        idempotency_key="initialize",
    )

    assert saved.revision == 1
    assert store.get("primary") == saved


def test_serializes_concurrent_first_writes(
    store: PostgresPortfolioStore,
) -> None:
    barrier = Barrier(2)

    def write(key: str, cash: float):
        barrier.wait()
        try:
            return store.replace(
                owner_id="primary",
                expected_revision=0,
                ledger=ledger(cash),
                idempotency_key=key,
            )
        except RevisionConflict as error:
            return error

    with ThreadPoolExecutor(max_workers=2) as executor:
        results = list(
            executor.map(
                lambda values: write(*values),
                [("first", 1), ("second", 2)],
            )
        )

    revisions = [item.revision for item in results if not isinstance(
        item, RevisionConflict
    )]
    conflicts = [item for item in results if isinstance(item, RevisionConflict)]
    assert revisions == [1]
    assert len(conflicts) == 1
    assert conflicts[0].current_revision == 1


def test_serializes_concurrent_idempotent_retries(
    store: PostgresPortfolioStore,
) -> None:
    barrier = Barrier(2)

    def write():
        barrier.wait()
        return store.replace(
            owner_id="primary",
            expected_revision=0,
            ledger=ledger(100),
            idempotency_key="same-request",
        )

    with ThreadPoolExecutor(max_workers=2) as executor:
        results = list(executor.map(lambda _: write(), range(2)))

    assert [item.revision for item in results] == [1, 1]


def test_persists_and_reads_market_candle_cache(
    store: PostgresPortfolioStore,
) -> None:
    fetched_at = datetime(2026, 8, 8, tzinfo=UTC)
    saved = store.upsert_market_candles(
        provider="yfinance",
        provider_symbol="005930.KQ",
        interval="1d",
        adjusted=True,
        range_name="1M",
        currency="KRW",
        fetched_at=fetched_at,
        candles=[
            StoredMarketCandle(
                time=datetime(2026, 8, 7, tzinfo=UTC),
                open=80_000,
                high=83_000,
                low=79_000,
                close=82_000,
                volume=12_345_678,
            )
        ],
    )
    fetched = store.get_market_candles(
        provider="yfinance",
        provider_symbols=("005930.KS", "005930.KQ"),
        interval="1d",
        adjusted=True,
        range_name="1M",
        start_time=datetime(2026, 7, 8, tzinfo=UTC),
    )

    assert fetched == saved
    assert fetched is not None
    assert fetched.provider_symbol == "005930.KQ"
    assert fetched.candles[0].close == 82_000
