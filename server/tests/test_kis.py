import logging
from copy import deepcopy
from datetime import UTC, date, datetime, timedelta
from types import SimpleNamespace

import pytest
from support import InMemoryPortfolioStore

from app.brokers import fetch_kis_records
from app.config import Settings
from app.kis import KisClient
from app.toss import TossUnavailable

_PRIVATE_KEY = "private-kis-key"
_PRIVATE_SECRET = "private-kis-secret"
_PRIVATE_ACCOUNT = "01234567-01"
_PRIVATE_TOKEN = "private-kis-bearer"
_NOW = datetime(2026, 9, 30, 0, tzinfo=UTC)
_NO_DATA = {"rt_cd": "1", "msg_cd": "KIOK0560"}


class Clock:
    def __init__(self):
        self.elapsed = 0.0
        self.delays = []

    def sleep(self, seconds):
        self.delays.append(seconds)
        self.elapsed += seconds

    def now(self):
        return _NOW + timedelta(seconds=self.elapsed)

    def monotonic(self):
        return self.elapsed


class Session:
    def __init__(self, *replies):
        self.replies = iter(replies)
        self.calls = []

    def request(self, method, url, **kwargs):
        prefix = "https://openapi.koreainvestment.com:9443"
        assert url.startswith(prefix)
        assert not kwargs["allow_redirects"]
        self.calls.append((method, url.removeprefix(prefix), deepcopy(kwargs)))
        logging.getLogger("urllib3.connectionpool").debug("request %s %s", url, kwargs)
        return next(self.replies)


def _response(body, *, ok=True, more=""):
    return SimpleNamespace(json=lambda: body, ok=ok, headers={"tr_cont": more})


def _token(value=_PRIVATE_TOKEN):
    return _response({"access_token": value, "expires_in": 86400})


def _page(*rows, more="", **fields):
    return _response({"rt_cd": "0", "output1": list(rows), **fields}, more=more)


def _client(session, clock=None, store=None):
    clock = clock or Clock()
    return KisClient(
        _PRIVATE_KEY,
        _PRIVATE_SECRET,
        _PRIVATE_ACCOUNT,
        store or InMemoryPortfolioStore(),
        session=session,
        monotonic=clock.monotonic,
        sleep=clock.sleep,
        now=clock.now,
    )


def _order(id, day, quantity, amount, *, side="02", price="0", **overrides):
    return {
        "odno": id,
        "ord_dt": day,
        "ord_tmd": "090014",
        "pdno": "012340",
        "prdt_name": "Test Fund",
        "tot_ccld_qty": str(quantity),
        "tot_ccld_amt": str(amount),
        "avg_prvs": price,
        "sll_buy_dvsn_cd": side,
        "cncl_yn": "N",
        **overrides,
    }


def _div(record="20260817", pay="2026/09/09", rate="", amount="361"):
    return {
        "record_date": record,
        "divi_pay_dt": pay,
        "per_sto_divi_amt": amount,
        "stk_divi_rate": rate,
    }


def test_kis_read_history_allocates_won_and_applies_ksd_cutoff(caplog):
    # Monday's record date looks back through the weekend to Thursday.
    # Friday's buy is excluded even though it precedes the record date.
    session = Session(
        _token(),
        _page(
            _order("001", "20260813", 10, 13700),
            more="M",
            ctx_area_fk100=" first ",
            ctx_area_nk100=" next ",
        ),
        _page(
            _order("002", "20260814", 5, 8700),
            _order("003", "20260820", 2, 3200),
            _order("004", "20260820", 2, 4400, side="01"),
            _order("005", "20260820", 3, 7400, side="01"),
            _order("006", "20260820", 9, 21000, cncl_yn="Y"),
            _order("007", "20260820", 0, 0),
        ),
        _page(
            {"trad_dt": "20260820", "pdno": "012340", "fee": "11", "tl_tax": "7"},
            more="F",
            ctx_area_fk100=" cost ",
            ctx_area_nk100=" page ",
        ),
        _page({"trad_dt": "20260813", "pdno": "012340", "fee": "2", "tl_tax": "0"}),
        _response(_NO_DATA),
        _response(_NO_DATA),
        _page(_div(), _div(amount="0", rate="0.5"), _div("20260901", "20261010")),
        _page({"pdno": "012340", "prdt_name": "Test Fund", "hldg_qty": "12"}),
    )
    clock = Clock()
    master = SimpleNamespace(
        stock_details=lambda _: [
            {"symbol": "012340", "currency": "KRW", "securityType": "ETF"},
        ]
    )
    with caplog.at_level(logging.DEBUG):
        result = fetch_kis_records(_client(session, clock), master)
    assert result.broker == "kis"
    assert (
        result.skippedStockDividend
        == result.skippedCancellation
        == result.skippedUnsettled
        == 1
    )
    assert result.holdings[0].quantity == 12
    records = {row.id: row for row in result.records}
    first = records["kis:20260813-001"]
    assert first.price == 1370 and first.securityType == "ETF"
    assert first.transactionTime == "2026-08-13T09:00:14+09:00"
    trades = [records[f"kis:20260820-00{i}"] for i in (3, 4, 5)]
    assert [order.commission for order in trades] == [2, 3, 6]
    assert [order.tax for order in trades] == [0, 2, 5]
    dividend = records["kis:div:012340:20260817"]
    assert (dividend.quantity, dividend.price, dividend.amount) == (10, 361, 3610)
    assert dividend.tax == 550 and dividend.netAmount == 3060
    assert dividend.memo == "Dividend (KSD calc)"
    assert dividend.transactionTime == "2026-09-09T00:00:00+09:00"
    assert len(records) == 6
    assert sum(method == "POST" for method, _, _ in session.calls) == 1
    assert session.calls[0][1] == "/oauth2/tokenP"
    for method, _, call in session.calls[1:]:
        assert method == "GET"
        assert call["headers"]["authorization"] == f"Bearer {_PRIVATE_TOKEN}"
        assert call["headers"]["custtype"] == "P"
        assert call["headers"]["appkey"] == _PRIVATE_KEY
        assert call["headers"]["appsecret"] == _PRIVATE_SECRET
    assert session.calls[2][2]["headers"]["tr_cont"] == "N"
    assert session.calls[2][2]["params"]["CTX_AREA_FK100"] == " first "
    assert session.calls[4][2]["headers"]["tr_cont"] == "N"
    assert session.calls[4][2]["params"]["CTX_AREA_NK100"] == " page "
    assert session.calls[7][2]["params"]["F_DT"] == "20260813"
    assert session.calls[7][2]["params"]["T_DT"] == "20260930"
    assert len(clock.delays) == len(session.calls) - 1
    assert clock.elapsed == pytest.approx(0.5 * (len(session.calls) - 1))
    assert all(
        secret not in caplog.text
        for secret in (
            _PRIVATE_KEY,
            _PRIVATE_SECRET,
            _PRIVATE_TOKEN,
            "01234567",
            "13700",
        )
    )


def test_kis_recent_and_older_windows_stop_after_two_consecutive_empty_years():
    session = Session(
        _token(),
        _response(_NO_DATA),
        _response(_NO_DATA),
        _page(_order("01", "20240801", 1, 100)),
        _page(),
        _response(_NO_DATA),
        _response(_NO_DATA),
    )
    windows = list(_client(session).trade_windows(date(2026, 9, 30)))
    assert len(windows) == 1
    orders = [
        (
            kw["headers"]["tr_id"],
            kw["params"]["INQR_STRT_DT"],
            kw["params"]["INQR_END_DT"],
        )
        for _, path, kw in session.calls
        if path.endswith("inquire-daily-ccld")
    ]
    assert orders == [
        ("TTTC0081R", "20260630", "20260930"),
        ("CTSC9215R", "20250630", "20260629"),
        ("CTSC9215R", "20240630", "20250629"),
        ("CTSC9215R", "20230630", "20240629"),
        ("CTSC9215R", "20220630", "20230629"),
    ]
    fees = session.calls[4][2]
    assert fees["headers"]["tr_id"] == "TTTC8715R"
    assert (fees["params"]["INQR_STRT_DT"], fees["params"]["INQR_END_DT"]) == orders[2][
        1:
    ]


def test_kis_token_reopens_from_store_and_renews_with_one_cooldown():
    store = InMemoryPortfolioStore()
    clock = Clock()
    first = Session(_token(), _page())
    assert _client(first, clock, store).holdings() == []
    second = Session(_page())
    assert _client(second, clock, store).holdings() == []
    assert [call[0] for call in second.calls] == ["GET"]
    clock.elapsed += 86400 - 600
    third = Session(
        _response({"error_code": "EGW00133"}, ok=False),
        _token("another-bearer"),
        _page(),
    )
    assert _client(third, clock, store).holdings() == []
    assert [call[0] for call in third.calls] == ["POST", "POST", "GET"]
    assert clock.delays.count(61) == 1
    assert third.calls[-1][2]["headers"]["authorization"] == "Bearer another-bearer"


def test_kis_token_second_refusal_propagates_without_another_retry():
    clock = Clock()
    refusal = _response({"error_code": "EGW00133"}, ok=False)
    client = _client(Session(refusal, refusal), clock)
    result = fetch_kis_records(client, None)
    assert result.error == "unavailable"
    assert clock.delays == [61]


def test_kis_config_is_all_or_none_and_redacts_credentials():
    required = {
        "database_url": "postgresql://unused",
        "api_token": "x" * 32,
        "server_id": "test",
        "portfolio_id": "primary",
    }
    Settings(**required).validate()
    with pytest.raises(RuntimeError, match="all three"):
        Settings(**required, kis_app_key=_PRIVATE_KEY).validate()
    with pytest.raises(RuntimeError, match="format"):
        Settings(
            **required,
            kis_app_key=_PRIVATE_KEY,
            kis_app_secret=_PRIVATE_SECRET,
            kis_account="wrong-account",
        ).validate()
    configured = Settings(
        **required,
        kis_app_key=_PRIVATE_KEY,
        kis_app_secret=_PRIVATE_SECRET,
        kis_account=_PRIVATE_ACCOUNT,
    )
    configured.validate()
    assert configured.kis_enabled
    assert all(
        secret not in repr(configured)
        for secret in (_PRIVATE_KEY, _PRIVATE_SECRET, _PRIVATE_ACCOUNT)
    )


def test_kis_returns_records_when_the_optional_toss_lookup_fails():
    def unavailable(_):
        raise TossUnavailable("network")

    client = SimpleNamespace(
        today=lambda: date(2026, 9, 30),
        trade_windows=lambda _: [([_order("01", "20260813", 10, 13700)], [])],
        holdings=list,
        dividends=lambda *_: [],
    )
    independent = fetch_kis_records(client, SimpleNamespace(stock_details=unavailable))
    assert independent.records[0].id == "kis:20260813-01"
    assert independent.records[0].securityType is None
    assert fetch_kis_records(client, None).records[0].securityType == "STOCK"


def test_kis_retries_once_after_per_second_limit():
    throttled = _response({"rt_cd": "1", "msg_cd": "EGW00201"}, ok=False)
    clock = Clock()
    session = Session(_token(), throttled, _page({"pdno": "005930", "hldg_qty": "3"}))
    client = _client(session, clock)

    assert client.holdings() == [{"pdno": "005930", "hldg_qty": "3"}]
    assert [method for method, _, _ in session.calls] == ["POST", "GET", "GET"]
    assert 1 in clock.delays

    session = Session(_token(), throttled, throttled)
    with pytest.raises(Exception, match="request-failed"):
        _client(session).holdings()
