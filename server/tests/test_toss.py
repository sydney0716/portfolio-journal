from __future__ import annotations

import traceback
from concurrent.futures import ThreadPoolExecutor
from copy import deepcopy
from datetime import datetime
from threading import Barrier, Event
from types import SimpleNamespace

import pytest
import requests

from app import toss, toss_check
from app.config import Settings
from app.toss import TossClient, TossUnavailable

SECRET = "private-client-secret"
TOKEN = "private-access-token"
NEXT_TOKEN = "replacement-access-token"
TIMESTAMP = "2026-03-25T09:30:00+09:00"


class FakeSession:
    def __init__(self, *responses):
        self.responses = iter(responses)
        self.calls = []

    def request(self, method, url, **kwargs):
        assert url.startswith("https://openapi.tossinvest.com/")
        assert kwargs.pop("allow_redirects") is False
        assert kwargs.pop("timeout") == 10
        self.calls.append(
            (
                method,
                url.removeprefix("https://openapi.tossinvest.com"),
                deepcopy(kwargs),
            )
        )
        response = next(self.responses)
        if isinstance(response, Exception):
            raise response
        return response


class FakeResponse:
    def __init__(self, body=None, *, status=200, retry_after=None):
        self.body = body
        self.status_code = status
        self.headers = {} if retry_after is None else {"Retry-After": retry_after}

    def json(self):
        if isinstance(self.body, ValueError):
            raise self.body
        return self.body


class FakeClock:
    def __init__(self):
        self.now = 1000
        self.delays = []

    def monotonic(self):
        return self.now

    def sleep(self, delay):
        self.delays.append(delay)
        self.now += delay


@pytest.fixture(autouse=True)
def clock(monkeypatch):
    clock = FakeClock()
    monkeypatch.setattr(toss, "time", clock)
    monkeypatch.setattr(toss, "_states", {})
    return clock


def token_response(value=TOKEN):
    return FakeResponse({"access_token": value, "expires_in": 3600})


def result(value):
    return FakeResponse({"result": value})


def quote(symbol="AAPL", price="186.02", currency="USD"):
    return {
        "symbol": symbol,
        "lastPrice": price,
        "currency": currency,
        "timestamp": TIMESTAMP,
    }


def test_reuses_token_until_five_minutes_before_expiry(clock):
    session = FakeSession(
        token_response(),
        result([quote()]),
        result([quote()]),
        token_response(NEXT_TOKEN),
        result([quote()]),
    )
    client = TossClient("client", SECRET, session=session)
    assert client.prices(["AAPL"])["AAPL"] == (
        186.02,
        "USD",
        datetime.fromisoformat(TIMESTAMP),
    )
    clock.now += 3299
    client.prices(["AAPL"])
    clock.now += 1
    client.prices(["AAPL"])

    assert session.calls[0] == (
        "POST",
        "/oauth2/token",
        {
            "data": {
                "grant_type": "client_credentials",
                "client_id": "client",
                "client_secret": SECRET,
            }
        },
    )
    assert [
        kwargs["headers"]["Authorization"]
        for method, _, kwargs in session.calls
        if method == "GET"
    ] == [
        f"Bearer {TOKEN}",
        f"Bearer {TOKEN}",
        f"Bearer {NEXT_TOKEN}",
    ]


def test_stock_listing_markets_use_stock_endpoint_and_chunks(clock):
    symbols = ["247540", *(f"{i:06d}" for i in range(1, 200)), "005930"]
    session = FakeSession(
        token_response(),
        result([{"symbol": "247540", "market": "KOSDAQ"}, {"symbol": "000001"}, None]),
        result([{"symbol": "005930", "market": "KOSPI"}]),
    )
    client = TossClient("client", SECRET, session=session)
    assert client.stocks(symbols) == {"247540": "KOSDAQ", "005930": "KOSPI"}
    assert [(method, path) for method, path, _ in session.calls[1:]] == [
        ("GET", "/api/v1/stocks"),
        ("GET", "/api/v1/stocks"),
    ]
    assert [call[2]["params"]["symbols"].split(",") for call in session.calls[1:]] == [
        symbols[:200],
        symbols[200:],
    ]
    assert clock.delays == [0.25]


def test_one_issuance_across_threads_and_instances():
    workers = 8
    start = Barrier(workers)
    issuing = Event()
    release = Event()
    posts = []

    def request(method, url, **kwargs):
        if method == "POST":
            posts.append(url)
            issuing.set()
            assert release.wait(timeout=5)
            return token_response()
        return result([quote()])

    session = SimpleNamespace(request=request)

    def get_price():
        client = TossClient("client", SECRET, session=session)
        start.wait(timeout=5)
        return client.prices(["AAPL"])["AAPL"].last_price

    with ThreadPoolExecutor(max_workers=workers) as pool:
        futures = [pool.submit(get_price) for _ in range(workers)]
        try:
            assert issuing.wait(timeout=5)
        finally:
            release.set()
        assert [future.result(timeout=5) for future in futures] == [186.02] * workers
    assert len(posts) == 1


@pytest.mark.parametrize("second_status", [200, 401])
def test_reissues_after_401_and_retries_once(second_status):
    session = FakeSession(
        token_response(),
        FakeResponse(status=401),
        token_response(NEXT_TOKEN),
        FakeResponse({"result": [quote()]}, status=second_status),
    )
    client = TossClient("client", SECRET, session=session)
    if second_status == 401:
        with pytest.raises(TossUnavailable, match="^unauthorized$"):
            client.prices(["AAPL"])
    else:
        assert client.prices(["AAPL"])["AAPL"].last_price == 186.02

    assert [call[0] for call in session.calls] == ["POST", "GET", "POST", "GET"]
    assert session.calls[1][2]["headers"]["Authorization"] == f"Bearer {TOKEN}"
    assert session.calls[3][2]["headers"]["Authorization"] == f"Bearer {NEXT_TOKEN}"


def test_concurrent_401s_only_replace_rejected_token_once():
    rejected = Barrier(2)
    posts = []

    def request(method, url, **kwargs):
        if method == "POST":
            value = NEXT_TOKEN if posts else TOKEN
            posts.append(value)
            return token_response(value)
        if kwargs["headers"]["Authorization"] == f"Bearer {TOKEN}":
            rejected.wait(timeout=5)
            return FakeResponse(status=401)
        return result([quote()])

    client = TossClient("client", SECRET, session=SimpleNamespace(request=request))
    with ThreadPoolExecutor(max_workers=2) as pool:
        futures = [pool.submit(client.prices, ["AAPL"]) for _ in range(2)]
        assert all(
            future.result(timeout=5)["AAPL"].last_price == 186.02 for future in futures
        )
    assert posts == [TOKEN, NEXT_TOKEN]


@pytest.mark.parametrize("on_token", [False, True])
def test_429_honors_retry_after_and_stops_after_two_retries(clock, on_token):
    throttled = [
        FakeResponse(status=429, retry_after="2"),
        FakeResponse(status=429, retry_after="60"),
        FakeResponse(status=429),
    ]
    session = (
        FakeSession(*throttled)
        if on_token
        else FakeSession(token_response(), *throttled)
    )
    client = TossClient("client", SECRET, session=session)
    with pytest.raises(TossUnavailable, match="^rate-limited$"):
        client.prices(["AAPL"])

    assert len(session.calls) == (3 if on_token else 4)
    assert clock.delays == [2, 10]


def test_429_uses_default_delay_when_retry_after_missing(clock):
    session = FakeSession(token_response(), FakeResponse(status=429), result([quote()]))
    client = TossClient("client", SECRET, session=session)
    assert client.prices(["AAPL"])["AAPL"].last_price == 186.02
    assert clock.delays == [1]


def test_prices_chunk_at_200_and_drop_malformed_records(clock):
    symbols = [f"A{index}" for index in range(201)]
    session = FakeSession(
        token_response(),
        result(
            [
                quote(symbols[0]),
                quote(symbols[1], "NaN"),
                quote(symbols[2], None),
                quote(symbols[3], True),
                quote(symbols[4], "inf"),
                quote(symbols[5], "1", None),
                quote(symbols[6], -(10**400)),
                None,
            ]
        ),
        result([quote(symbols[-1], 42)]),
    )
    client = TossClient("client", SECRET, session=session)
    prices = client.prices(symbols)
    assert set(prices) == {symbols[0], symbols[-1]}
    assert prices[symbols[-1]].last_price == 42
    assert [call[2]["params"]["symbols"].split(",") for call in session.calls[1:]] == [
        symbols[:200],
        symbols[200:],
    ]
    assert clock.delays == pytest.approx([1 / 12])


def candle(day, **overrides):
    return {
        "timestamp": f"2025-01-{day:02}T00:00:00+09:00",
        "openPrice": "10",
        "highPrice": "12",
        "lowPrice": "9",
        "closePrice": "11",
        "volume": "0",
        "currency": "KRW",
        **overrides,
    }


def test_candles_page_using_inclusive_cursor_and_drop_bad_numbers():
    before = candle(8)["timestamp"]
    session = FakeSession(
        token_response(),
        result({"candles": [candle(9), candle(8)], "nextBefore": before}),
        result(
            {
                "candles": [candle(8), candle(7, volume=None), candle(6)],
                "nextBefore": None,
            }
        ),
    )
    client = TossClient("client", SECRET, session=session)
    candles = client.daily_candles("005930", 205)
    assert [row.timestamp.day for row in candles] == [9, 8, 6]
    assert candles[0].close_price == 11
    assert candles[0].volume == 0
    assert session.calls[1][1:] == (
        "/api/v1/candles",
        {
            "params": {"symbol": "005930", "interval": "1d", "count": 200},
            "headers": {"Authorization": f"Bearer {TOKEN}"},
        },
    )
    assert session.calls[2][2]["params"]["before"] == before


def test_candles_terminate_on_repeated_cursor():
    page = {"candles": [candle(8)], "nextBefore": candle(8)["timestamp"]}
    session = FakeSession(token_response(), result(page), result(page))
    client = TossClient("client", SECRET, session=session)
    with pytest.raises(TossUnavailable, match="^malformed-body$"):
        client.daily_candles("005930", 2)


def test_sector_endpoints_keep_hierarchy_and_sort_valid_market_caps(clock):
    session = FakeSession(
        token_response(),
        result(
            {
                "sectors": [
                    {
                        "sectorId": "1",
                        "name": "Technology",
                        "depth": 0,
                        "parentSectorId": None,
                    },
                    {
                        "sectorId": "2",
                        "name": "Chips",
                        "depth": 1,
                        "parentSectorId": "1",
                    },
                    {"sectorId": "3", "name": "Invalid", "depth": float("inf")},
                ]
            }
        ),
        result(
            {
                "stocks": [
                    {
                        "symbol": "AAA",
                        "name": "Smaller",
                        "marketCapitalization": "5",
                        "currency": "KRW",
                    },
                    {
                        "symbol": "BBB",
                        "name": "Larger",
                        "marketCapitalization": "10",
                        "currency": "KRW",
                    },
                    {
                        "symbol": "CCC",
                        "name": "Unknown",
                        "marketCapitalization": None,
                        "currency": "KRW",
                    },
                ]
            }
        ),
        result([quote()]),
    )
    client = TossClient("client", SECRET, session=session)
    sectors = client.sectors()
    assert [(sector.depth, sector.parent_sector_id) for sector in sectors] == [
        (0, None),
        (1, "1"),
    ]
    stocks = client.sector_stocks(sectors[0].sector_id, "US")
    assert [
        (row.symbol, row.market_capitalization, row.currency) for row in stocks
    ] == [
        ("BBB", 10, "KRW"),
        ("AAA", 5, "KRW"),
    ]
    client.prices(["AAPL"])
    assert session.calls[2][1] == "/api/v1/sectors/1/stocks"
    assert session.calls[2][2]["params"] == {"marketCountry": "US"}
    assert clock.delays == [0.25]


@pytest.mark.parametrize(
    ("response", "category"),
    [
        (
            requests.ConnectionError(f"Authorization: Bearer {TOKEN} {SECRET}"),
            "network",
        ),
        (FakeResponse({"error": f"{SECRET} {TOKEN}"}, status=503), "http-503"),
        (FakeResponse(ValueError(f"{SECRET} {TOKEN}")), "malformed-body"),
        (result({"wrong": [TOKEN, SECRET]}), "malformed-body"),
    ],
)
def test_provider_errors_do_not_expose_credentials(response, category, caplog):
    client = TossClient(
        "client", SECRET, session=FakeSession(token_response(), response)
    )
    with pytest.raises(TossUnavailable, match=f"^{category}$") as error:
        client.prices(["AAPL"])
    output = "".join(traceback.format_exception(error.value)) + caplog.text
    assert error.value.__context__ is None
    for sensitive in (TOKEN, SECRET, "Authorization: Bearer"):
        assert sensitive not in output


def test_check_reports_each_market_value(monkeypatch, capsys):
    session = FakeSession(
        token_response(),
        result(
            [
                {"symbol": "KOSPI", "lastPrice": "2812.45", "timestamp": None},
                {"symbol": "KOSDAQ", "lastPrice": "845.32"},
            ]
        ),
        result([quote("005930", "72200", "KRW"), quote()]),
        result({"rate": "1380.5", "baseCurrency": "USD", "quoteCurrency": "KRW"}),
    )
    monkeypatch.setattr(
        toss_check, "TossClient", lambda *args: TossClient(*args, session=session)
    )
    monkeypatch.setenv("TOSS_CLIENT_ID", "client")
    monkeypatch.setenv("TOSS_CLIENT_SECRET", SECRET)
    assert toss_check.main() == 0
    assert capsys.readouterr().out.splitlines() == [
        "token ok",
        "KOSPI ok 2812.45",
        "KOSDAQ ok 845.32",
        "005930 ok 72200.0",
        "AAPL ok 186.02",
        "USD/KRW ok 1380.5",
    ]
    assert [call[2]["params"] for call in session.calls[1:]] == [
        {"symbols": "KOSPI,KOSDAQ"},
        {"symbols": "005930,AAPL"},
        {"baseCurrency": "USD", "quoteCurrency": "KRW"},
    ]
    assert session.calls[1][1] == "/api/v1/market-indicators/prices"
    assert session.calls[3][1] == "/api/v1/exchange-rate"


def test_check_reports_ip_not_allowed(monkeypatch, capsys):
    session = FakeSession(
        FakeResponse(
            {
                "error": "access_denied",
                "error_description": "IP address not allowed",
                "detail": SECRET,
            },
            status=403,
        )
    )
    monkeypatch.setattr(
        toss_check, "TossClient", lambda *args: TossClient(*args, session=session)
    )
    monkeypatch.setenv("TOSS_CLIENT_ID", "client")
    monkeypatch.setenv("TOSS_CLIENT_SECRET", SECRET)
    assert toss_check.main() == 1
    assert capsys.readouterr().out == "token ip-not-allowed\n"


def test_check_without_credentials(monkeypatch, capsys):
    monkeypatch.delenv("TOSS_CLIENT_ID", raising=False)
    monkeypatch.delenv("TOSS_CLIENT_SECRET", raising=False)
    assert toss_check.main() == 1
    assert capsys.readouterr().out == "Toss not configured\n"


@pytest.fixture
def server_environment(monkeypatch):
    monkeypatch.setenv("DATABASE_URL", "postgresql://unused")
    monkeypatch.setenv("PORTFOLIO_API_TOKEN", "a" * 32)
    monkeypatch.setenv("PORTFOLIO_SERVER_ID", "test-server")
    monkeypatch.setenv("PORTFOLIO_ID", "primary")
    monkeypatch.setenv("PORTFOLIO_MARKET_DATA_PROVIDER", "yfinance")
    monkeypatch.delenv("PORTFOLIO_MARKET_INDEX_SYMBOLS", raising=False)
    monkeypatch.delenv("TOSS_CLIENT_ID", raising=False)
    monkeypatch.delenv("TOSS_CLIENT_SECRET", raising=False)


@pytest.mark.parametrize(
    ("present", "missing"),
    [
        ("TOSS_CLIENT_ID", "TOSS_CLIENT_SECRET"),
        ("TOSS_CLIENT_SECRET", "TOSS_CLIENT_ID"),
    ],
)
def test_startup_requires_both_credentials(
    monkeypatch, server_environment, present, missing
):
    monkeypatch.setenv(present, SECRET)
    with pytest.raises(RuntimeError, match=missing) as error:
        Settings.from_environment()
    assert SECRET not in str(error.value)


def test_optional_toss_settings(monkeypatch, server_environment):
    assert not Settings.from_environment().toss_enabled
    monkeypatch.setenv("TOSS_CLIENT_ID", " client ")
    monkeypatch.setenv("TOSS_CLIENT_SECRET", SECRET)
    settings = Settings.from_environment()
    assert settings.toss_enabled
    assert settings.toss_client_id == "client"
    assert settings.toss_client_secret == SECRET
    assert SECRET not in repr(settings)
