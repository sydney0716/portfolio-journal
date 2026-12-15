"""Print aggregate daily history archive status without provider requests."""

import os

import psycopg

from .store import HistoryStatus, PostgresPortfolioStore


def print_status(status: HistoryStatus) -> None:
    print(f"Target symbols: {status.targets}")
    print(f"Covered: {status.covered}")
    print(f"Pending: {status.pending}")
    print(f"Failed: {status.failed}")
    print(f"Total candle rows: {status.candle_rows}")
    print(f"Oldest date: {status.oldest or '-'}")
    print(f"Newest date: {status.newest or '-'}")


def main() -> None:
    database_url = os.environ.get("DATABASE_URL", "").strip()
    if not database_url:
        raise SystemExit("DATABASE_URL is required.")
    store = None
    try:
        store = PostgresPortfolioStore(database_url)
        store.open()
        status = store.history_status()
    except (psycopg.Error, OSError, RuntimeError, ValueError):
        raise SystemExit("History status is unavailable.") from None
    finally:
        if store is not None:
            store.close()
    print_status(status)


if __name__ == "__main__":
    main()
