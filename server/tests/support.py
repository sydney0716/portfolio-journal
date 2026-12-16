from __future__ import annotations

import threading
from collections.abc import Callable
from dataclasses import replace
from datetime import UTC, date, datetime
from typing import Any

from app.store import (
    HISTORY_ARCHIVE_RANGE,
    BrokerToken,
    HistoryCoverage,
    HistoryStatus,
    HistoryTarget,
    IdempotencyConflict,
    RevisionConflict,
    StoredMarketCandle,
    StoredMarketCandleBatch,
    StoredMarketUniverse,
    StoredPortfolio,
    _current_ledger,
    _request_hash,
)


class InMemoryPortfolioStore:
    def __init__(self) -> None:
        self._items: dict[str, StoredPortfolio] = {}
        self._requests: dict[tuple[str, str], str] = {}
        self._candle_batches: dict[
            tuple[str, str, str, bool, str],
            StoredMarketCandleBatch,
        ] = {}
        self._candles: dict[
            tuple[str, str, str, bool],
            dict[datetime, tuple[StoredMarketCandle, datetime]],
        ] = {}
        self._lock = threading.RLock()
        self._broker_tokens: dict[str, BrokerToken] = {}
        self._universes: dict[str, StoredMarketUniverse] = {}
        self._history_coverage: dict[tuple[str, str, bool], HistoryCoverage] = {}
        self._history_targets: set[tuple[str, str, bool]] = set()
        self._market_closes: dict[tuple[str, str], dict[date, float]] = {}
        self._close_coverage: dict[tuple[str, str], list[tuple[date, date]]] = {}

    def open(self) -> None:
        return None

    def close(self) -> None:
        return None

    def healthcheck(self) -> None:
        return None

    def broker_token(
        self, key: str, refresh: Callable[[BrokerToken | None], BrokerToken]
    ) -> BrokerToken:
        with self._lock:
            token = refresh(self._broker_tokens.get(key))
            self._broker_tokens[key] = token
            return token

    def get(self, owner_id: str) -> StoredPortfolio | None:
        return self._items.get(owner_id)

    def market_close_coverage(
        self, symbol: str, currency: str
    ) -> list[tuple[date, date]]:
        with self._lock:
            return sorted(self._close_coverage.get((symbol, currency), ()))

    def get_market_closes(
        self, symbol: str, currency: str, start: date, end: date
    ) -> list[tuple[date, float]]:
        with self._lock:
            return sorted(
                (day, close)
                for day, close in self._market_closes.get(
                    (symbol, currency), {}
                ).items()
                if start <= day < end
            )

    def save_market_closes(
        self,
        symbol: str,
        currency: str,
        start: date,
        end: date,
        closes: dict[date, float],
    ) -> None:
        with self._lock:
            key = (symbol, currency)
            self._close_coverage.setdefault(key, []).append((start, end))
            prices = self._market_closes.setdefault(key, {})
            for day, close in closes.items():
                prices.setdefault(day, close)

    def get_market_universe(self, market: str) -> StoredMarketUniverse | None:
        with self._lock:
            return self._universes.get(market)

    def upsert_market_universe(self, universe: StoredMarketUniverse) -> None:
        with self._lock:
            self._universes[universe.market] = universe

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
                ledger=_current_ledger(ledger),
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
        range_name: str | None,
        start_time: datetime,
        min_fetched_at: datetime | None = None,
    ) -> StoredMarketCandleBatch | None:
        with self._lock:
            for provider_symbol in provider_symbols:
                series_key = (provider, provider_symbol, interval, adjusted)
                if range_name is None:
                    batch = min(
                        (
                            item
                            for key, item in self._candle_batches.items()
                            if key[:4] == series_key
                        ),
                        key=lambda item: (
                            -item.fetched_at.timestamp(),
                            item.range_name,
                        ),
                        default=None,
                    )
                else:
                    batch = self._candle_batches.get((*series_key, range_name))
                if batch is None:
                    continue
                records = self._candles.get(
                    (provider, provider_symbol, interval, adjusted), {}
                )
                candles = sorted(
                    (
                        c
                        for c, fetched_at in records.values()
                        if c.time >= start_time
                        and (min_fetched_at is None or fetched_at >= min_fetched_at)
                    ),
                    key=lambda c: c.time,
                )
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
        batch = StoredMarketCandleBatch(
            provider=provider,
            provider_symbol=provider_symbol,
            interval=interval,
            adjusted=adjusted,
            range_name=range_name,
            currency=currency,
            fetched_at=fetched_at,
            candles=candles,
        )
        with self._lock:
            rows = self._candles.setdefault(key[:4], {})
            for candle in candles:
                previous = rows.get(candle.time)
                if previous is None or previous[1] <= fetched_at:
                    rows[candle.time] = (candle, fetched_at)
            previous_batch = self._candle_batches.get(key)
            if previous_batch is None or previous_batch.fetched_at <= fetched_at:
                self._candle_batches[key] = batch
        return batch

    def set_history_targets(
        self, targets: list[HistoryTarget], *, complete: bool
    ) -> None:
        with self._lock:
            if complete:
                self._history_targets.clear()
            for target in targets:
                key = (target.provider, target.symbol, target.adjusted)
                coverage = self._history_coverage.get(key)
                self._history_coverage[key] = (
                    replace(coverage, target=target)
                    if coverage
                    else HistoryCoverage(target)
                )
                self._history_targets.add(key)

    def history_targets(self) -> list[HistoryCoverage]:
        with self._lock:
            return [
                self._history_coverage[key] for key in sorted(self._history_targets)
            ]

    def history_coverage(
        self, provider: str, symbol: str, adjusted: bool
    ) -> HistoryCoverage | None:
        with self._lock:
            return self._history_coverage.get((provider, symbol, adjusted))

    def save_history_coverage(
        self,
        coverage: HistoryCoverage,
        *,
        candles: list[StoredMarketCandle],
        fetched_at: datetime,
    ) -> None:
        target = coverage.target
        with self._lock:
            key = (target.provider, target.symbol, target.adjusted)
            if key not in self._history_coverage:
                raise RuntimeError("History coverage target is missing.")
            if candles:
                self.upsert_market_candles(
                    provider=target.provider,
                    provider_symbol=target.symbol,
                    interval="1d",
                    adjusted=target.adjusted,
                    range_name=HISTORY_ARCHIVE_RANGE,
                    currency=target.currency,
                    candles=candles,
                    fetched_at=fetched_at,
                )
            self._history_coverage[key] = coverage

    def history_status(self) -> HistoryStatus:
        with self._lock:
            targets = self.history_targets()
            dates = [
                time.date() for series in self._candles.values() for time in series
            ]
            return HistoryStatus(
                targets=len(targets),
                covered=sum(c.last_full_at is not None for c in targets),
                pending=sum(
                    c.last_full_at is None and c.last_error is None for c in targets
                ),
                failed=sum(c.last_error is not None for c in targets),
                candle_rows=len(dates),
                oldest=min(dates, default=None),
                newest=max(dates, default=None),
            )
