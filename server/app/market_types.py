from __future__ import annotations

from collections.abc import Callable, Iterable, Mapping
from dataclasses import dataclass
from datetime import UTC, date, datetime, time, timedelta
from typing import Literal
from zoneinfo import ZoneInfo

HISTORY_RANGE_DAYS = {
    "1M": 31,
    "3M": 93,
    "6M": 186,
    "1Y": 366,
    "3Y": 1096,
    "5Y": 1827,
    "ALL": None,
}

_HISTORY_SESSIONS = {
    "KR": (ZoneInfo("Asia/Seoul"), time(15, 30), time(16, 30)),
    "US": (ZoneInfo("America/New_York"), time(16), time(17, 30)),
    "FX": (ZoneInfo("America/New_York"), time(17), time(17, 30)),
    "CRYPTO": (UTC, time.min, time(0, 30)),
}


def last_history_session(market: str, now: datetime, *, top_up: bool = False) -> date:
    zone, closes, refreshes = _HISTORY_SESSIONS[market]
    local = now.astimezone(zone)
    day = local.date()
    cutoff = refreshes if top_up else closes
    if local.time() < cutoff or market == "CRYPTO":
        day -= timedelta(days=1)
    if market != "CRYPTO":
        while day.weekday() >= 5:
            day -= timedelta(days=1)
    elif top_up and local.time() < cutoff:
        # Before 00:30, the newly completed UTC day is not due for top-up.
        day -= timedelta(days=1)
    return day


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
