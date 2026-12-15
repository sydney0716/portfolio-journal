from __future__ import annotations

import os
from pathlib import Path
from uuid import uuid4

import psycopg
import pytest
from psycopg.conninfo import make_conninfo

from app.migrate import apply_migrations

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
