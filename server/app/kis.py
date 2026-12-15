from __future__ import annotations

import hashlib
import json
import re
import time
from calendar import monthrange
from collections.abc import Callable, Iterator
from datetime import UTC, date, datetime, timedelta, timezone
from threading import Lock, local
from typing import Any

import requests

from .broker_http import private_broker_request
from .store import BrokerToken, BrokerTokenStore

KST = timezone(timedelta(hours=9))
_BASE_URL = "https://openapi.koreainvestment.com:9443"
_TRADING = "/uapi/domestic-stock/v1/trading"
_DAY = timedelta(days=1)
_BEARER = re.compile(r"[A-Za-z0-9._~+/-]+=*")


_MIN_INTERVAL = 0.5


class KisUnavailable(RuntimeError):
    pass


class KisClient:
    def __init__(
        self,
        app_key: str,
        app_secret: str,
        account: str,
        token_store: BrokerTokenStore,
        *,
        session: requests.Session | None = None,
        now: Callable[[], datetime] = lambda: datetime.now(UTC),
        monotonic: Callable[[], float] = time.monotonic,
        sleep: Callable[[float], None] = time.sleep,
    ) -> None:
        self._app_key = app_key
        self._app_secret = app_secret
        self._account, self._product = account.split("-")
        self._token_store = token_store
        credential = hashlib.sha256(json.dumps([app_key, app_secret]).encode())
        self._token_key = "kis:" + credential.hexdigest()
        self._session = session
        self._sessions = local()
        self._now = now
        self._monotonic = monotonic
        self._sleep = sleep
        self._request_lock = Lock()
        self._next_at = 0.0

    def today(self) -> date:
        return self._now().astimezone(KST).date()

    def trade_windows(
        self, today: date
    ) -> Iterator[tuple[list[dict[str, Any]], list[dict[str, Any]]]]:
        recent = True
        end = today
        empty_years = 0
        while empty_years < 2:
            start = _months_before(end if recent else end + _DAY, 3 if recent else 12)
            period = {"INQR_STRT_DT": _ymd(start), "INQR_END_DT": _ymd(end)}
            orders = self._account_pages(
                "inquire-daily-ccld",
                "TTTC0081R" if recent else "CTSC9215R",
                {
                    **period,
                    "SLL_BUY_DVSN_CD": "00",
                    "PDNO": "",
                    "CCLD_DVSN": "01",
                    "INQR_DVSN": "00",
                    "INQR_DVSN_3": "00",
                    "ORD_GNO_BRNO": "",
                    "ODNO": "",
                    "INQR_DVSN_1": "",
                    "EXCG_ID_DVSN_CD": "ALL",
                },
            )
            if orders:
                empty_years = 0
                costs = self._account_pages(
                    "inquire-period-trade-profit",
                    "TTTC8715R",
                    {**period, "SORT_DVSN": "02", "CBLC_DVSN": "00", "PDNO": ""},
                )
                yield orders, costs
            elif not recent:
                empty_years += 1
            recent = False
            end = start - _DAY

    def holdings(self) -> list[dict[str, Any]]:
        return self._account_pages(
            "inquire-balance",
            "TTTC8434R",
            {
                "AFHR_FLPR_YN": "N",
                "OFL_YN": "",
                "INQR_DVSN": "02",
                "UNPR_DVSN": "01",
                "FUND_STTL_ICLD_YN": "N",
                "FNCG_AMT_AUTO_RDPT_YN": "N",
                "PRCS_DVSN": "00",
            },
        )

    def dividends(
        self, ticker: str, start: date, end: date
    ) -> Iterator[dict[str, Any]]:
        params = {
            "CTS": "",
            "GB1": "0",
            "F_DT": _ymd(start),
            "T_DT": _ymd(end),
            "SHT_CD": ticker,
            "HIGH_GB": "",
        }
        continuation = ""
        seen: set[str] = set()
        while True:
            body, more = self._get(
                "/uapi/domestic-stock/v1/ksdinfo/dividend",
                "HHKDB669102C0",
                params,
                continuation,
            )
            if body is None:
                if continuation:
                    raise KisUnavailable("incomplete-page")
                return
            rows = _rows(body, allow_single=True)
            signature = json.dumps(rows, sort_keys=True)
            if signature in seen:
                raise KisUnavailable("repeated-page")
            seen.add(signature)
            yield from rows
            if not more:
                return
            cursor = body.get("cts")
            if isinstance(cursor, str):
                params["CTS"] = cursor
            continuation = "N"

    def _account_pages(
        self, endpoint: str, tr_id: str, params: dict[str, str]
    ) -> list[dict[str, Any]]:
        params = {
            "CANO": self._account,
            "ACNT_PRDT_CD": self._product,
            "CTX_AREA_FK100": "",
            "CTX_AREA_NK100": "",
            **params,
        }
        continuation = ""
        rows: list[dict[str, Any]] = []
        seen: set[tuple[str, str]] = set()
        while True:
            body, more = self._get(
                f"{_TRADING}/{endpoint}", tr_id, params, continuation
            )
            if body is None:
                if continuation:
                    raise KisUnavailable("incomplete-page")
                return []
            rows.extend(_rows(body))
            if not more:
                return rows
            fk = body.get("ctx_area_fk100")
            nk = body.get("ctx_area_nk100")
            if not isinstance(fk, str) or not isinstance(nk, str):
                raise KisUnavailable("malformed-pagination")
            cursor = (fk, nk)
            if not any(value.strip() for value in cursor) or cursor in seen:
                raise KisUnavailable("malformed-pagination")
            seen.add(cursor)
            params.update(CTX_AREA_FK100=cursor[0], CTX_AREA_NK100=cursor[1])
            continuation = "N"

    def _get(self, path: str, tr_id: str, params: dict[str, str], continuation: str):
        token = self._token_store.broker_token(self._token_key, self._refresh_token)
        for attempt in range(2):
            response = self._send(
                "GET",
                path,
                params=params,
                headers={
                    "authorization": f"Bearer {token.value}",
                    "appkey": self._app_key,
                    "appsecret": self._app_secret,
                    "tr_id": tr_id,
                    "custtype": "P",
                    "tr_cont": continuation,
                },
            )
            body = _body(response)
            # KIS throttles some accounts below its published per-second limit.
            if body.get("msg_cd") == "EGW00201" and attempt == 0:
                self._sleep(1)
                continue
            break
        if body.get("msg_cd") == "KIOK0560" and response.ok:
            return None, False
        if not response.ok or body.get("rt_cd") != "0":
            raise KisUnavailable("request-failed")
        return body, response.headers.get("tr_cont") in {"M", "F"}

    def _refresh_token(self, cached: BrokerToken | None) -> BrokerToken:
        if cached is not None and cached.expires_at > self._now() + timedelta(
            minutes=10
        ):
            return cached
        for attempt in range(2):
            issued = self._now()
            response = self._send(
                "POST",
                "/oauth2/tokenP",
                json={
                    "grant_type": "client_credentials",
                    "appkey": self._app_key,
                    "appsecret": self._app_secret,
                },
            )
            body = _body(response)
            if body.get("error_code") == "EGW00133" and attempt == 0:
                self._sleep(61)
                continue
            break
        value = body.get("access_token")
        if (
            not response.ok
            or not isinstance(value, str)
            or not _BEARER.fullmatch(value)
        ):
            raise KisUnavailable("token-unavailable")
        expires_at = _expiry(body, issued)
        if expires_at <= issued:
            raise KisUnavailable("invalid-token-expiry")
        return BrokerToken(value=value, expires_at=expires_at)

    def _send(self, method: str, path: str, **kwargs: Any) -> requests.Response:
        session = self._session or getattr(self._sessions, "http", None)
        if session is None:
            session = requests.Session()
            session.trust_env = False
            self._sessions.http = session
        with self._request_lock:
            delay = self._next_at - self._monotonic()
            if delay > 0:
                self._sleep(delay)
            self._next_at = self._monotonic() + _MIN_INTERVAL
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
        raise KisUnavailable("network")


def _body(response: requests.Response) -> dict[str, Any]:
    try:
        body = response.json()
        if isinstance(body, dict):
            return body
    except ValueError:
        pass
    raise KisUnavailable("malformed-body")


def _rows(body: dict[str, Any], *, allow_single: bool = False) -> list[dict[str, Any]]:
    rows = body.get("output1")
    if allow_single and isinstance(rows, dict):
        return [rows]
    if not isinstance(rows, list) or not all(isinstance(row, dict) for row in rows):
        raise KisUnavailable("malformed-rows")
    return rows


def _expiry(body: dict[str, Any], issued: datetime) -> datetime:
    value = body.get("access_token_token_expired")
    try:
        if isinstance(value, str):
            expires_at = datetime.fromisoformat(value)
            if expires_at.tzinfo is None:
                expires_at = expires_at.replace(tzinfo=KST)
            return expires_at.astimezone(UTC)
        seconds = body.get("expires_in")
        if type(seconds) is int and seconds > 0:
            return issued + timedelta(seconds=seconds)
    except (ValueError, OverflowError):
        pass
    raise KisUnavailable("invalid-token-expiry")


def _months_before(day: date, months: int) -> date:
    year, month = divmod(day.year * 12 + day.month - 1 - months, 12)
    return date(year, month + 1, min(day.day, monthrange(year, month + 1)[1]))


def _ymd(day: date) -> str:
    return day.strftime("%Y%m%d")
