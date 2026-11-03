from datetime import UTC, datetime
from types import SimpleNamespace
from zoneinfo import ZoneInfo

import pytest
from test_asset_metadata_backfill import asset, ledger

from app.asset_metadata_backfill import ProviderAssetMetadata, backfill_asset_metadata
from app.market_data import (
    YFinanceMarketDataProvider,
    _daily_candle_time,
    _load_yfinance_quotes,
)
from app.models import MarketDataSnapshotRequest
from app.symbols import provider_symbols_for


@pytest.mark.parametrize("zone", ["Asia/Seoul", "America/New_York", "UTC"])
def test_daily_candles_encode_exchange_session_date(zone):
    result = _daily_candle_time(datetime(2026, 8, 7, tzinfo=ZoneInfo(zone)))
    assert result == datetime(2026, 8, 7, tzinfo=UTC)


@pytest.mark.parametrize(
    "ticker,market,expected",
    [
        (" aapl ", "US", ("AAPL",)),
        ("005930", "kr", ("005930.KS", "005930.KQ")),
        ("005930.kq", "KR", ("005930.KQ",)),
        (" ", "US", ()),
    ],
)
def test_shared_symbol_mapping(ticker, market, expected):
    assert provider_symbols_for(ticker, market) == expected


@pytest.mark.parametrize("timestamp", [None, 1786147200])
def test_quote_observation_is_not_fetch_time(monkeypatch, timestamp):
    ticker = SimpleNamespace(
        fast_info={"last_price": 200, "previous_close": 190, "currency": "USD"},
        history_metadata={"regularMarketTime": timestamp},
    )
    monkeypatch.setattr(
        "app.market_data.yfinance.Tickers",
        lambda _: SimpleNamespace(tickers={"AAPL": ticker}),
    )
    loaded = _load_yfinance_quotes(["AAPL"])["AAPL"]
    assert loaded.fetched_at is not None
    assert loaded.market_time == (
        datetime.fromtimestamp(timestamp, tz=UTC) if timestamp else None
    )
    provider = YFinanceMarketDataProvider(
        index_symbols=[], quote_loader=lambda _: {"AAPL": loaded}
    )
    result = provider.fetch_snapshot(
        MarketDataSnapshotRequest.model_validate(
            {
                "assets": [
                    {
                        "ticker": "AAPL",
                        "type": "stock",
                        "market": "US",
                        "currency": "USD",
                    }
                ],
                "includeExchangeRates": False,
                "includeIndices": False,
            }
        )
    )
    assert result.quotes[0].market_time == loaded.market_time
    assert result.as_of == loaded.market_time
    assert result.fetched_at is not None


def test_complete_stock_etf_correction_requires_focused_option():
    document = ledger(asset("ETF", name="Complete Fund", sector="Complete Sector"))
    calls = []

    def loader(symbols):
        calls.extend(symbols)
        return {"ETF": ProviderAssetMetadata(provider_symbol="ETF", asset_type="etf")}

    assert not backfill_asset_metadata(document, metadata_loader=loader).changes
    assert calls == []
    result = backfill_asset_metadata(
        document, metadata_loader=loader, correct_asset_types=True
    )
    assert result.ledger["assets"][0]["type"] == "etf"
    assert document["assets"][0]["type"] == "stock"
