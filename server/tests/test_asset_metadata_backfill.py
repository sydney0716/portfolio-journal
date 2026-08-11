from __future__ import annotations

from collections.abc import Iterable, Mapping
from typing import Any

from app.asset_metadata_backfill import (
    ProviderAssetMetadata,
    backfill_asset_metadata,
)


def asset(
    ticker: str,
    *,
    name: str | None = None,
    sector: str = "Unknown",
    market: str = "US",
    currency: str = "USD",
    asset_type: str = "stock",
) -> dict[str, str]:
    return {
        "ticker": ticker,
        "name": name or ticker,
        "type": asset_type,
        "market": market,
        "sector": sector,
        "currency": currency,
    }


def transaction(
    asset_document: dict[str, str],
    *,
    transaction_id: str,
) -> dict[str, Any]:
    return {
        "id": transaction_id,
        "asset": asset_document,
        "type": "buy",
        "date": "2026-01-01T00:00:00Z",
        "quantity": 1,
        "price": 100,
        "fees": 0,
        "tax": 0,
        "memo": "",
    }


def journal_entry(asset_document: dict[str, str], *, entry_id: str) -> dict[str, Any]:
    return {
        "id": entry_id,
        "transactionId": None,
        "asset": asset_document,
        "side": "buy",
        "date": "2026-01-01T00:00:00Z",
        "memo": "",
        "investmentRationale": "",
        "postTradeEvaluation": "",
        "tags": [],
        "rating": "moderate",
    }


def ledger(
    *assets: dict[str, str],
    transactions: list[dict[str, Any]] | None = None,
    journal_entries: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    return {
        "ledgerSchemaVersion": 1,
        "calculationPolicyVersion": "portfolio-journal-v1",
        "baseCurrency": "KRW",
        "cashBalances": {"KRW": 1000},
        "cashBalancesAreOpeningBalances": True,
        "assets": list(assets),
        "transactions": transactions or [],
        "journalEntries": journal_entries or [],
    }


def metadata_loader(
    requested: list[str],
    responses: Mapping[str, ProviderAssetMetadata],
):
    def load(symbols: Iterable[str]) -> Mapping[str, ProviderAssetMetadata]:
        requested.extend(symbols)
        return responses

    return load


def test_backfills_name_and_sector_across_asset_snapshots() -> None:
    requested: list[str] = []
    document = ledger(
        asset("AAPL"),
        transactions=[transaction(asset("AAPL"), transaction_id="buy-aapl")],
        journal_entries=[journal_entry(asset("AAPL"), entry_id="journal-aapl")],
    )

    result = backfill_asset_metadata(
        document,
        metadata_loader=metadata_loader(
            requested,
            {
                "AAPL": ProviderAssetMetadata(
                    provider_symbol="AAPL",
                    name="Apple Inc.",
                    sector="Technology",
                    currency="USD",
                    asset_type="stock",
                )
            },
        ),
    )

    assert requested == ["AAPL"]
    assert result.changed_occurrence_counts == {"AAPL": 3}
    assert result.ledger["assets"][0]["name"] == "Apple Inc."
    assert result.ledger["assets"][0]["sector"] == "Technology"
    assert result.ledger["transactions"][0]["asset"]["name"] == "Apple Inc."
    assert result.ledger["journalEntries"][0]["asset"]["sector"] == "Technology"


def test_maps_korean_assets_to_yfinance_ks_and_kq_candidates() -> None:
    requested: list[str] = []
    document = ledger(asset("005930", market="KR", currency="KRW"))

    result = backfill_asset_metadata(
        document,
        metadata_loader=metadata_loader(
            requested,
            {
                "005930.KS": ProviderAssetMetadata(
                    provider_symbol="005930.KS",
                    name="Samsung Electronics Co., Ltd.",
                    sector="Technology",
                    currency="KRW",
                    asset_type="stock",
                )
            },
        ),
    )

    assert requested == ["005930.KS", "005930.KQ"]
    assert result.provider_symbols["005930"] == "005930.KS"
    assert result.ledger["assets"][0]["name"] == "Samsung Electronics Co., Ltd."
    assert result.ledger["assets"][0]["sector"] == "Technology"


def test_uses_etf_sector_fallback_and_corrects_stock_to_etf() -> None:
    requested: list[str] = []
    document = ledger(asset("SCHD", asset_type="stock", sector="Unknown"))

    result = backfill_asset_metadata(
        document,
        metadata_loader=metadata_loader(
            requested,
            {
                "SCHD": ProviderAssetMetadata(
                    provider_symbol="SCHD",
                    name="Schwab U.S. Dividend Equity ETF",
                    sector="Large Value",
                    currency="USD",
                    asset_type="etf",
                )
            },
        ),
    )

    assert requested == ["SCHD"]
    assert result.ledger["assets"][0]["sector"] == "Large Value"
    assert result.ledger["assets"][0]["type"] == "etf"


def test_does_not_overwrite_manual_metadata_by_default() -> None:
    requested: list[str] = []
    document = ledger(
        asset(
            "NVDA",
            name="NVIDIA",
            sector="Semiconductors",
        )
    )

    result = backfill_asset_metadata(
        document,
        metadata_loader=metadata_loader(
            requested,
            {
                "NVDA": ProviderAssetMetadata(
                    provider_symbol="NVDA",
                    name="NVIDIA Corporation",
                    sector="Technology",
                    currency="USD",
                    asset_type="stock",
                )
            },
        ),
    )

    assert "NVDA" not in requested
    assert result.changes == ()
    assert result.ledger["assets"][0]["name"] == "NVIDIA"
    assert result.ledger["assets"][0]["sector"] == "Semiconductors"


def test_backfills_transaction_snapshot_when_catalog_is_already_fixed() -> None:
    requested: list[str] = []
    document = ledger(
        asset("AAPL", name="Apple Inc.", sector="Technology"),
        transactions=[transaction(asset("AAPL"), transaction_id="buy-aapl")],
    )

    result = backfill_asset_metadata(
        document,
        metadata_loader=metadata_loader(
            requested,
            {
                "AAPL": ProviderAssetMetadata(
                    provider_symbol="AAPL",
                    name="Apple Inc.",
                    sector="Technology",
                    currency="USD",
                    asset_type="stock",
                )
            },
        ),
    )

    assert requested == ["AAPL"]
    assert result.ledger["assets"][0]["sector"] == "Technology"
    assert result.ledger["transactions"][0]["asset"]["name"] == "Apple Inc."
    assert result.ledger["transactions"][0]["asset"]["sector"] == "Technology"


def test_can_overwrite_existing_metadata_when_requested() -> None:
    requested: list[str] = []
    document = ledger(
        asset(
            "NVDA",
            name="NVIDIA",
            sector="Semiconductors",
        )
    )

    result = backfill_asset_metadata(
        document,
        metadata_loader=metadata_loader(
            requested,
            {
                "NVDA": ProviderAssetMetadata(
                    provider_symbol="NVDA",
                    name="NVIDIA Corporation",
                    sector="Technology",
                    currency="USD",
                    asset_type="stock",
                )
            },
        ),
        overwrite_existing=True,
    )

    assert "NVDA" in requested
    assert result.ledger["assets"][0]["name"] == "NVIDIA Corporation"
    assert result.ledger["assets"][0]["sector"] == "Technology"
