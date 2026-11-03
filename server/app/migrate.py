"""Explicit, transactional database upgrades; DATABASE_URL selects the target."""

from __future__ import annotations

import os
from pathlib import Path

import psycopg


def apply_migrations(database_url: str, directory: Path | None = None) -> list[str]:
    if directory is None:
        directory = Path(__file__).parents[1] / "migrations"
        if not directory.is_dir():
            directory = Path(__file__).parent / "sql"
    files = sorted(directory.glob("[0-9]*.sql"))
    if not files:
        raise RuntimeError("No packaged database migrations found.")
    applied: list[str] = []
    # One transaction includes bookkeeping and SQL: any failure rolls back all
    # pending migrations. The lock also serializes concurrent migration commands.
    with psycopg.connect(database_url) as connection:
        connection.execute(
            "SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))",
            ("portfolio-schema-migrations",),
        )
        connection.execute(
            "CREATE TABLE IF NOT EXISTS schema_migrations (name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())"
        )
        for migration in files:
            exists = connection.execute(
                "SELECT 1 FROM schema_migrations WHERE name = %s", (migration.name,)
            ).fetchone()
            if exists:
                continue
            connection.execute(migration.read_text())
            connection.execute(
                "INSERT INTO schema_migrations(name) VALUES (%s)", (migration.name,)
            )
            applied.append(migration.name)
    return applied


def main() -> None:
    database_url = os.environ.get("DATABASE_URL", "").strip()
    if not database_url:
        raise SystemExit("DATABASE_URL is required.")
    applied = apply_migrations(database_url)
    print(
        "Applied: " + ", ".join(applied) if applied else "Database schema is current."
    )


if __name__ == "__main__":
    main()
