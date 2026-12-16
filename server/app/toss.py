from __future__ import annotations

import math
import re
import time
from collections.abc import Iterable, Iterator
from dataclasses import dataclass, field
from datetime import datetime
from email.utils import parsedate_to_datetime
from threading import Lock, local
from typing import Any, NamedTuple

import requests

from .broker_http import private_broker_request

_BASE_URL = "https://openapi.tossinvest.com"
_LIMITS = {
    "MARKET_DATA": 15,
    "MARKET_DATA_CHART": 20,
    "STOCK": 5,
    "SECTOR": 5,
    "MARKET_INDICATOR_PRICE": 10,
    "MARKET_INDICATOR_CHART": 5,
    "MARKET_INFO": 3,
    "ACCOUNT": 1,
    "ASSET": 5,
    "TRANSACTION": 5,
    "ORDER_HISTORY": 5,
}
_BATCH_SIZE = 200
_REFRESH_MARGIN = 300
_sector_id_pattern = re.compile(r"[A-Za-z0-9_-]{1,40}")
_bearer_pattern = re.compile(r"[A-Za-z0-9._~+/-]+=*")


class TossUnavailable(RuntimeError):
    @property
    def category(self) -> str:
        return str(self)


class TossPrice(NamedTuple):
    last_price: float
    currency: str
    timestamp: datetime | None


class TossIndicatorPrice(NamedTuple):
    last_price: float
    timestamp: datetime | None


@dataclass(frozen=True)
class TossCandle:
    timestamp: datetime
    open_price: float
    high_price: float
    low_price: float
    close_price: float
    volume: float
    currency: str


@dataclass(frozen=True)
class TossSector:
    sector_id: str
    name: str
    depth: int
    parent_sector_id: str | None


@dataclass(frozen=True)
class TossSectorStock:
    symbol: str
    name: str
    market_capitalization: float
    currency: str


@dataclass(frozen=True)
class _Token:
    value: str = field(repr=False)
    refresh_at: float


class _Pacer:
    def __init__(self, limit: int) -> None:
        self._interval = 1 / (limit * 0.8)
        self._next_at = 0.0
        self._lock = Lock()

    def wait(self) -> None:
        with self._lock:
            delay = self._next_at - time.monotonic()
            if delay > 0:
                time.sleep(delay)
            self._next_at = time.monotonic() + self._interval


class _ClientState:
    def __init__(self) -> None:
        self.token: _Token | None = None
        self.token_lock = Lock()
        self.pacers = {group: _Pacer(limit) for group, limit in _LIMITS.items()}


_states: dict[str, _ClientState] = {}
_states_lock = Lock()


class TossClient:
    def __init__(
        self,
        client_id: str,
        client_secret: str,
        *,
        session: requests.Session | None = None,
    ) -> None:
        if not (client_id and client_secret):
            raise TossUnavailable("not-configured")
        self._client_id = client_id
        self._client_secret = client_secret
        self._session_override = session
        self._sessions = local()
        # Toss permits a single active token per client ID.
        with _states_lock:
            if client_id not in _states:
                _states[client_id] = _ClientState()
            self._state = _states[client_id]

    def authenticate(self) -> None:
        self._token()

    def prices(self, symbols: Iterable[str]) -> dict[str, TossPrice]:
        prices = {}
        for row in self._price_rows("/api/v1/prices", "MARKET_DATA", symbols):
            symbol = _text(row.get("symbol"))
            price = _number(row.get("lastPrice"))
            currency = _currency(row.get("currency"))
            if symbol and price is not None and currency:
                prices[symbol] = TossPrice(
                    price, currency, _timestamp(row.get("timestamp"))
                )
        return prices

    def indicator_prices(self, symbols: Iterable[str]) -> dict[str, TossIndicatorPrice]:
        prices = {}
        for row in self._price_rows(
            "/api/v1/market-indicators/prices", "MARKET_INDICATOR_PRICE", symbols
        ):
            symbol = _text(row.get("symbol"))
            price = _number(row.get("lastPrice"))
            if symbol and price is not None:
                prices[symbol] = TossIndicatorPrice(
                    price,
                    _timestamp(row.get("timestamp")),
                )
        return prices

    def stocks(self, symbols: Iterable[str]) -> dict[str, str]:
        return {
            symbol: market
            for row in self.stock_details(symbols)
            if (symbol := _text(row.get("symbol")))
            and (market := _text(row.get("market")))
        }

    def stock_details(self, symbols: Iterable[str]) -> Iterator[dict[str, Any]]:
        return self._price_rows("/api/v1/stocks", "STOCK", symbols)

    def accounts(self) -> list[dict[str, Any]]:
        return _account_rows(self._get("/api/v1/accounts", "ACCOUNT"))

    def transactions(self, account_seq: int) -> Iterator[dict[str, Any]]:
        return self._account_pages(
            "transactions", "TRANSACTION", account_seq, {"limit": 100}
        )

    def closed_orders(self, account_seq: int) -> Iterator[dict[str, Any]]:
        return self._account_pages(
            "orders", "ORDER_HISTORY", account_seq, {"status": "CLOSED", "limit": 100}
        )

    def _account_pages(
        self,
        resource: str,
        group: str,
        account_seq: int,
        params: dict[str, str | int],
    ) -> Iterator[dict[str, Any]]:
        seen_cursors: set[str] = set()
        while True:
            page = _object(self._get(f"/api/v1/{resource}", group, params, account_seq))
            yield from _account_rows(page.get(resource))
            cursor = page.get("nextCursor")
            has_next = page.get("hasNext")
            if has_next is False and cursor is None:
                return
            if (
                has_next is not True
                or not isinstance(cursor, str)
                or not cursor
                or cursor in seen_cursors
            ):
                raise TossUnavailable("malformed-body")
            seen_cursors.add(cursor)
            params["cursor"] = cursor

    def holdings(self, account_seq: int) -> list[dict[str, Any]]:
        result = _object(
            self._get("/api/v1/holdings", "ASSET", account_seq=account_seq)
        )
        return _account_rows(result.get("items"))

    def _price_rows(
        self, path: str, group: str, symbols: Iterable[str]
    ) -> Iterator[dict[str, Any]]:
        symbols = list(dict.fromkeys(symbols))
        for start in range(0, len(symbols), _BATCH_SIZE):
            batch = symbols[start : start + _BATCH_SIZE]
            yield from _records(self._get(path, group, {"symbols": ",".join(batch)}))

    def daily_candles(self, symbol: str, count: int) -> list[TossCandle]:
        candles: dict[datetime, TossCandle] = {}
        params: dict[str, str | int] = {"symbol": symbol, "interval": "1d"}
        cursor: datetime | None = None
        while len(candles) < count:
            # The provider's inclusive cursor can repeat the previous page's last bar.
            params["count"] = min(
                _BATCH_SIZE, count - len(candles) + (cursor is not None)
            )
            page = _object(self._get("/api/v1/candles", "MARKET_DATA_CHART", params))
            for row in _records(page.get("candles")):
                candle = _candle(row)
                if candle and candle.timestamp not in candles:
                    candles[candle.timestamp] = candle
            next_before = page.get("nextBefore")
            if len(candles) >= count or next_before is None:
                break
            next_cursor = _timestamp(next_before)
            if next_cursor is None or (cursor is not None and next_cursor >= cursor):
                raise TossUnavailable("malformed-body")
            cursor = next_cursor
            params["before"] = next_before
        return list(candles.values())[:count]

    def sectors(self) -> list[TossSector]:
        result = _object(self._get("/api/v1/sectors", "SECTOR"))
        sectors = []
        for row in _records(result.get("sectors")):
            sector_id = _text(row.get("sectorId"))
            name = _text(row.get("name"))
            depth = row.get("depth")
            parent = _text(row.get("parentSectorId"))
            if (
                sector_id
                and _sector_id_pattern.fullmatch(sector_id)
                and name
                and type(depth) is int
                and depth in (0, 1, 2)
                and (depth == 0 or parent)
            ):
                sectors.append(TossSector(sector_id, name, depth, parent))
        return sectors

    def sector_stocks(
        self, sector_id: str, market_country: str
    ) -> list[TossSectorStock]:
        if not _sector_id_pattern.fullmatch(sector_id):
            raise TossUnavailable("invalid-request")
        result = _object(
            self._get(
                f"/api/v1/sectors/{sector_id}/stocks",
                "SECTOR",
                {"marketCountry": market_country},
            )
        )
        stocks = []
        for row in _records(result.get("stocks")):
            symbol = _text(row.get("symbol"))
            name = _text(row.get("name"))
            cap = _number(row.get("marketCapitalization"))
            currency = _currency(row.get("currency"))
            if symbol and name and cap is not None and currency:
                stocks.append(TossSectorStock(symbol, name, cap, currency))
        return sorted(
            stocks, key=lambda stock: stock.market_capitalization, reverse=True
        )

    def exchange_rate(self, base_currency: str, quote_currency: str) -> float:
        result = _object(
            self._get(
                "/api/v1/exchange-rate",
                "MARKET_INFO",
                {"baseCurrency": base_currency, "quoteCurrency": quote_currency},
            )
        )
        rate = _number(result.get("rate"))
        if (
            rate is None
            or rate <= 0
            or result.get("baseCurrency") != base_currency
            or result.get("quoteCurrency") != quote_currency
        ):
            raise TossUnavailable("malformed-body")
        return rate

    def _token(self) -> _Token:
        with self._state.token_lock:
            token = self._state.token
            now = time.monotonic()
            if token is not None and now < token.refresh_at:
                return token
            # A failed response can follow a successful issuance on Toss's side.
            self._state.token = None
            for attempt in range(3):
                issued_at = time.monotonic()
                response = self._send(
                    "POST",
                    "/oauth2/token",
                    data={
                        "grant_type": "client_credentials",
                        "client_id": self._client_id,
                        "client_secret": self._client_secret,
                    },
                )
                if not _wait_on_rate_limit(response, attempt):
                    break
            body = _response_body(response)
            value = _text(body.get("access_token"))
            lifetime = _number(body.get("expires_in"))
            if (
                not value
                or not _bearer_pattern.fullmatch(value)
                or lifetime is None
                or lifetime <= 0
            ):
                raise TossUnavailable("malformed-body")
            token = _Token(value, issued_at + lifetime - _REFRESH_MARGIN)
            self._state.token = token
            return token

    def _get(
        self,
        path: str,
        group: str,
        params: dict[str, str | int] | None = None,
        account_seq: int | None = None,
    ) -> Any:
        refreshed = False
        rate_retries = 0
        while True:
            token = self._token()
            self._state.pacers[group].wait()
            headers = {"Authorization": f"Bearer {token.value}"}
            if account_seq is not None:
                headers["X-Tossinvest-Account"] = str(account_seq)
            response = self._send("GET", path, params=params, headers=headers)
            if response.status_code == 401:
                with self._state.token_lock:
                    # Another thread may already have replaced this exact token.
                    if self._state.token is token:
                        self._state.token = None
                if not refreshed:
                    refreshed = True
                    continue
            if _wait_on_rate_limit(response, rate_retries):
                rate_retries += 1
                continue
            return _response_body(response).get("result")

    def _send(self, method: str, path: str, **kwargs: Any) -> requests.Response:
        session = self._session_override
        if session is None:
            session = getattr(self._sessions, "http", None)
            if session is None:
                session = requests.Session()
                # Keep netrc credentials from overriding the explicit bearer token.
                session.trust_env = False
                self._sessions.http = session
        try:
            with private_broker_request():
                return session.request(
                    method,
                    _BASE_URL + path,
                    timeout=10,
                    allow_redirects=False,
                    **kwargs,
                )
        except requests.RequestException:
            pass
        # Don't attach transport exceptions that can store the full request.
        raise TossUnavailable("network")


def _wait_on_rate_limit(response: requests.Response, retries: int) -> bool:
    if response.status_code != 429 or retries >= 2:
        return False
    value = response.headers.get("Retry-After")
    delay = _number(value)
    if delay is None and value:
        try:
            date = parsedate_to_datetime(value)
            if date.tzinfo is not None:
                delay = date.timestamp() - time.time()
        except (ValueError, TypeError, OverflowError, OSError):
            pass
    time.sleep(1 if delay is None else min(10, max(0, delay)))
    return True


def _response_body(response: requests.Response) -> dict[str, Any]:
    status = response.status_code
    if status == 401:
        raise TossUnavailable("unauthorized")
    if status == 403:
        body = _json(response)
        if isinstance(body, dict):
            error = body.get("error")
            if (isinstance(error, dict) and error.get("code") == "ip-not-allowed") or (
                error == "access_denied"
                and body.get("error_description") == "IP address not allowed"
            ):
                raise TossUnavailable("ip-not-allowed")
        raise TossUnavailable("forbidden")
    if status == 429:
        raise TossUnavailable("rate-limited")
    if not 200 <= status < 300:
        raise TossUnavailable(f"http-{status}")
    return _object(_json(response))


def _json(response: requests.Response) -> Any:
    try:
        return response.json()
    except ValueError:
        return None


def _object(value: Any) -> dict[str, Any]:
    if not isinstance(value, dict):
        raise TossUnavailable("malformed-body")
    return value


def _records(value: Any) -> Iterator[dict[str, Any]]:
    if not isinstance(value, list):
        raise TossUnavailable("malformed-body")
    return (row for row in value if isinstance(row, dict))


def _account_rows(value: Any) -> list[dict[str, Any]]:
    if not isinstance(value, list):
        raise TossUnavailable("malformed-body")
    return [_object(row) for row in value]


def _text(value: Any) -> str | None:
    return value if isinstance(value, str) and value.strip() else None


def _number(value: Any) -> float | None:
    if isinstance(value, bool) or not isinstance(value, (str, int, float)):
        return None
    try:
        number = float(value)
    except (ValueError, OverflowError):
        return None
    return number if math.isfinite(number) else None


def _currency(value: Any) -> str | None:
    return value if value in ("KRW", "USD") else None


def _timestamp(value: Any) -> datetime | None:
    if isinstance(value, str):
        try:
            timestamp = datetime.fromisoformat(value)
            if timestamp.tzinfo is not None:
                return timestamp
        except ValueError:
            pass
    return None


def _candle(row: dict[str, Any]) -> TossCandle | None:
    timestamp = _timestamp(row.get("timestamp"))
    currency = _currency(row.get("currency"))
    open_price = _number(row.get("openPrice"))
    high = _number(row.get("highPrice"))
    low = _number(row.get("lowPrice"))
    close = _number(row.get("closePrice"))
    volume = _number(row.get("volume"))
    if (
        timestamp is None
        or currency is None
        or open_price is None
        or high is None
        or low is None
        or close is None
        or volume is None
    ):
        return None
    return TossCandle(timestamp, open_price, high, low, close, volume, currency)
