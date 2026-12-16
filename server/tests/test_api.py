from datetime import UTC, datetime, timedelta
from functools import partial
from types import SimpleNamespace

import pandas as pd
import pytest
from fastapi.testclient import TestClient
from support import InMemoryPortfolioStore

from app import closes, main, market_data, market_map, symbol_search
from app.config import Settings
from app.main import create_app
from app.market_data import (
    MarketDataProvider,
    MarketDataUnavailable,
    ProviderCandle,
    ProviderHistoryQuery,
    ProviderHistoryResult,
    ProviderQuote,
    YFinanceMarketDataProvider,
)
from app.models import (
    MarketDataHistoryRequest,
    MarketDataSnapshotRequest,
    MarketDataSnapshotResponse,
    MarketQuoteResponse,
)
from app.store import MarketUniverseMember, StoredMarketCandle, StoredMarketUniverse
from app.toss import TossPrice, TossSector, TossSectorStock

TOKEN = "test-token-that-is-at-least-thirty-two-characters"
AUTHORIZATION = {"Authorization": f"Bearer {TOKEN}"}
NOW = datetime(2026, 8, 8, tzinfo=UTC)


def test_symbol_search_requires_token_and_validates_query(monkeypatch):
    calls = []

    def fake_search(query, **_):
        calls.append(query)
        quotes = [{"symbol": "VOO", "exchange": "PCX", "quoteType": "ETF"}]
        return SimpleNamespace(response={"quotes": quotes}, quotes=quotes)

    monkeypatch.setattr(symbol_search.yfinance, "Search", fake_search)
    api = client()
    endpoint = "/v1/market-data/symbol-search"
    assert api.post(endpoint, json={"query": "VOO"}).status_code == 401
    for query in ("", "x" * 51, 123):
        response = api.post(endpoint, headers=AUTHORIZATION, json={"query": query})
        assert response.status_code == 422
    response = api.post(endpoint, headers=AUTHORIZATION, json={"query": "VOO"})
    assert response.status_code == 200
    assert response.json() == [
        {
            "ticker": "VOO",
            "name": "VOO",
            "type": "etf",
            "market": "US",
            "currency": "USD",
            "sector": "",
        }
    ]
    assert calls == ["VOO"]


def test_symbol_search_returns_503_on_provider_failure(monkeypatch):
    def fail(*_, **__):
        raise OSError("provider unavailable")

    monkeypatch.setattr(symbol_search.yfinance, "Search", fail)
    response = client().post(
        "/v1/market-data/symbol-search",
        headers=AUTHORIZATION,
        json={"query": "VOO"},
    )
    assert response.status_code == 503


def test_market_map_api_requires_token_and_serializes_contract(monkeypatch):
    store = InMemoryPortfolioStore()
    store.upsert_market_universe(
        StoredMarketUniverse(
            "US",
            NOW,
            (MarketUniverseMember("BRK.B", "Berkshire Hathaway", "Financials", 600),),
        )
    )
    calls = []

    def download(symbols, **_):
        calls.append(symbols)
        return pd.DataFrame({("Close", "BRK-B"): [200, 220]})

    monkeypatch.setattr(market_map.yfinance, "download", download)
    api = client(store=store)
    endpoint = "/v1/market-data/map"
    assert api.post(endpoint, json={"market": "US"}).status_code == 401
    assert api.post(endpoint, headers=AUTHORIZATION, json={}).status_code == 422
    for market in ("other", ""):
        unavailable = api.post(endpoint, headers=AUTHORIZATION, json={"market": market})
        assert unavailable.status_code == 503
        assert unavailable.json() == {"detail": "Market map data is unavailable."}
    assert calls == []

    response = api.post(endpoint, headers=AUTHORIZATION, json={"market": "US"})
    assert response.status_code == 200
    assert response.json() == {
        "market": "US",
        "asOf": "2026-08-08T00:00:00Z",
        "isOpen": False,
        "sectors": [
            {
                "name": "Financials",
                "marketCap": 600,
                "tiles": [
                    {
                        "ticker": "BRK.B",
                        "name": "Berkshire Hathaway",
                        "marketCap": 600,
                        "price": 220,
                        "changePercent": 220 / 200 - 1,
                        "currency": "USD",
                    }
                ],
            }
        ],
    }
    assert calls == [["BRK-B"]]


@pytest.fixture
def pending_market_builds(monkeypatch):
    pending = []
    monkeypatch.setattr(
        main,
        "MarketMapService",
        partial(market_map.MarketMapService, run_build=pending.append),
    )
    return pending


def test_market_map_api_serves_kr_after_build(monkeypatch, pending_market_builds):
    monkeypatch.setattr(
        market_map.yfinance,
        "screen",
        lambda *_, **__: {
            "quotes": [
                {
                    "symbol": "005930.KS",
                    "exchange": "KSC",
                    "marketCap": 1000,
                    "shortName": "Samsung",
                }
            ]
        },
    )
    monkeypatch.setattr(
        market_map.yfinance,
        "Ticker",
        lambda _: SimpleNamespace(info={"sector": "Technology"}),
    )

    def download(symbols, **_):
        assert symbols == ["005930.KS"]
        return pd.DataFrame({("Close", "005930.KS"): [50_000, 60_000]})

    monkeypatch.setattr(market_map.yfinance, "download", download)
    api = client()
    endpoint = "/v1/market-data/map"
    response = api.post(endpoint, headers=AUTHORIZATION, json={"market": "KR"})
    assert response.status_code == 503
    assert response.json() == {"detail": "Market map data is unavailable."}
    assert len(pending_market_builds) == 1
    pending_market_builds.pop()()

    response = api.post(endpoint, headers=AUTHORIZATION, json={"market": "KR"})
    assert response.status_code == 200
    assert response.json() == {
        "market": "KR",
        "asOf": "2026-08-08T00:00:00Z",
        "isOpen": False,
        "sectors": [
            {
                "name": "Technology",
                "marketCap": 1000,
                "tiles": [
                    {
                        "ticker": "005930",
                        "name": "Samsung",
                        "marketCap": 1000,
                        "price": 60_000,
                        "changePercent": 60_000 / 50_000 - 1,
                        "currency": "KRW",
                    }
                ],
            }
        ],
    }


@pytest.mark.parametrize("configured", [False, True])
def test_snapshot_api_wires_toss_and_preserves_legacy_quote_json(
    monkeypatch, configured
):
    def load_yahoo(symbols):
        assert list(symbols) == ["AAPL"]
        return {"AAPL": ProviderQuote(110, 100, "USD", NOW)}

    def create_toss(client_id, client_secret):
        assert configured and (client_id, client_secret) == ("fake-id", "fake-secret")
        return SimpleNamespace(
            prices=lambda symbols: (
                {"AAPL": TossPrice(120, "USD", NOW)} if symbols == ["AAPL"] else {}
            ),
        )

    monkeypatch.setattr(main, "TossClient", create_toss)
    monkeypatch.setattr(market_data, "_load_yfinance_quotes", load_yahoo)
    settings = Settings(
        "postgresql://unused",
        TOKEN,
        "test-server",
        "primary",
        toss_client_id="fake-id" if configured else "",
        toss_client_secret="fake-secret" if configured else "",
    )
    request = {
        "assets": [
            {"ticker": "AAPL", "type": "stock", "market": "US", "currency": "USD"}
        ],
        "includeIndices": False,
        "includeExchangeRates": False,
    }
    store = InMemoryPortfolioStore()
    if configured:
        seed_previous_close(store, "AAPL", "USD", NOW - timedelta(days=2), 100)
    with TestClient(create_app(settings=settings, store=store)) as api:
        response = api.post(
            "/v1/market-data/snapshot", headers=AUTHORIZATION, json=request
        )
    assert response.status_code == 200
    body = response.json()
    assert body["provider"] == ("toss" if configured else "yfinance")
    assert body["failedSymbols"] == []
    asset = body["quotes"][0]
    if configured:
        assert asset.pop("source") == "toss"
        assert asset.pop("fetchedAt") is not None
    else:
        assert asset.pop("fetchedAt") is None
    assert asset == {
        "symbol": "AAPL",
        "providerSymbol": "AAPL",
        "price": 120 if configured else 110,
        "currency": "USD",
        "dayChangePercent": pytest.approx(0.2 if configured else 0.1),
        "marketTime": "2026-08-08T00:00:00Z",
    }


def test_market_map_api_uses_configured_toss_client(monkeypatch, pending_market_builds):
    store = InMemoryPortfolioStore()
    calls = []
    timestamp = NOW - timedelta(hours=1)
    seed_previous_close(store, "005930.KS", "KRW", NOW - timedelta(days=1), 100)

    def create_toss(client_id, client_secret):
        assert (client_id, client_secret) == ("fake-id", "fake-secret")

        def sector_stocks(sector_id, market):
            calls.append((sector_id, market))
            return [TossSectorStock("005930", "Samsung", 700, "KRW")]

        def prices(symbols):
            assert tuple(symbols) == ("005930",)
            return {"005930": TossPrice(110, "KRW", timestamp)}

        return SimpleNamespace(
            sectors=lambda: [TossSector("1", "가전제품", 0, None)],
            sector_stocks=sector_stocks,
            prices=prices,
            stocks=lambda _: {"005930": "KOSPI"},
        )

    monkeypatch.setattr(main, "TossClient", create_toss)
    settings = Settings(
        "postgresql://unused",
        TOKEN,
        "test-server",
        "primary",
        toss_client_id="fake-id",
        toss_client_secret="fake-secret",
    )
    with TestClient(
        create_app(settings=settings, store=store, market_map_now=lambda: NOW)
    ) as api:
        endpoint = "/v1/market-data/map"
        assert (
            api.post(endpoint, headers=AUTHORIZATION, json={"market": "KR"}).status_code
            == 503
        )
        pending_market_builds.pop()()
        response = api.post(endpoint, headers=AUTHORIZATION, json={"market": "KR"})
        assert response.status_code == 200
    body = response.json()
    assert set(body) == {"market", "asOf", "isOpen", "sectors"}
    assert [sector["name"] for sector in body["sectors"]] == ["IT/전자"]
    assert body["sectors"][0]["tiles"][0] == {
        "ticker": "005930",
        "name": "Samsung",
        "marketCap": 700,
        "price": 110,
        "changePercent": pytest.approx(0.1),
        "currency": "KRW",
        "source": "toss",
    }
    assert calls == [("1", "KR")]
    assert store.get_market_universe("KR").source == "toss"


def seed_previous_close(store, symbol, currency, day, close):
    store.upsert_market_candles(
        provider="yfinance",
        provider_symbol=symbol,
        interval="1d",
        adjusted=True,
        range_name="3M",
        currency=currency,
        fetched_at=NOW,
        candles=[StoredMarketCandle(day, close, close, close, close, 100)],
    )


def test_configured_kr_history_and_snapshot_share_exact_listing_and_cache(monkeypatch):
    store = InMemoryPortfolioStore()
    close_date = NOW - timedelta(days=2)
    seed_previous_close(store, "247540.KS", "KRW", close_date, 194_000)
    calls = []

    def stocks(symbols):
        calls.append(tuple(symbols))
        return {"247540": "KOSDAQ"}

    def history(symbol, range_name, interval, adjusted):
        assert (symbol, range_name, interval, adjusted) == (
            "247540.KQ",
            "3M",
            "1d",
            True,
        )
        return [ProviderCandle(close_date, 100, 100, 100, 100, 100)]

    def no_download(*args, **kwargs):
        pytest.fail("The previous close is already in the chart cache")

    monkeypatch.setattr(
        main,
        "TossClient",
        lambda *_: SimpleNamespace(
            stocks=stocks,
            prices=lambda _: {
                "247540": TossPrice(125, "KRW", NOW - timedelta(hours=12))
            },
        ),
    )
    monkeypatch.setattr(market_data, "_load_yfinance_daily_candles", history)
    monkeypatch.setattr(market_data.yfinance, "download", no_download)
    settings = Settings(
        "postgresql://unused",
        TOKEN,
        "test-server",
        "primary",
        toss_client_id="fake-id",
        toss_client_secret="fake-secret",
    )
    with TestClient(
        create_app(settings=settings, store=store, market_history_now=lambda: NOW)
    ) as api:
        chart = api.post(
            "/v1/market-data/history",
            headers=AUTHORIZATION,
            json=history_request(
                ticker="247540.KS", market="KR", currency="KRW", range_name="3M"
            ),
        )
        snapshot = api.post(
            "/v1/market-data/snapshot",
            headers=AUTHORIZATION,
            json={
                "includeIndices": False,
                "includeExchangeRates": False,
                "assets": [
                    {
                        "ticker": "247540",
                        "type": "stock",
                        "market": "KR",
                        "currency": "KRW",
                    },
                ],
            },
        )
    assert chart.status_code == snapshot.status_code == 200
    assert chart.json()["providerSymbol"] == "247540.KQ"
    quote = snapshot.json()["quotes"][0]
    assert quote["price"] == 125
    assert quote["dayChangePercent"] == pytest.approx(0.25)
    assert quote["source"] == "toss"
    assert calls == [("247540",)]


def test_market_map_api_returns_503_when_universe_unavailable_or_disabled(
    monkeypatch, pending_market_builds
):
    calls = []

    def unavailable(*_, **__):
        calls.append(True)
        raise OSError("Wikipedia unavailable")

    monkeypatch.setattr(market_map.requests, "get", unavailable)
    endpoint = "/v1/market-data/map"
    response = client().post(endpoint, headers=AUTHORIZATION, json={"market": "US"})
    assert response.status_code == 503
    assert response.json() == {"detail": "Market map data is unavailable."}
    assert len(pending_market_builds) == 1
    pending_market_builds.pop()()

    disabled = client(market_data_setting="disabled")
    response = disabled.post(endpoint, headers=AUTHORIZATION, json={"market": "US"})
    assert response.status_code == 503
    assert response.json() == {"detail": "Server market data is disabled."}
    assert calls == [True]
    assert pending_market_builds == []


def ledger(
    *,
    cash: float = 0,
    schema_version: int = 1,
    assets: list[dict] | None = None,
    asset_profiles: list[dict] | None = None,
) -> dict:
    document = {
        "ledgerSchemaVersion": schema_version,
        "calculationPolicyVersion": "financial-calculation-policy-v3",
        "baseCurrency": "KRW",
        "cashBalances": {"KRW": cash, "USD": 0},
        "cashBalancesAreOpeningBalances": True,
        "assets": assets or [],
        "transactions": [],
        "journalEntries": [],
    }
    if asset_profiles is not None:
        document["assetProfiles"] = asset_profiles
    return document


def asset(*, ticker: str = "PORT") -> dict:
    return {
        "ticker": ticker,
        "name": "Portfolio Asset",
        "type": "stock",
        "market": "US",
        "sector": "Testing",
        "currency": "USD",
    }


def asset_profile(
    *,
    ticker: str = "PORT",
    profile_id: str = "asset-profile:PORT",
    memo: str = "Long-term thesis.",
) -> dict:
    return {
        "id": profile_id,
        "profileSchemaVersion": 1,
        "assetTicker": ticker,
        "nameOverride": "Preferred Portfolio Name",
        "sectorOverride": "Software",
        "memo": memo,
        "createdAt": "2026-08-04T00:00:00Z",
        "updatedAt": "2026-08-04T00:00:00Z",
        "revision": 1,
    }


def transaction(*, transaction_id: str) -> dict:
    transaction_asset = asset()
    return {
        "id": transaction_id,
        "asset": transaction_asset,
        "type": "buy",
        "date": "2025-01-01T00:00:00Z",
        "quantity": 1,
        "price": 100,
        "fees": 0,
        "tax": 0,
        "memo": "Test buy",
    }


def client(
    market_data_provider: MarketDataProvider | None = None,
    *,
    store: InMemoryPortfolioStore | None = None,
    market_history_now: datetime = NOW,
    market_data_setting: str = "yfinance",
) -> TestClient:
    settings = Settings(
        database_url="postgresql://unused",
        api_token=TOKEN,
        server_id="test-server",
        portfolio_id="primary",
        market_data_provider=market_data_setting,
    )
    resolved_store = store or InMemoryPortfolioStore()
    return TestClient(
        create_app(
            settings=settings,
            store=resolved_store,
            market_data_provider=market_data_provider,
            market_history_now=lambda: market_history_now,
            market_map_now=lambda: NOW,
        )
    )


def history_request(
    *,
    ticker: str = "AAPL",
    asset_type: str = "stock",
    market: str = "US",
    currency: str = "USD",
    range_name: str = "6M",
    interval: str = "1d",
) -> dict:
    return {
        "asset": {
            "ticker": ticker,
            "type": asset_type,
            "market": market,
            "currency": currency,
        },
        "range": range_name,
        "interval": interval,
    }


def candle(
    *,
    time: datetime = datetime(2026, 8, 7, tzinfo=UTC),
    close: float = 184,
) -> ProviderCandle:
    return ProviderCandle(
        time=time,
        open=180,
        high=185,
        low=178,
        close=close,
        volume=12_345_678,
    )


def test_health_is_public_but_portfolio_requires_authentication() -> None:
    with client() as api:
        assert api.get("/health").json() == {"status": "ok"}
        assert api.get("/v1/portfolio").status_code == 401


def test_market_data_requires_authentication_and_returns_provider_data() -> None:
    provider = FakeMarketDataProvider()
    request = {
        "assets": [
            {
                "ticker": "AAPL",
                "type": "stock",
                "market": "US",
                "currency": "USD",
            }
        ],
        "includeExchangeRates": True,
        "includeIndices": True,
    }
    with client(provider) as api:
        assert api.post("/v1/market-data/snapshot", json=request).status_code == 401
        response = api.post(
            "/v1/market-data/snapshot",
            headers=AUTHORIZATION,
            json=request,
        )

    assert response.status_code == 200
    assert response.json()["provider"] == "test"
    assert response.json()["quotes"][0]["symbol"] == "AAPL"
    assert provider.request is not None
    assert provider.request.include_exchange_rates is True
    assert provider.request.include_indices is True


def test_market_closes_api_authorizes_validates_and_serializes(monkeypatch) -> None:
    calls = []

    def download(symbol, currency, market, start, end, now):
        calls.append((symbol, currency, market, start, end))
        return {start: 101.5}

    monkeypatch.setattr(closes, "_download_closes", download)
    now = datetime(2026, 7, 10, 7, tzinfo=UTC)
    api = client(market_history_now=now)
    asset = {"ticker": "005930.KS", "type": "etf", "market": "KR", "currency": "KRW"}
    body = {"assets": [asset], "start": "2026-07-10"}
    endpoint = "/v1/market-data/closes"
    unauthorized = api.post(endpoint, json=body)
    assert unauthorized.status_code == 401
    assert unauthorized.headers["WWW-Authenticate"] == "Bearer"
    for invalid in (
        {**body, "assets": [asset] * 101},
        {**body, "assets": [{**asset, "type": "crypto"}]},
        {**body, "start": "2026-07-10T00:00:00Z"},
        {**body, "start": 0},
    ):
        assert (
            api.post(endpoint, headers=AUTHORIZATION, json=invalid).status_code == 422
        )
    assert not calls

    response = api.post(endpoint, headers=AUTHORIZATION, json=body)
    assert response.status_code == 200
    assert response.json() == {
        "series": [{**asset, "closes": [{"date": "2026-07-10", "close": 101.5}]}],
        "failedSymbols": [],
    }
    assert calls == [
        ("005930.KS", "KRW", "KR", now.date(), now.date() + timedelta(days=1))
    ]

    future = api.post(
        endpoint, headers=AUTHORIZATION, json={**body, "start": "2026-07-11"}
    )
    assert future.json() == {"series": [{**asset, "closes": []}], "failedSymbols": []}
    assert len(calls) == 1


def test_market_history_requires_authentication_and_validates_request() -> None:
    provider = FakeMarketDataProvider()
    with client(provider) as api:
        assert (
            api.post(
                "/v1/market-data/history",
                json=history_request(),
            ).status_code
            == 401
        )

        invalid_range = api.post(
            "/v1/market-data/history",
            headers=AUTHORIZATION,
            json=history_request(range_name="10Y"),
        )
        invalid_interval = api.post(
            "/v1/market-data/history",
            headers=AUTHORIZATION,
            json=history_request(interval="1h"),
        )
        invalid_type = api.post(
            "/v1/market-data/history",
            headers=AUTHORIZATION,
            json=history_request(asset_type="cash"),
        )

    assert invalid_range.status_code == 422
    assert invalid_interval.status_code == 422
    assert invalid_type.status_code == 422
    assert provider.history_queries == []


def test_market_history_cold_cache_fetches_and_fresh_cache_reuses() -> None:
    provider = FakeMarketDataProvider()
    store = InMemoryPortfolioStore()
    with client(provider, store=store) as api:
        first = api.post(
            "/v1/market-data/history",
            headers=AUTHORIZATION,
            json=history_request(),
        )
        second = api.post(
            "/v1/market-data/history",
            headers=AUTHORIZATION,
            json=history_request(),
        )

    first_body = first.json()
    second_body = second.json()
    assert first.status_code == 200
    assert first_body["provider"] == "yfinance"
    assert first_body["providerSymbol"] == "AAPL"
    assert first_body["adjusted"] is True
    assert first_body["freshness"]["status"] == "fresh"
    assert first_body["freshness"]["message"] is None
    assert first_body["candles"][0]["close"] == 184
    assert second.status_code == 200
    assert second_body["freshness"]["status"] == "cached"
    assert second_body["candles"] == first_body["candles"]
    assert len(provider.history_queries) == 1
    assert store.get("primary") is None


def test_market_history_stale_cache_refreshes_and_upserts() -> None:
    provider = FakeMarketDataProvider(
        history_results=[
            ProviderHistoryResult(
                provider="yfinance",
                provider_symbol="AAPL",
                interval="1d",
                range_name="6M",
                currency="USD",
                adjusted=True,
                candles=[candle(close=220)],
            )
        ]
    )
    store = InMemoryPortfolioStore()
    store.upsert_market_candles(
        provider="yfinance",
        provider_symbol="AAPL",
        interval="1d",
        adjusted=True,
        range_name="6M",
        currency="USD",
        candles=[
            StoredMarketCandle(
                time=datetime(2026, 8, 7, tzinfo=UTC),
                open=90,
                high=110,
                low=80,
                close=100,
                volume=1000,
            )
        ],
        fetched_at=NOW - timedelta(days=1),
    )

    with client(provider, store=store) as api:
        refreshed = api.post(
            "/v1/market-data/history",
            headers=AUTHORIZATION,
            json=history_request(),
        )
        cached = api.post(
            "/v1/market-data/history",
            headers=AUTHORIZATION,
            json=history_request(),
        )

    assert refreshed.status_code == 200
    assert refreshed.json()["freshness"]["status"] == "fresh"
    assert refreshed.json()["candles"][0]["close"] == 220
    assert cached.status_code == 200
    assert cached.json()["freshness"]["status"] == "cached"
    assert cached.json()["candles"][0]["close"] == 220
    assert len(provider.history_queries) == 1


def test_market_history_provider_failure_returns_stale_cached_candles() -> None:
    provider = FakeMarketDataProvider(
        history_error=MarketDataUnavailable("test provider unavailable.")
    )
    store = InMemoryPortfolioStore()
    store.upsert_market_candles(
        provider="yfinance",
        provider_symbol="AAPL",
        interval="1d",
        adjusted=True,
        range_name="6M",
        currency="USD",
        candles=[
            StoredMarketCandle(
                time=datetime(2026, 8, 7, tzinfo=UTC),
                open=90,
                high=110,
                low=80,
                close=100,
                volume=1000,
            )
        ],
        fetched_at=NOW - timedelta(days=1),
    )

    with client(provider, store=store) as api:
        response = api.post(
            "/v1/market-data/history",
            headers=AUTHORIZATION,
            json=history_request(),
        )

    body = response.json()
    assert response.status_code == 200
    assert body["freshness"]["status"] == "stale"
    assert "Provider refresh failed" in body["freshness"]["message"]
    assert body["failedSymbols"] == ["AAPL"]
    assert body["candles"][0]["close"] == 100


def test_market_history_provider_failure_without_cache_returns_unavailable() -> None:
    provider = FakeMarketDataProvider(
        history_error=MarketDataUnavailable("test provider unavailable.")
    )
    with client(provider) as api:
        response = api.post(
            "/v1/market-data/history",
            headers=AUTHORIZATION,
            json=history_request(),
        )

    assert response.status_code == 503
    assert response.json()["detail"] == "test provider unavailable."


def test_market_indicator_history_reuses_cache_and_returns_stale_on_failure() -> None:
    calls: list[tuple[str, str, str, bool]] = []

    def load(symbol: str, range_name: str, interval: str, adjusted: bool):
        calls.append((symbol, range_name, interval, adjusted))
        if len(calls) > 1:
            raise OSError("test provider unavailable")
        return [candle()]

    provider = YFinanceMarketDataProvider(index_symbols=[], history_loader=load)
    store = InMemoryPortfolioStore()
    endpoint = "/v1/market-data/history"
    krw_request = history_request(
        ticker="USD_KRW", asset_type="indicator", currency="KRW"
    )
    usd_request = history_request(
        ticker="USD_KRW", asset_type="indicator", currency="USD"
    )
    with client(provider, store=store) as api:
        fresh = api.post(endpoint, headers=AUTHORIZATION, json=krw_request)
        cached = api.post(endpoint, headers=AUTHORIZATION, json=usd_request)

    assert calls == [("KRW=X", "6M", "1d", False)]
    with client(
        provider, store=store, market_history_now=NOW + timedelta(days=1)
    ) as api:
        stale = api.post(endpoint, headers=AUTHORIZATION, json=usd_request)

    for response, status, currency in [
        (fresh, "fresh", "KRW"),
        (cached, "cached", "USD"),
        (stale, "stale", "USD"),
    ]:
        assert response.status_code == 200
        body = response.json()
        assert body["freshness"]["status"] == status
        assert body["providerSymbol"] == "KRW=X"
        assert body["adjusted"] is False
        assert body["currency"] == currency
        assert body["candles"][0]["close"] == 184
        assert body["candles"] == fresh.json()["candles"]
    assert stale.json()["failedSymbols"] == ["USD_KRW"]
    assert calls == [("KRW=X", "6M", "1d", False)] * 2
    assert store.get("primary") is None


def test_market_indicator_history_unknown_id_returns_unavailable() -> None:
    def load(*_):
        raise AssertionError("Unknown indicator should never call the provider")

    provider = YFinanceMarketDataProvider(index_symbols=[], history_loader=load)
    with client(provider) as api:
        response = api.post(
            "/v1/market-data/history",
            headers=AUTHORIZATION,
            json=history_request(ticker="UNKNOWN", asset_type="indicator"),
        )

    assert response.status_code == 503
    assert response.json()["detail"] == "Market indicator history is unavailable."


def test_initializes_and_reads_portfolio() -> None:
    with client() as api:
        assert api.get("/v1/portfolio", headers=AUTHORIZATION).status_code == 404
        response = api.put(
            "/v1/portfolio",
            headers={
                **AUTHORIZATION,
                "Idempotency-Key": "initialize-test",
            },
            json={"expectedRevision": 0, "ledger": ledger(cash=1000)},
        )
        assert response.status_code == 200
        assert response.json()["revision"] == 1
        assert response.json()["serverId"] == "test-server"
        assert response.json()["ledger"]["cashBalances"]["KRW"] == 1000
        assert response.json()["ledger"]["ledgerSchemaVersion"] == 3
        assert response.json()["ledger"]["assetProfiles"] == []
        assert response.json()["ledger"]["notes"] == []

        fetched = api.get("/v1/portfolio", headers=AUTHORIZATION)
        assert fetched.status_code == 200
        assert fetched.json()["revision"] == 1
        assert fetched.json()["ledger"] == response.json()["ledger"]


def test_v2_asset_profiles_round_trip_and_advance_revision() -> None:
    profile = asset_profile()
    document = ledger(
        schema_version=2,
        assets=[asset()],
        asset_profiles=[profile],
    )
    with client() as api:
        initialized = api.put(
            "/v1/portfolio",
            headers={**AUTHORIZATION, "Idempotency-Key": "profile-create"},
            json={"expectedRevision": 0, "ledger": document},
        )
        assert initialized.status_code == 200
        assert initialized.json()["revision"] == 1
        assert initialized.json()["ledger"]["assetProfiles"] == [profile]

        updated_profile = {
            **profile,
            "memo": "Updated long-term thesis.",
            "updatedAt": "2026-08-04T01:00:00Z",
            "revision": 2,
        }
        updated_document = {
            **document,
            "assetProfiles": [updated_profile],
        }
        updated = api.put(
            "/v1/portfolio",
            headers={**AUTHORIZATION, "Idempotency-Key": "profile-update"},
            json={"expectedRevision": 1, "ledger": updated_document},
        )
        assert updated.status_code == 200
        assert updated.json()["revision"] == 2
        assert updated.json()["ledger"]["assetProfiles"] == [updated_profile]

        fetched = api.get("/v1/portfolio", headers=AUTHORIZATION)
        assert fetched.status_code == 200
        assert fetched.json()["revision"] == 2
        assert fetched.json()["ledger"]["assetProfiles"] == [updated_profile]


def test_rejects_duplicate_and_unknown_asset_profile_tickers() -> None:
    duplicate = ledger(
        schema_version=2,
        assets=[asset()],
        asset_profiles=[
            asset_profile(),
            asset_profile(profile_id="asset-profile:duplicate"),
        ],
    )
    unknown = ledger(
        schema_version=2,
        assets=[asset()],
        asset_profiles=[asset_profile(ticker="MISSING")],
    )

    with client() as api:
        duplicate_response = api.put(
            "/v1/portfolio",
            headers={**AUTHORIZATION, "Idempotency-Key": "duplicate-profile"},
            json={"expectedRevision": 0, "ledger": duplicate},
        )
        unknown_response = api.put(
            "/v1/portfolio",
            headers={**AUTHORIZATION, "Idempotency-Key": "unknown-profile"},
            json={"expectedRevision": 0, "ledger": unknown},
        )

    assert duplicate_response.status_code == 422
    assert unknown_response.status_code == 422


def test_rejects_invalid_asset_profile_fields() -> None:
    invalid_profiles = []

    with_identity_field = asset_profile()
    with_identity_field["currency"] = "KRW"
    invalid_profiles.append(with_identity_field)

    blank_override = asset_profile()
    blank_override["nameOverride"] = "  "
    invalid_profiles.append(blank_override)

    oversized_memo = asset_profile(memo="x" * 20_001)
    invalid_profiles.append(oversized_memo)

    non_utc_timestamp = asset_profile()
    non_utc_timestamp["updatedAt"] = "2026-08-04T09:00:00+09:00"
    invalid_profiles.append(non_utc_timestamp)

    reversed_timestamps = asset_profile()
    reversed_timestamps["updatedAt"] = "2026-08-03T23:59:59Z"
    invalid_profiles.append(reversed_timestamps)

    invalid_revision = asset_profile()
    invalid_revision["revision"] = 0
    invalid_profiles.append(invalid_revision)

    with client() as api:
        for index, profile in enumerate(invalid_profiles):
            response = api.put(
                "/v1/portfolio",
                headers={
                    **AUTHORIZATION,
                    "Idempotency-Key": f"invalid-profile-{index}",
                },
                json={
                    "expectedRevision": 0,
                    "ledger": ledger(
                        schema_version=2,
                        assets=[asset()],
                        asset_profiles=[profile],
                    ),
                },
            )
            assert response.status_code == 422


def test_enforces_asset_profiles_by_ledger_schema_version() -> None:
    v1_with_profiles = ledger(
        assets=[asset()],
        asset_profiles=[asset_profile()],
    )
    v2_without_profiles = ledger(schema_version=2, assets=[asset()])

    with client() as api:
        v1_response = api.put(
            "/v1/portfolio",
            headers={**AUTHORIZATION, "Idempotency-Key": "v1-with-profiles"},
            json={"expectedRevision": 0, "ledger": v1_with_profiles},
        )
        v2_response = api.put(
            "/v1/portfolio",
            headers={**AUTHORIZATION, "Idempotency-Key": "v2-without-profiles"},
            json={"expectedRevision": 0, "ledger": v2_without_profiles},
        )

    assert v1_response.status_code == 422
    assert v2_response.status_code == 422


def test_rejects_stale_revision_and_reports_current_revision() -> None:
    with client() as api:
        headers = {**AUTHORIZATION, "Idempotency-Key": "first-write"}
        assert (
            api.put(
                "/v1/portfolio",
                headers=headers,
                json={"expectedRevision": 0, "ledger": ledger()},
            ).status_code
            == 200
        )
        conflict = api.put(
            "/v1/portfolio",
            headers={**AUTHORIZATION, "Idempotency-Key": "stale-write"},
            json={"expectedRevision": 0, "ledger": ledger(cash=1)},
        )
        assert conflict.status_code == 409
        assert conflict.json() == {
            "error": "revision_conflict",
            "currentRevision": 1,
        }


def test_idempotent_retry_does_not_create_another_revision() -> None:
    with client() as api:
        headers = {**AUTHORIZATION, "Idempotency-Key": "same-request"}
        request = {"expectedRevision": 0, "ledger": ledger(cash=42)}
        first = api.put("/v1/portfolio", headers=headers, json=request)
        second = api.put("/v1/portfolio", headers=headers, json=request)
        assert first.status_code == 200
        assert second.status_code == 200
        assert first.json()["revision"] == second.json()["revision"] == 1


def test_rejects_reused_idempotency_key_for_different_body() -> None:
    with client() as api:
        headers = {**AUTHORIZATION, "Idempotency-Key": "reused-key"}
        first = api.put(
            "/v1/portfolio",
            headers=headers,
            json={"expectedRevision": 0, "ledger": ledger(cash=1)},
        )
        assert first.status_code == 200
        second = api.put(
            "/v1/portfolio",
            headers=headers,
            json={"expectedRevision": 1, "ledger": ledger(cash=2)},
        )
        assert second.status_code == 409
        assert second.json() == {"error": "idempotency_key_reused"}


def test_rejects_duplicate_transaction_ids() -> None:
    document = ledger()
    duplicate = transaction(transaction_id="duplicate")
    document["transactions"] = [duplicate, duplicate]
    with client() as api:
        response = api.put(
            "/v1/portfolio",
            headers={**AUTHORIZATION, "Idempotency-Key": "invalid-ledger"},
            json={"expectedRevision": 0, "ledger": document},
        )
        assert response.status_code == 422


def test_rejects_zero_value_and_timezone_free_transactions() -> None:
    zero_document = ledger()
    zero = transaction(transaction_id="zero")
    zero["quantity"] = 0
    zero_document["transactions"] = [zero]
    timezone_document = ledger()
    timezone_free = transaction(transaction_id="timezone-free")
    timezone_free["date"] = "2025-01-01T00:00:00"
    timezone_document["transactions"] = [timezone_free]

    with client() as api:
        zero_response = api.put(
            "/v1/portfolio",
            headers={**AUTHORIZATION, "Idempotency-Key": "zero-ledger"},
            json={"expectedRevision": 0, "ledger": zero_document},
        )
        timezone_response = api.put(
            "/v1/portfolio",
            headers={**AUTHORIZATION, "Idempotency-Key": "timezone-ledger"},
            json={"expectedRevision": 0, "ledger": timezone_document},
        )
        assert zero_response.status_code == 422
        assert timezone_response.status_code == 422


class FakeMarketDataProvider:
    def __init__(
        self,
        *,
        history_results: list[ProviderHistoryResult] | None = None,
        history_error: MarketDataUnavailable | None = None,
    ) -> None:
        self.request: MarketDataSnapshotRequest | None = None
        self.history_queries: list[ProviderHistoryQuery] = []
        self._history_results = history_results or []
        self._history_error = history_error

    def fetch_snapshot(
        self,
        request: MarketDataSnapshotRequest,
    ) -> MarketDataSnapshotResponse:
        self.request = request
        return MarketDataSnapshotResponse(
            provider="test",
            quotes=[
                MarketQuoteResponse(
                    symbol="AAPL",
                    providerSymbol="AAPL",
                    price=200,
                    currency="USD",
                    dayChangePercent=0.01,
                    marketTime="2026-07-28T00:00:00Z",
                )
            ],
            exchangeRates={"KRW": 1, "USD": 1380},
            indicators=[],
            asOf="2026-07-28T00:00:00Z",
            failedSymbols=[],
        )

    def resolve_history_query(
        self,
        request: MarketDataHistoryRequest,
    ) -> ProviderHistoryQuery:
        asset = request.asset
        if asset.type == "crypto":
            provider_symbol = (
                asset.ticker.upper()
                if asset.ticker.upper().startswith("KRW-")
                else f"KRW-{asset.ticker.upper()}"
            )
            return ProviderHistoryQuery(
                provider="upbit",
                candidate_symbols=(provider_symbol,),
                interval=request.interval,
                range_name=request.range,
                currency="KRW",
                adjusted=False,
            )
        provider_symbols = (
            (f"{asset.ticker.upper()}.KS", f"{asset.ticker.upper()}.KQ")
            if asset.market.upper() == "KR"
            else (asset.ticker.upper(),)
        )
        return ProviderHistoryQuery(
            provider="yfinance",
            candidate_symbols=provider_symbols,
            interval=request.interval,
            range_name=request.range,
            currency=asset.currency.upper(),
            adjusted=True,
        )

    def fetch_history(
        self,
        query: ProviderHistoryQuery,
    ) -> ProviderHistoryResult:
        self.history_queries.append(query)
        if self._history_error is not None:
            raise self._history_error
        if self._history_results:
            return self._history_results.pop(0)
        return ProviderHistoryResult(
            provider=query.provider,
            provider_symbol=query.candidate_symbols[0],
            interval=query.interval,
            range_name=query.range_name,
            currency=query.currency,
            adjusted=query.adjusted,
            candles=[candle()],
        )
