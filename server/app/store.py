from __future__ import annotations

import hashlib
import json
import threading
from dataclasses import dataclass
from datetime import UTC, datetime
from typing import Any, Protocol

from psycopg.types.json import Jsonb
from psycopg_pool import ConnectionPool


@dataclass(frozen=True)
class StoredPortfolio:
    revision: int
    ledger: dict[str, Any]
    updated_at: datetime


@dataclass(frozen=True)
class StoredMarketCandle:
    time: datetime
    open: float
    high: float
    low: float
    close: float
    volume: float


@dataclass(frozen=True)
class StoredMarketCandleBatch:
    provider: str
    provider_symbol: str
    interval: str
    adjusted: bool
    range_name: str
    currency: str
    fetched_at: datetime
    candles: list[StoredMarketCandle]


class RevisionConflict(Exception):
    def __init__(self, current_revision: int) -> None:
        super().__init__("Portfolio revision conflict.")
        self.current_revision = current_revision


class IdempotencyConflict(Exception):
    pass


class PortfolioStore(Protocol):
    def open(self) -> None: ...

    def close(self) -> None: ...

    def healthcheck(self) -> None: ...

    def get(self, owner_id: str) -> StoredPortfolio | None: ...

    def replace(
        self,
        *,
        owner_id: str,
        expected_revision: int,
        ledger: dict[str, Any],
        idempotency_key: str,
    ) -> StoredPortfolio: ...


class MarketCandleStore(Protocol):
    def get_market_candles(
        self,
        *,
        provider: str,
        provider_symbols: tuple[str, ...],
        interval: str,
        adjusted: bool,
        range_name: str,
        start_time: datetime,
    ) -> StoredMarketCandleBatch | None: ...

    def upsert_market_candles(
        self,
        *,
        provider: str,
        provider_symbol: str,
        interval: str,
        adjusted: bool,
        range_name: str,
        currency: str,
        candles: list[StoredMarketCandle],
        fetched_at: datetime,
    ) -> StoredMarketCandleBatch: ...


def _request_hash(expected_revision: int, ledger: dict[str, Any]) -> str:
    canonical = json.dumps(
        {"expectedRevision": expected_revision, "ledger": ledger},
        sort_keys=True,
        separators=(",", ":"),
        ensure_ascii=False,
    )
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


class PostgresPortfolioStore:
    def __init__(self, database_url: str) -> None:
        self._pool = ConnectionPool(
            conninfo=database_url,
            min_size=1,
            max_size=10,
            open=False,
            kwargs={"autocommit": True},
        )

    def open(self) -> None:
        self._pool.open(wait=True)

    def close(self) -> None:
        self._pool.close()

    def healthcheck(self) -> None:
        with self._pool.connection() as connection:
            relations = connection.execute(
                """
                SELECT
                    to_regclass('public.portfolio_state'),
                    to_regclass('public.portfolio_requests'),
                    to_regclass('public.market_candles'),
                    to_regclass('public.market_candle_fetches')
                """
            ).fetchone()
        if relations is None or any(item is None for item in relations):
            raise RuntimeError("Portfolio database migrations are missing.")

    def get(self, owner_id: str) -> StoredPortfolio | None:
        with self._pool.connection() as connection:
            row = connection.execute(
                """
                SELECT revision, ledger, updated_at
                FROM portfolio_state
                WHERE owner_id = %s
                """,
                (owner_id,),
            ).fetchone()
        if row is None:
            return None
        return StoredPortfolio(
            revision=row[0],
            ledger=row[1],
            updated_at=row[2],
        )

    def replace(
        self,
        *,
        owner_id: str,
        expected_revision: int,
        ledger: dict[str, Any],
        idempotency_key: str,
    ) -> StoredPortfolio:
        request_hash = _request_hash(expected_revision, ledger)
        with self._pool.connection() as connection, connection.transaction():
            connection.execute(
                """
                    SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))
                    """,
                (owner_id,),
            )
            previous = connection.execute(
                """
                    SELECT request_hash, response_revision
                    FROM portfolio_requests
                    WHERE owner_id = %s AND idempotency_key = %s
                    """,
                (owner_id, idempotency_key),
            ).fetchone()
            if previous is not None:
                if previous[0] != request_hash:
                    raise IdempotencyConflict
                current = connection.execute(
                    """
                        SELECT revision, ledger, updated_at
                        FROM portfolio_state
                        WHERE owner_id = %s
                        """,
                    (owner_id,),
                ).fetchone()
                assert current is not None
                return StoredPortfolio(
                    revision=current[0],
                    ledger=current[1],
                    updated_at=current[2],
                )

            current = connection.execute(
                """
                    SELECT revision
                    FROM portfolio_state
                    WHERE owner_id = %s
                    FOR UPDATE
                    """,
                (owner_id,),
            ).fetchone()
            current_revision = 0 if current is None else current[0]
            if current_revision != expected_revision:
                raise RevisionConflict(current_revision)

            if current is None:
                row = connection.execute(
                    """
                        INSERT INTO portfolio_state (
                            owner_id, revision, ledger, updated_at
                        )
                        VALUES (%s, 1, %s, now())
                        RETURNING revision, ledger, updated_at
                        """,
                    (owner_id, Jsonb(ledger)),
                ).fetchone()
            else:
                row = connection.execute(
                    """
                        UPDATE portfolio_state
                        SET revision = revision + 1,
                            ledger = %s,
                            updated_at = now()
                        WHERE owner_id = %s
                        RETURNING revision, ledger, updated_at
                        """,
                    (Jsonb(ledger), owner_id),
                ).fetchone()
            assert row is not None
            stored = StoredPortfolio(
                revision=row[0],
                ledger=row[1],
                updated_at=row[2],
            )
            connection.execute(
                """
                    INSERT INTO portfolio_requests (
                        owner_id,
                        idempotency_key,
                        request_hash,
                        response_revision
                    )
                    VALUES (%s, %s, %s, %s)
                    """,
                (
                    owner_id,
                    idempotency_key,
                    request_hash,
                    stored.revision,
                ),
            )
            connection.execute(
                """
                    DELETE FROM portfolio_requests
                    WHERE owner_id = %s
                      AND created_at < now() - interval '30 days'
                    """,
                (owner_id,),
            )
            return stored

    def get_market_candles(
        self,
        *,
        provider: str,
        provider_symbols: tuple[str, ...],
        interval: str,
        adjusted: bool,
        range_name: str,
        start_time: datetime,
    ) -> StoredMarketCandleBatch | None:
        with self._pool.connection() as connection:
            for provider_symbol in provider_symbols:
                status = connection.execute(
                    """
                    SELECT currency, fetched_at
                    FROM market_candle_fetches
                    WHERE provider = %s
                      AND provider_symbol = %s
                      AND interval = %s
                      AND adjusted = %s
                      AND range_name = %s
                    """,
                    (provider, provider_symbol, interval, adjusted, range_name),
                ).fetchone()
                if status is None:
                    continue
                rows = connection.execute(
                    """
                    SELECT time, open, high, low, close, volume
                    FROM market_candles
                    WHERE provider = %s
                      AND provider_symbol = %s
                      AND interval = %s
                      AND adjusted = %s
                      AND time >= %s
                    ORDER BY time
                    """,
                    (provider, provider_symbol, interval, adjusted, start_time),
                ).fetchall()
                candles = [
                    StoredMarketCandle(
                        time=row[0],
                        open=float(row[1]),
                        high=float(row[2]),
                        low=float(row[3]),
                        close=float(row[4]),
                        volume=float(row[5]),
                    )
                    for row in rows
                ]
                if candles:
                    return StoredMarketCandleBatch(
                        provider=provider,
                        provider_symbol=provider_symbol,
                        interval=interval,
                        adjusted=adjusted,
                        range_name=range_name,
                        currency=status[0],
                        fetched_at=status[1],
                        candles=candles,
                    )
        return None

    def upsert_market_candles(
        self,
        *,
        provider: str,
        provider_symbol: str,
        interval: str,
        adjusted: bool,
        range_name: str,
        currency: str,
        candles: list[StoredMarketCandle],
        fetched_at: datetime,
    ) -> StoredMarketCandleBatch:
        with self._pool.connection() as connection, connection.transaction():
            for candle in candles:
                connection.execute(
                    """
                    INSERT INTO market_candles (
                        provider,
                        provider_symbol,
                        interval,
                        adjusted,
                        time,
                        open,
                        high,
                        low,
                        close,
                        volume,
                        currency,
                        fetched_at
                    )
                    VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
                    ON CONFLICT (
                        provider,
                        provider_symbol,
                        interval,
                        adjusted,
                        time
                    )
                    DO UPDATE SET
                        open = EXCLUDED.open,
                        high = EXCLUDED.high,
                        low = EXCLUDED.low,
                        close = EXCLUDED.close,
                        volume = EXCLUDED.volume,
                        currency = EXCLUDED.currency,
                        fetched_at = EXCLUDED.fetched_at
                    """,
                    (
                        provider,
                        provider_symbol,
                        interval,
                        adjusted,
                        candle.time,
                        candle.open,
                        candle.high,
                        candle.low,
                        candle.close,
                        candle.volume,
                        currency,
                        fetched_at,
                    ),
                )
            connection.execute(
                """
                INSERT INTO market_candle_fetches (
                    provider,
                    provider_symbol,
                    interval,
                    adjusted,
                    range_name,
                    currency,
                    fetched_at
                )
                VALUES (%s, %s, %s, %s, %s, %s, %s)
                ON CONFLICT (
                    provider,
                    provider_symbol,
                    interval,
                    adjusted,
                    range_name
                )
                DO UPDATE SET
                    currency = EXCLUDED.currency,
                    fetched_at = EXCLUDED.fetched_at
                """,
                (
                    provider,
                    provider_symbol,
                    interval,
                    adjusted,
                    range_name,
                    currency,
                    fetched_at,
                ),
            )
        return StoredMarketCandleBatch(
            provider=provider,
            provider_symbol=provider_symbol,
            interval=interval,
            adjusted=adjusted,
            range_name=range_name,
            currency=currency,
            fetched_at=fetched_at,
            candles=candles,
        )


class InMemoryPortfolioStore:
    def __init__(self) -> None:
        self._items: dict[str, StoredPortfolio] = {}
        self._requests: dict[tuple[str, str], str] = {}
        self._candle_batches: dict[
            tuple[str, str, str, bool, str],
            StoredMarketCandleBatch,
        ] = {}
        self._lock = threading.Lock()

    def open(self) -> None:
        return None

    def close(self) -> None:
        return None

    def healthcheck(self) -> None:
        return None

    def get(self, owner_id: str) -> StoredPortfolio | None:
        return self._items.get(owner_id)

    def replace(
        self,
        *,
        owner_id: str,
        expected_revision: int,
        ledger: dict[str, Any],
        idempotency_key: str,
    ) -> StoredPortfolio:
        request_hash = _request_hash(expected_revision, ledger)
        request_key = (owner_id, idempotency_key)
        with self._lock:
            previous = self._requests.get(request_key)
            if previous is not None:
                if previous != request_hash:
                    raise IdempotencyConflict
                return self._items[owner_id]
            current = self._items.get(owner_id)
            current_revision = 0 if current is None else current.revision
            if current_revision != expected_revision:
                raise RevisionConflict(current_revision)
            stored = StoredPortfolio(
                revision=current_revision + 1,
                ledger=ledger,
                updated_at=datetime.now(UTC),
            )
            self._items[owner_id] = stored
            self._requests[request_key] = request_hash
            return stored

    def get_market_candles(
        self,
        *,
        provider: str,
        provider_symbols: tuple[str, ...],
        interval: str,
        adjusted: bool,
        range_name: str,
        start_time: datetime,
    ) -> StoredMarketCandleBatch | None:
        with self._lock:
            for provider_symbol in provider_symbols:
                batch = self._candle_batches.get(
                    (provider, provider_symbol, interval, adjusted, range_name)
                )
                if batch is None:
                    continue
                candles = [
                    candle for candle in batch.candles if candle.time >= start_time
                ]
                if candles:
                    return StoredMarketCandleBatch(
                        provider=batch.provider,
                        provider_symbol=batch.provider_symbol,
                        interval=batch.interval,
                        adjusted=batch.adjusted,
                        range_name=batch.range_name,
                        currency=batch.currency,
                        fetched_at=batch.fetched_at,
                        candles=candles,
                    )
        return None

    def upsert_market_candles(
        self,
        *,
        provider: str,
        provider_symbol: str,
        interval: str,
        adjusted: bool,
        range_name: str,
        currency: str,
        candles: list[StoredMarketCandle],
        fetched_at: datetime,
    ) -> StoredMarketCandleBatch:
        key = (provider, provider_symbol, interval, adjusted, range_name)
        with self._lock:
            previous = self._candle_batches.get(key)
            merged = {
                candle.time: candle for candle in (previous.candles if previous else [])
            }
            merged.update({candle.time: candle for candle in candles})
            batch = StoredMarketCandleBatch(
                provider=provider,
                provider_symbol=provider_symbol,
                interval=interval,
                adjusted=adjusted,
                range_name=range_name,
                currency=currency,
                fetched_at=fetched_at,
                candles=sorted(merged.values(), key=lambda candle: candle.time),
            )
            self._candle_batches[key] = batch
            return batch
