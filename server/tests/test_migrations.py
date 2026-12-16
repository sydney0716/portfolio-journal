from __future__ import annotations

import os
from datetime import UTC, date, datetime, timedelta
from pathlib import Path
from uuid import uuid4

import psycopg
import pytest
from psycopg.conninfo import make_conninfo
from psycopg.types.json import Jsonb

from app.migrate import apply_migrations
from app.store import MarketUniverseMember, PostgresPortfolioStore, StoredMarketUniverse

SOURCE = Path(__file__).parents[1] / "migrations"


@pytest.fixture
def isolated_database():
    url = os.environ.get("TEST_DATABASE_URL")
    if not url:
        pytest.skip("TEST_DATABASE_URL is not configured.")
    schema = "migration_test_" + uuid4().hex
    with psycopg.connect(url, autocommit=True) as connection:
        connection.execute(f'CREATE SCHEMA "{schema}"')
    scoped = make_conninfo(url, options=f"-c search_path={schema}")
    try:
        yield scoped
    finally:
        with psycopg.connect(url, autocommit=True) as connection:
            connection.execute(f'DROP SCHEMA "{schema}" CASCADE')


def test_fresh_migrations_and_rerun(isolated_database):
    applied = apply_migrations(isolated_database)
    assert applied == sorted(p.name for p in SOURCE.glob("*.sql"))
    assert apply_migrations(isolated_database) == []


def test_upgrade_001_preserves_ledger_and_resets_only_yfinance_cache(isolated_database):
    with psycopg.connect(isolated_database) as connection:
        connection.execute((SOURCE / "001_create_portfolio_state.sql").read_text())
        connection.execute(
            "INSERT INTO portfolio_state VALUES ('primary',7,'{}',now())"
        )
    apply_migrations(isolated_database)
    with psycopg.connect(isolated_database) as connection:
        assert connection.execute(
            "SELECT revision,ledger FROM portfolio_state"
        ).fetchone() == (7, {})
        assert connection.execute(
            "SELECT 1 FROM schema_migrations WHERE name = %s",
            ("004_create_market_universe.sql",),
        ).fetchone() == (1,)
        assert connection.execute("SELECT * FROM market_universe").fetchall() == []


def test_failed_batch_rolls_back_sql_and_migration_tracking(
    isolated_database, tmp_path
):
    (tmp_path / "001_good.sql").write_text("CREATE TABLE must_rollback (id int);")
    (tmp_path / "002_bad.sql").write_text("INSERT INTO nonexistent_table VALUES (1);")
    with pytest.raises(psycopg.errors.UndefinedTable):
        apply_migrations(isolated_database, tmp_path)
    with psycopg.connect(isolated_database) as connection:
        assert connection.execute(
            "SELECT to_regclass('must_rollback'),to_regclass('schema_migrations')"
        ).fetchone() == (None, None)
    (tmp_path / "002_bad.sql").write_text("INSERT INTO must_rollback VALUES (1);")
    assert apply_migrations(isolated_database, tmp_path) == [
        "001_good.sql",
        "002_bad.sql",
    ]


def test_market_universe_source_upgrade_preserves_existing_members(isolated_database):
    built_at = datetime(2026, 6, 5, tzinfo=UTC)
    member = MarketUniverseMember("005930.KS", "Samsung", "Technology", 700)
    with psycopg.connect(isolated_database) as connection:
        connection.execute((SOURCE / "004_create_market_universe.sql").read_text())
        connection.execute(
            "INSERT INTO market_universe VALUES (%s, %s, %s)",
            (
                "KR",
                built_at,
                Jsonb(
                    [
                        {
                            "ticker": "005930.KS",
                            "name": "Samsung",
                            "sector": "Technology",
                            "market_cap": 700,
                        }
                    ]
                ),
            ),
        )

    assert "005_add_market_universe_source.sql" in apply_migrations(isolated_database)
    store = PostgresPortfolioStore(isolated_database)
    store.open()
    upgraded = StoredMarketUniverse("KR", built_at, (member,), "toss")
    try:
        assert store.get_market_universe("KR") == StoredMarketUniverse(
            "KR", built_at, (member,), "yahoo"
        )
        store.upsert_market_universe(upgraded)
    finally:
        store.close()
    assert apply_migrations(isolated_database) == []
    reopened = PostgresPortfolioStore(isolated_database)
    reopened.open()
    try:
        assert reopened.get_market_universe("KR") == upgraded
    finally:
        reopened.close()


def test_cache_invalidation_runs_once_and_preserves_upbit(isolated_database, tmp_path):
    for name in ("001_create_portfolio_state.sql", "002_create_market_candles.sql"):
        (tmp_path / name).write_text((SOURCE / name).read_text())
    apply_migrations(isolated_database, tmp_path)
    with psycopg.connect(isolated_database) as connection:
        for provider in ("yfinance", "upbit"):
            connection.execute(
                "INSERT INTO market_candle_fetches VALUES (%s,'symbol','1d',true,'1M','KRW',now())",
                (provider,),
            )
    apply_migrations(isolated_database)
    with psycopg.connect(isolated_database) as connection:
        assert connection.execute(
            "SELECT provider FROM market_candle_fetches"
        ).fetchall() == [("upbit",)]
        connection.execute(
            "INSERT INTO market_candle_fetches VALUES ('yfinance','symbol','1d',true,'1M','KRW',now())"
        )
    assert apply_migrations(isolated_database) == []
    with psycopg.connect(isolated_database) as connection:
        assert (
            connection.execute("SELECT count(*) FROM market_candle_fetches").fetchone()[
                0
            ]
            == 2
        )


def test_broker_token_is_reused_across_store_reopen(isolated_database):
    from app.store import BrokerToken

    assert "007_create_broker_tokens.sql" in apply_migrations(isolated_database)
    expiry = datetime(2026, 12, 16, 13, tzinfo=UTC)
    token = BrokerToken("test-only-bearer", expiry)
    store = PostgresPortfolioStore(isolated_database)
    store.open()
    try:
        assert store.broker_token("test-credential", lambda existing: token) == token
    finally:
        store.close()

    reopened = PostgresPortfolioStore(isolated_database)
    reopened.open()
    try:

        def verify(cached):
            assert cached == token
            return BrokerToken("new-test-only-bearer", expiry + timedelta(days=1))

        refreshed = reopened.broker_token("test-credential", verify)
        assert (
            reopened.broker_token("test-credential", lambda cached: cached) == refreshed
        )
    finally:
        reopened.close()


def test_market_closes_upgrade_and_reopen_preserve_existing_data(
    isolated_database, tmp_path
):
    migration = "008_create_market_closes.sql"
    for path in SOURCE.glob("*.sql"):
        if path.name < migration:
            (tmp_path / path.name).write_text(path.read_text())
    apply_migrations(isolated_database, tmp_path)
    with psycopg.connect(isolated_database) as connection:
        connection.execute(
            "INSERT INTO portfolio_state VALUES ('primary',7,'{}',now())"
        )
        connection.execute(
            """
            INSERT INTO market_candles
                (provider, provider_symbol, interval, adjusted, time, open, high,
                 low, close, volume, currency)
            VALUES ('yfinance', 'TEST', '1d', true, '2026-07-08T00:00:00Z',
                    50, 51, 49, 50, 100, 'USD')
            """
        )

    assert apply_migrations(isolated_database) == [migration]
    first = date(2026, 7, 8)
    second, third, fourth = (first + timedelta(days=i) for i in (1, 2, 3))
    store = PostgresPortfolioStore(isolated_database)
    store.open()
    try:
        assert store.get_market_closes("TEST", "USD", first, fourth) == []
        store.save_market_closes("TEST", "USD", first, second, {first: 100})
        store.save_market_closes("TEST", "USD", first, third, {first: 50, second: 102})
        with pytest.raises(psycopg.errors.CheckViolation):
            store.save_market_closes("TEST", "USD", third, fourth, {third: -1})
    finally:
        store.close()

    assert apply_migrations(isolated_database) == []
    with psycopg.connect(isolated_database) as connection:
        assert connection.execute(
            "SELECT revision, ledger FROM portfolio_state"
        ).fetchone() == (7, {})
        assert connection.execute("SELECT close FROM market_candles").fetchone() == (
            50,
        )

    reopened = PostgresPortfolioStore(isolated_database)
    reopened.open()
    try:
        assert reopened.market_close_coverage("TEST", "USD") == [(first, third)]
        assert reopened.get_market_closes("TEST", "USD", first, fourth) == [
            (first, 100),
            (second, 102),
        ]
        assert reopened.get_market_closes("TEST", "USD", second, fourth) == [
            (second, 102)
        ]
        assert reopened.get_market_closes("TEST", "KRW", first, fourth) == []
    finally:
        reopened.close()
