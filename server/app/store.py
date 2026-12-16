from __future__ import annotations

import hashlib
import json
from collections.abc import Callable
from dataclasses import asdict, dataclass, field
from datetime import date, datetime
from typing import Any, Literal, Protocol

from psycopg import Connection
from psycopg.types.json import Jsonb
from psycopg.types.range import DateRange
from psycopg_pool import ConnectionPool

from .market_types import ProviderCandle as StoredMarketCandle


@dataclass(frozen=True)
class StoredPortfolio:
    revision: int
    ledger: dict[str, Any]
    updated_at: datetime


@dataclass(frozen=True)
class BrokerToken:
    value: str = field(repr=False)
    expires_at: datetime


class BrokerTokenStore(Protocol):
    def broker_token(
        self, key: str, refresh: Callable[[BrokerToken | None], BrokerToken]
    ) -> BrokerToken: ...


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


@dataclass(frozen=True)
class HistoryTarget:
    provider: str
    symbol: str
    adjusted: bool
    market: str
    currency: str


@dataclass(frozen=True)
class HistoryCoverage:
    target: HistoryTarget
    first_date: date | None = None
    last_date: date | None = None
    last_full_at: datetime | None = None
    last_error: str | None = None
    retry_at: datetime | None = None
    last_top_up: date | None = None
    last_rolling: date | None = None


@dataclass(frozen=True)
class HistoryStatus:
    targets: int
    covered: int
    pending: int
    failed: int
    candle_rows: int
    oldest: date | None
    newest: date | None


HISTORY_ARCHIVE_RANGE = "archive"


@dataclass(frozen=True)
class MarketUniverseMember:
    ticker: str
    name: str
    sector: str
    market_cap: float


@dataclass(frozen=True)
class StoredMarketUniverse:
    market: str
    built_at: datetime
    members: tuple[MarketUniverseMember, ...]
    source: Literal["toss", "yahoo"] = "yahoo"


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
        range_name: str | None,
        start_time: datetime,
        min_fetched_at: datetime | None = None,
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


class HistoryArchiveStore(MarketCandleStore, Protocol):
    def set_history_targets(
        self, targets: list[HistoryTarget], *, complete: bool
    ) -> None: ...

    def history_targets(self) -> list[HistoryCoverage]: ...

    def history_coverage(
        self, provider: str, symbol: str, adjusted: bool
    ) -> HistoryCoverage | None: ...

    def save_history_coverage(
        self,
        coverage: HistoryCoverage,
        *,
        candles: list[StoredMarketCandle],
        fetched_at: datetime,
    ) -> None: ...

    def history_status(self) -> HistoryStatus: ...


class MarketUniverseStore(Protocol):
    def get_market_universe(self, market: str) -> StoredMarketUniverse | None: ...

    def upsert_market_universe(self, universe: StoredMarketUniverse) -> None: ...


class MarketCloseStore(Protocol):
    def market_close_coverage(
        self, symbol: str, currency: str
    ) -> list[tuple[date, date]]: ...

    def get_market_closes(
        self, symbol: str, currency: str, start: date, end: date
    ) -> list[tuple[date, float]]: ...

    def save_market_closes(
        self,
        symbol: str,
        currency: str,
        start: date,
        end: date,
        closes: dict[date, float],
    ) -> None: ...


class ApplicationStore(
    PortfolioStore,
    HistoryArchiveStore,
    MarketUniverseStore,
    BrokerTokenStore,
    MarketCloseStore,
    Protocol,
):
    """Storage required by the application composition."""


def _stored_portfolio_from_row(
    row: tuple[int, dict[str, Any], datetime],
) -> StoredPortfolio:
    revision, ledger, updated_at = row
    return StoredPortfolio(revision=revision, ledger=ledger, updated_at=updated_at)


def _request_hash(expected_revision: int, ledger: dict[str, Any]) -> str:
    canonical = json.dumps(
        {"expectedRevision": expected_revision, "ledger": ledger},
        sort_keys=True,
        separators=(",", ":"),
        ensure_ascii=False,
    )
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


def _current_ledger(ledger: dict[str, Any]) -> dict[str, Any]:
    if ledger.get("ledgerSchemaVersion") not in (1, 2):
        return ledger
    return {
        **ledger,
        "ledgerSchemaVersion": 3,
        "assetProfiles": ledger.get("assetProfiles", []),
        "notes": [],
    }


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
                    to_regclass('public.market_candle_fetches'),
                    to_regclass('public.market_history_coverage'),
                    to_regclass('public.market_universe'),
                    to_regclass('public.broker_tokens'),
                    to_regclass('public.market_closes'),
                    to_regclass('public.market_close_coverage'),
                    (SELECT attname FROM pg_attribute
                     WHERE attrelid = to_regclass('public.market_universe')
                       AND attname = 'source' AND NOT attisdropped)
                """
            ).fetchone()
        if relations is None or any(item is None for item in relations):
            raise RuntimeError("Portfolio database migrations are missing.")

    def market_close_coverage(
        self, symbol: str, currency: str
    ) -> list[tuple[date, date]]:
        with self._pool.connection() as connection:
            return connection.execute(
                """
                SELECT lower(span), upper(span)
                FROM market_close_coverage, unnest(covered) AS span
                WHERE provider_symbol = %s AND currency = %s
                ORDER BY lower(span)
                """,
                (symbol, currency),
            ).fetchall()

    def get_market_closes(
        self, symbol: str, currency: str, start: date, end: date
    ) -> list[tuple[date, float]]:
        with self._pool.connection() as connection:
            return connection.execute(
                """
                SELECT session_date, close FROM market_closes
                WHERE provider_symbol = %s AND currency = %s
                  AND session_date >= %s AND session_date < %s
                ORDER BY session_date
                """,
                (symbol, currency, start, end),
            ).fetchall()

    def save_market_closes(
        self,
        symbol: str,
        currency: str,
        start: date,
        end: date,
        closes: dict[date, float],
    ) -> None:
        with self._pool.connection() as connection, connection.transaction():
            connection.execute(
                """
                INSERT INTO market_close_coverage (provider_symbol, currency, covered)
                VALUES (%s, %s, datemultirange(%s))
                ON CONFLICT (provider_symbol, currency) DO UPDATE
                SET covered = market_close_coverage.covered + EXCLUDED.covered
                """,
                (symbol, currency, DateRange(start, end)),
            )
            with connection.cursor() as cursor:
                cursor.executemany(
                    """
                    INSERT INTO market_closes (provider_symbol, currency, session_date, close)
                    VALUES (%s, %s, %s, %s)
                    ON CONFLICT (provider_symbol, currency, session_date) DO NOTHING
                    """,
                    [(symbol, currency, day, price) for day, price in closes.items()],
                )

    def broker_token(
        self, key: str, refresh: Callable[[BrokerToken | None], BrokerToken]
    ) -> BrokerToken:
        with self._pool.connection() as connection, connection.transaction():
            # Serialize issuance for this credential across API processes.
            connection.execute(
                "SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))", (key,)
            )
            row = connection.execute(
                "SELECT token, expires_at FROM broker_tokens WHERE credential_key = %s",
                (key,),
            ).fetchone()
            cached = BrokerToken(*row) if row else None
            token = refresh(cached)
            if token != cached:
                connection.execute(
                    """
                    INSERT INTO broker_tokens (credential_key, token, expires_at)
                    VALUES (%s, %s, %s)
                    ON CONFLICT (credential_key) DO UPDATE
                    SET token = EXCLUDED.token, expires_at = EXCLUDED.expires_at
                    """,
                    (key, token.value, token.expires_at),
                )
            return token

    def get_market_universe(self, market: str) -> StoredMarketUniverse | None:
        with self._pool.connection() as connection:
            row = connection.execute(
                "SELECT built_at, members, source FROM market_universe WHERE market = %s",
                (market,),
            ).fetchone()
        if row is None:
            return None
        built_at, members, source = row
        return StoredMarketUniverse(
            market,
            built_at,
            tuple(MarketUniverseMember(**member) for member in members),
            source,
        )

    def upsert_market_universe(self, universe: StoredMarketUniverse) -> None:
        with self._pool.connection() as connection:
            connection.execute(
                """
                INSERT INTO market_universe (market, built_at, members, source)
                VALUES (%s, %s, %s, %s)
                ON CONFLICT (market) DO UPDATE
                SET built_at = EXCLUDED.built_at, members = EXCLUDED.members,
                    source = EXCLUDED.source
                """,
                (
                    universe.market,
                    universe.built_at,
                    Jsonb([asdict(member) for member in universe.members]),
                    universe.source,
                ),
            )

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
        return _stored_portfolio_from_row(row)

    def replace(
        self,
        *,
        owner_id: str,
        expected_revision: int,
        ledger: dict[str, Any],
        idempotency_key: str,
    ) -> StoredPortfolio:
        # Hash the submitted schema so retries of older writes still match.
        request_hash = _request_hash(expected_revision, ledger)
        ledger = _current_ledger(ledger)
        with self._pool.connection() as connection, connection.transaction():
            connection.execute(
                """
                    SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))
                    """,
                (owner_id,),
            )
            previous = connection.execute(
                """
                    SELECT request_hash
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
                return _stored_portfolio_from_row(current)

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
            stored = _stored_portfolio_from_row(row)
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
        range_name: str | None,
        start_time: datetime,
        min_fetched_at: datetime | None = None,
    ) -> StoredMarketCandleBatch | None:
        with self._pool.connection() as connection:
            for provider_symbol in provider_symbols:
                status = connection.execute(
                    """
                    SELECT range_name, currency, fetched_at
                    FROM market_candle_fetches
                    WHERE provider = %s
                      AND provider_symbol = %s
                      AND interval = %s
                      AND adjusted = %s
                      AND (%s::text IS NULL OR range_name = %s)
                    ORDER BY fetched_at DESC, range_name
                    LIMIT 1
                    """,
                    (
                        provider,
                        provider_symbol,
                        interval,
                        adjusted,
                        range_name,
                        range_name,
                    ),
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
                      AND (%s::timestamptz IS NULL OR fetched_at >= %s)
                    ORDER BY time
                    """,
                    (
                        provider,
                        provider_symbol,
                        interval,
                        adjusted,
                        start_time,
                        min_fetched_at,
                        min_fetched_at,
                    ),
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
                        range_name=status[0],
                        currency=status[1],
                        fetched_at=status[2],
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
            _write_candle_batch(
                connection,
                provider=provider,
                provider_symbol=provider_symbol,
                interval=interval,
                adjusted=adjusted,
                range_name=range_name,
                currency=currency,
                candles=candles,
                fetched_at=fetched_at,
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

    def set_history_targets(
        self, targets: list[HistoryTarget], *, complete: bool
    ) -> None:
        with self._pool.connection() as connection, connection.transaction():
            if complete:
                connection.execute(
                    "UPDATE market_history_coverage SET active = false WHERE active"
                )
            with connection.cursor() as cursor:
                cursor.executemany(
                    """
                    INSERT INTO market_history_coverage (provider, provider_symbol, adjusted, market, currency)
                    VALUES (%s, %s, %s, %s, %s)
                    ON CONFLICT (provider, provider_symbol, adjusted) DO UPDATE
                    SET market = EXCLUDED.market, currency = EXCLUDED.currency, active = true
                    """,
                    [
                        (t.provider, t.symbol, t.adjusted, t.market, t.currency)
                        for t in targets
                    ],
                )

    def history_targets(self) -> list[HistoryCoverage]:
        with self._pool.connection() as connection:
            rows = connection.execute(
                _HISTORY_COVERAGE_SELECT
                + " WHERE active ORDER BY provider, provider_symbol, adjusted"
            ).fetchall()
        return [_history_coverage_from_row(row) for row in rows]

    def history_coverage(
        self, provider: str, symbol: str, adjusted: bool
    ) -> HistoryCoverage | None:
        with self._pool.connection() as connection:
            row = connection.execute(
                _HISTORY_COVERAGE_SELECT
                + " WHERE provider = %s AND provider_symbol = %s AND adjusted = %s",
                (provider, symbol, adjusted),
            ).fetchone()
        return _history_coverage_from_row(row) if row is not None else None

    def save_history_coverage(
        self,
        coverage: HistoryCoverage,
        *,
        candles: list[StoredMarketCandle],
        fetched_at: datetime,
    ) -> None:
        target = coverage.target
        with self._pool.connection() as connection, connection.transaction():
            updated = connection.execute(
                """
                UPDATE market_history_coverage
                SET first_date = %s, last_date = %s, last_full_at = %s, last_error = %s,
                    retry_at = %s, last_top_up = %s, last_rolling = %s
                WHERE provider = %s AND provider_symbol = %s AND adjusted = %s
                """,
                (
                    coverage.first_date,
                    coverage.last_date,
                    coverage.last_full_at,
                    coverage.last_error,
                    coverage.retry_at,
                    coverage.last_top_up,
                    coverage.last_rolling,
                    target.provider,
                    target.symbol,
                    target.adjusted,
                ),
            )
            if updated.rowcount != 1:
                raise RuntimeError("History coverage target is missing.")
            if candles:
                _write_candle_batch(
                    connection,
                    provider=target.provider,
                    provider_symbol=target.symbol,
                    interval="1d",
                    adjusted=target.adjusted,
                    range_name=HISTORY_ARCHIVE_RANGE,
                    currency=target.currency,
                    candles=candles,
                    fetched_at=fetched_at,
                )

    def history_status(self) -> HistoryStatus:
        with self._pool.connection() as connection:
            row = connection.execute(
                """
                SELECT (SELECT count(*) FROM market_history_coverage WHERE active),
                       (SELECT count(*) FROM market_history_coverage
                        WHERE active AND last_full_at IS NOT NULL),
                       (SELECT count(*) FROM market_history_coverage
                        WHERE active AND last_full_at IS NULL AND last_error IS NULL),
                       (SELECT count(*) FROM market_history_coverage
                        WHERE active AND last_error IS NOT NULL),
                       count(*),
                       (min(time) AT TIME ZONE 'UTC')::date,
                       (max(time) AT TIME ZONE 'UTC')::date
                FROM market_candles
                """
            ).fetchone()
        assert row is not None
        return HistoryStatus(*row)


_HISTORY_COVERAGE_SELECT = """
    SELECT provider, provider_symbol, adjusted, market, currency,
           first_date, last_date, last_full_at, last_error, retry_at,
           last_top_up, last_rolling
    FROM market_history_coverage
"""


def _history_coverage_from_row(row: tuple[Any, ...]) -> HistoryCoverage:
    return HistoryCoverage(HistoryTarget(*row[:5]), *row[5:])


def _write_candle_batch(
    connection: Connection,
    *,
    provider: str,
    provider_symbol: str,
    interval: str,
    adjusted: bool,
    range_name: str,
    currency: str,
    candles: list[StoredMarketCandle],
    fetched_at: datetime,
) -> None:
    with connection.cursor() as cursor:
        cursor.executemany(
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
            WHERE EXCLUDED.fetched_at >= market_candles.fetched_at
            """,
            (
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
                )
                for candle in candles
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
        WHERE EXCLUDED.fetched_at >= market_candle_fetches.fetched_at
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
