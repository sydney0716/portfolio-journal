import logging
from types import SimpleNamespace
from uuid import uuid4

from fastapi.testclient import TestClient
from support import InMemoryPortfolioStore
from test_toss import SECRET, FakeResponse, FakeSession, result, token_response

from app import main
from app.config import Settings
from app.kis import KisUnavailable
from app.toss import TossClient

TOKEN = "app-test-token-that-is-at-least-32-characters"
AUTH = {"Authorization": f"Bearer {TOKEN}"}
PATH = "/v1/brokers/records"


def _api(monkeypatch, session=None, kis=None):
    if session is not None:
        toss = TossClient(str(uuid4()), SECRET, session=session)
        monkeypatch.setattr(main, "TossClient", lambda *_: toss)
    if kis is not None:
        monkeypatch.setattr(main, "KisClient", lambda *_: kis)
    return TestClient(
        main.create_app(
            settings=Settings(
                database_url="postgresql://unused",
                api_token=TOKEN,
                server_id="test-server",
                portfolio_id="primary",
                market_data_provider="disabled",
                toss_client_id="broker-tests" if session is not None else "",
                toss_client_secret=SECRET if session is not None else "",
                kis_app_key="kis-key" if kis is not None else "",
                kis_app_secret="kis-secret" if kis is not None else "",
                kis_account="11111111-01" if kis is not None else "",
            ),
            store=InMemoryPortfolioStore(),
        )
    )


def test_broker_route_pages_private_history_and_normalizes_rows(monkeypatch, caplog):
    trade = {
        "transactionType": "BUY",
        "assetClass": "STOCK",
        "symbol": "PRIVATE_FUND",
        "currency": "USD",
        "marketCountry": "US",
        "quantity": "2.5",
        "filledPrice": "31.54",
        "netAmount": "78.85",
        "transactionTime": "2026-08-15T10:00:00",
        "settlementDate": "2026-08-17",
        "settled": True,
        "isCancellation": False,
        "accountNo": "ACCOUNT_SECRET",
    }

    class DebugSession(FakeSession):
        def request(self, method, url, **kwargs):
            # Simulate urllib3's URL and opaque cursor in debug output.
            logging.getLogger("urllib3.connectionpool").debug(
                "request %s %s", url, kwargs.get("params")
            )
            return super().request(method, url, **kwargs)

    session = DebugSession(
        token_response(),
        result(
            [
                {"accountType": "PENSION_SAVINGS", "accountSeq": 1},
                {
                    "accountType": "BROKERAGE",
                    "accountSeq": 27,
                    "accountNo": "ACCOUNT_SECRET",
                },
                {"accountType": "BROKERAGE", "accountSeq": 28},
            ]
        ),
        result(
            {
                "transactions": [trade, {**trade, "settled": False}],
                "hasNext": True,
                "nextCursor": "PRIVATE_CURSOR",
            }
        ),
        result(
            {
                "transactions": [
                    {**trade, "isCancellation": True},
                    {
                        **trade,
                        "transactionType": "DEPOSIT",
                        "symbol": None,
                        "assetClass": None,
                        "netAmount": "250",
                    },
                ],
                "hasNext": False,
            }
        ),
        result(
            {
                "items": [
                    {
                        "symbol": "PRIVATE_FUND",
                        "name": "Test Fund",
                        "currency": "USD",
                        "marketCountry": "US",
                        "quantity": "2.5",
                        "accountNo": "ACCOUNT_SECRET",
                    },
                ]
            }
        ),
        result(
            [
                {
                    "symbol": "PRIVATE_FUND",
                    "name": "Toss Test Fund",
                    "currency": "USD",
                    "securityType": "ETF",
                },
            ]
        ),
    )
    api = _api(monkeypatch, session)
    assert api.post(PATH, json={"brokers": ["toss"]}).status_code == 401
    assert api.post(PATH, headers=AUTH, json={"brokers": ["other"]}).status_code == 422
    with caplog.at_level(logging.DEBUG):
        response = api.post(PATH, headers=AUTH, json={"brokers": ["toss"]})
    assert response.status_code == 200
    assert "ACCOUNT_SECRET" not in response.text
    (data,) = response.json()
    assert data["broker"] == "toss"
    assert data["skippedUnsettled"] == data["skippedCancellation"] == 1
    assert data["fetchedAt"].endswith("Z")
    assert data["records"][0] == {
        "type": "BUY",
        "id": None,
        "memo": None,
        "symbol": "PRIVATE_FUND",
        "marketCountry": "US",
        "currency": "USD",
        "name": "Toss Test Fund",
        "securityType": "ETF",
        "assetClass": "STOCK",
        "quantity": 2.5,
        "price": 31.54,
        "netAmount": 78.85,
        "amount": None,
        "commission": None,
        "tax": None,
        "exchangeRate": None,
        "transactionTime": "2026-08-15T10:00:00",
        "settlementDate": "2026-08-17",
    }
    assert data["records"][1]["type"] == "DEPOSIT"
    assert data["holdings"][0]["quantity"] == 2.5
    assert [(verb, path) for verb, path, _ in session.calls] == [
        ("POST", "/oauth2/token"),
        ("GET", "/api/v1/accounts"),
        ("GET", "/api/v1/transactions"),
        ("GET", "/api/v1/transactions"),
        ("GET", "/api/v1/holdings"),
        ("GET", "/api/v1/stocks"),
    ]
    assert session.calls[2][2]["params"] == {"limit": 100}
    assert session.calls[3][2]["params"] == {"limit": 100, "cursor": "PRIVATE_CURSOR"}
    assert all(
        call[2]["headers"]["X-Tossinvest-Account"] == "27"
        for call in session.calls[2:5]
    )
    assert all(
        "X-Tossinvest-Account" not in session.calls[i][2]["headers"] for i in [1, 5]
    )
    assert all(
        value not in caplog.text
        for value in ("ACCOUNT_SECRET", "PRIVATE_FUND", "PRIVATE_CURSOR", "78.85")
    )


def test_broker_route_uses_isin_for_toss_stocks_without_symbols(monkeypatch):
    trade = {
        "transactionType": "BUY",
        "assetClass": "STOCK",
        "symbol": None,
        "currency": "USD",
        "settled": True,
        "isCancellation": False,
    }
    session = FakeSession(
        token_response(),
        result([{"accountType": "BROKERAGE", "accountSeq": 27}]),
        result(
            {
                "transactions": [
                    {**trade, "isinCode": "US9314271084"},
                    {**trade, "isinCode": "US0378331005", "symbol": ""},
                    trade,
                    {**trade, "isinCode": "US931427108A"},
                    {**trade, "isinCode": "US931427108"},
                    {**trade, "isinCode": 9314271084},
                    {**trade, "isinCode": "US9314271084", "assetClass": None},
                    {**trade, "isinCode": "US0378331005", "symbol": "AAPL"},
                ],
                "hasNext": False,
            }
        ),
        result({"items": []}),
        result([{"symbol": "AAPL", "name": "Apple", "currency": "USD"}]),
    )
    response = _api(monkeypatch, session).post(
        PATH, headers=AUTH, json={"brokers": ["toss"]}
    )
    assert response.status_code == 200
    (data,) = response.json()
    assert [(row["symbol"], row["name"]) for row in data["records"]] == [
        ("US9314271084", "Walgreens Boots Alliance"),
        ("US0378331005", "US0378331005"),
        (None, None),
        (None, None),
        (None, None),
        (None, None),
        (None, None),
        ("AAPL", "Apple"),
    ]
    assert [
        request["params"]
        for _, path, request in session.calls
        if path == "/api/v1/stocks"
    ] == [{"symbols": "AAPL"}]


def test_broker_route_returns_only_unavailable_for_incomplete_history(monkeypatch):
    session = FakeSession(
        token_response(),
        result([{"accountType": "BROKERAGE", "accountSeq": 27}]),
        result({"transactions": [], "hasNext": True, "nextCursor": "opaque"}),
        result({"transactions": [], "hasNext": True, "nextCursor": "opaque"}),
    )
    response = _api(monkeypatch, session).post(
        PATH, headers=AUTH, json={"brokers": ["toss"]}
    )
    assert response.status_code == 200
    assert response.json() == [{"broker": "toss", "error": "unavailable"}]


def test_broker_route_returns_unavailable_when_unconfigured_or_denied(monkeypatch):
    request = {"brokers": ["toss"]}
    expected = [{"broker": "toss", "error": "unavailable"}]
    assert _api(monkeypatch).post(PATH, headers=AUTH, json=request).json() == [
        {"broker": "toss", "error": "not-configured"}
    ]
    session = FakeSession(
        token_response(), FakeResponse({"accountNo": "private"}, status=403)
    )
    assert (
        _api(monkeypatch, session).post(PATH, headers=AUTH, json=request).json()
        == expected
    )


def test_broker_route_keeps_other_broker_records_when_kis_fails(monkeypatch):
    def kis_failure():
        raise KisUnavailable("private error")

    toss = FakeSession(
        token_response(),
        result([{"accountType": "BROKERAGE", "accountSeq": 27}]),
        result({"transactions": [], "hasNext": False}),
        result({"items": []}),
    )
    api = _api(monkeypatch, toss, kis=SimpleNamespace(today=kis_failure))
    response = api.post(PATH, headers=AUTH, json={"brokers": ["toss", "kis"]})
    assert response.status_code == 200
    by_broker = {item["broker"]: item for item in response.json()}
    assert by_broker["kis"] == {"broker": "kis", "error": "unavailable"}
    assert by_broker["toss"]["records"] == []
    assert "error" not in by_broker["toss"]
    assert "private error" not in response.text
