from __future__ import annotations

from collections.abc import Callable, Iterable, Mapping
from dataclasses import dataclass
from datetime import UTC, date, datetime
from typing import Literal

HISTORY_RANGE_DAYS = {"1M": 31, "3M": 93, "6M": 186, "1Y": 366}


def _ensure_utc(value: datetime) -> datetime:
    if value.utcoffset() is None:
        return value.replace(tzinfo=UTC)
    return value.astimezone(UTC)


@dataclass(frozen=True)
class ProviderQuote:
    price: float
    previous_close: float | None
    currency: str
    market_time: datetime | None
    fetched_at: datetime | None = None
    source: Literal["toss", "yfinance", "upbit"] = "yfinance"


@dataclass(frozen=True)
class ProviderCandle:
    time: datetime
    open: float
    high: float
    low: float
    close: float
    volume: float


@dataclass(frozen=True)
class PreviousCloseQuery:
    symbol: str
    currency: str
    adjusted: bool
    session_date: date


PreviousCloseLoader = Callable[
    [Iterable[PreviousCloseQuery]], Mapping[PreviousCloseQuery, float]
]


@dataclass(frozen=True)
class ProviderHistoryQuery:
    provider: str
    candidate_symbols: tuple[str, ...]
    interval: str
    range_name: str
    currency: str
    adjusted: bool


@dataclass(frozen=True)
class ProviderHistoryResult:
    provider: str
    provider_symbol: str
    interval: str
    range_name: str
    currency: str
    adjusted: bool
    candles: list[ProviderCandle]
