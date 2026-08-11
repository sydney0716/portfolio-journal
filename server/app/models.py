from __future__ import annotations

import math
from datetime import UTC, datetime
from typing import Any, Literal

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    field_validator,
    model_serializer,
    model_validator,
)

AssetTypeName = Literal["stock", "etf", "crypto", "cash", "other"]
MarketAssetTypeName = Literal["stock", "etf", "other"]
MarketHistoryAssetTypeName = Literal["stock", "etf", "crypto"]
MarketHistoryRangeName = Literal["1M", "3M", "6M", "1Y"]
MarketHistoryIntervalName = Literal["1d"]
MarketHistoryFreshnessStatusName = Literal["fresh", "cached", "stale"]
TransactionTypeName = Literal[
    "buy",
    "sell",
    "dividend",
    "deposit",
    "withdrawal",
    "fee",
    "tax",
    "interest",
    "exchange",
]


def _reject_non_finite(value: Any) -> None:
    if isinstance(value, float) and not math.isfinite(value):
        raise ValueError("Ledger numbers must be finite.")
    if isinstance(value, dict):
        for child in value.values():
            _reject_non_finite(child)
    elif isinstance(value, list):
        for child in value:
            _reject_non_finite(child)


class AssetDocument(BaseModel):
    model_config = ConfigDict(extra="forbid")

    ticker: str = Field(min_length=1, max_length=64)
    name: str = Field(max_length=200)
    type: AssetTypeName
    market: str = Field(min_length=1, max_length=32)
    sector: str = Field(max_length=100)
    currency: str = Field(min_length=3, max_length=8)


class TransactionDocument(BaseModel):
    model_config = ConfigDict(
        populate_by_name=True,
        extra="forbid",
    )

    id: str = Field(min_length=1, max_length=200)
    asset: AssetDocument
    type: TransactionTypeName
    date: datetime
    quantity: float = Field(gt=0)
    price: float = Field(gt=0)
    fees: float = Field(ge=0)
    tax: float = Field(ge=0)
    memo: str = Field(max_length=10_000)
    linked_asset: AssetDocument | None = Field(
        default=None,
        alias="linkedAsset",
    )

    @field_validator("date")
    @classmethod
    def require_utc_offset(cls, value: datetime) -> datetime:
        if value.utcoffset() is None:
            raise ValueError("Transaction date must include a UTC offset.")
        return value


class JournalEntryDocument(BaseModel):
    model_config = ConfigDict(populate_by_name=True, extra="forbid")

    id: str = Field(min_length=1, max_length=200)
    transaction_id: str | None = Field(
        default=None,
        alias="transactionId",
        max_length=200,
    )
    asset: AssetDocument
    side: TransactionTypeName
    date: datetime
    memo: str = Field(max_length=10_000)
    investment_rationale: str = Field(
        alias="investmentRationale",
        max_length=20_000,
    )
    post_trade_evaluation: str = Field(
        alias="postTradeEvaluation",
        max_length=20_000,
    )
    tags: list[str] = Field(max_length=100)
    rating: Literal["good", "moderate", "bad"]

    @field_validator("date")
    @classmethod
    def require_utc_offset(cls, value: datetime) -> datetime:
        if value.utcoffset() is None:
            raise ValueError("Journal date must include a UTC offset.")
        return value


class AssetProfileDocument(BaseModel):
    model_config = ConfigDict(
        alias_generator=lambda name: {
            "profile_schema_version": "profileSchemaVersion",
            "asset_ticker": "assetTicker",
            "name_override": "nameOverride",
            "sector_override": "sectorOverride",
            "created_at": "createdAt",
            "updated_at": "updatedAt",
        }.get(name, name),
        populate_by_name=True,
        extra="forbid",
    )

    id: str = Field(min_length=1, max_length=200)
    profile_schema_version: Literal[1]
    asset_ticker: str = Field(min_length=1, max_length=64)
    name_override: str | None = Field(default=None, max_length=200)
    sector_override: str | None = Field(default=None, max_length=100)
    memo: str = Field(max_length=20_000)
    created_at: datetime
    updated_at: datetime
    revision: int = Field(ge=1)

    @field_validator("id", "asset_ticker")
    @classmethod
    def require_trimmed_identity(cls, value: str) -> str:
        if not value.strip() or value != value.strip():
            raise ValueError("Asset profile identity fields must be trimmed.")
        return value

    @field_validator("name_override", "sector_override")
    @classmethod
    def require_non_empty_override(cls, value: str | None) -> str | None:
        if value is None:
            return None
        if not value.strip() or value != value.strip():
            raise ValueError("Asset profile overrides must be non-empty and trimmed.")
        return value

    @field_validator("created_at", "updated_at")
    @classmethod
    def require_utc_timestamp(cls, value: datetime) -> datetime:
        if value.utcoffset() is None or value.utcoffset().total_seconds() != 0:
            raise ValueError("Asset profile timestamps must be UTC.")
        return value.astimezone(UTC)

    @model_validator(mode="after")
    def validate_timestamps(self) -> AssetProfileDocument:
        if self.updated_at < self.created_at:
            raise ValueError("Asset profile updatedAt cannot precede createdAt.")
        return self


class LedgerDocument(BaseModel):
    model_config = ConfigDict(
        alias_generator=lambda name: {
            "ledger_schema_version": "ledgerSchemaVersion",
            "calculation_policy_version": "calculationPolicyVersion",
            "base_currency": "baseCurrency",
            "cash_balances": "cashBalances",
            "cash_balances_are_opening_balances": ("cashBalancesAreOpeningBalances"),
            "asset_profiles": "assetProfiles",
            "journal_entries": "journalEntries",
        }.get(name, name),
        populate_by_name=True,
        extra="forbid",
    )

    ledger_schema_version: Literal[1, 2]
    calculation_policy_version: str = Field(min_length=1, max_length=100)
    base_currency: Literal["KRW"]
    cash_balances: dict[str, float]
    cash_balances_are_opening_balances: Literal[True]
    assets: list[AssetDocument]
    transactions: list[TransactionDocument]
    journal_entries: list[JournalEntryDocument]
    asset_profiles: list[AssetProfileDocument] | None = None

    @model_serializer(mode="wrap")
    def serialize_ledger(self, handler: Any) -> dict[str, Any]:
        document = handler(self)
        if self.ledger_schema_version == 1:
            document.pop("assetProfiles", None)
            document.pop("asset_profiles", None)
        return document

    @model_validator(mode="after")
    def validate_ledger(self) -> LedgerDocument:
        _reject_non_finite(self.model_dump())
        if self.ledger_schema_version == 1:
            if "asset_profiles" in self.model_fields_set:
                raise ValueError("Ledger schema v1 cannot contain assetProfiles.")
        elif self.asset_profiles is None:
            raise ValueError("Ledger schema v2 requires assetProfiles.")

        transaction_ids: set[str] = set()
        for transaction in self.transactions:
            transaction_id = transaction.id
            if transaction_id in transaction_ids:
                raise ValueError("Transaction IDs must be unique.")
            transaction_ids.add(transaction_id)
        journal_ids: set[str] = set()
        for entry in self.journal_entries:
            entry_id = entry.id
            if entry_id in journal_ids:
                raise ValueError("Journal entry IDs must be unique.")
            journal_ids.add(entry_id)
        if not self.cash_balances:
            raise ValueError("Opening cash balances cannot be empty.")

        asset_tickers = {asset.ticker for asset in self.assets}
        profile_ids: set[str] = set()
        profile_tickers: set[str] = set()
        for profile in self.asset_profiles or []:
            if profile.id in profile_ids:
                raise ValueError("Asset profile IDs must be unique.")
            profile_ids.add(profile.id)
            normalized_ticker = profile.asset_ticker.upper()
            if normalized_ticker in profile_tickers:
                raise ValueError("Asset profile tickers must be unique.")
            profile_tickers.add(normalized_ticker)
            if profile.asset_ticker not in asset_tickers:
                raise ValueError(
                    "Asset profiles must reference an exact ticker in assets."
                )
        return self


class PortfolioWriteRequest(BaseModel):
    model_config = ConfigDict(populate_by_name=True, extra="forbid")

    expected_revision: int = Field(alias="expectedRevision", ge=0)
    ledger: LedgerDocument


class PortfolioStateResponse(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    server_id: str = Field(alias="serverId")
    portfolio_id: str = Field(alias="portfolioId")
    revision: int
    updated_at: datetime = Field(alias="updatedAt")
    ledger: LedgerDocument


class MarketAssetRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    ticker: str = Field(min_length=1, max_length=64)
    type: MarketAssetTypeName
    market: str = Field(min_length=1, max_length=32)
    currency: str = Field(min_length=3, max_length=8)


class MarketDataSnapshotRequest(BaseModel):
    model_config = ConfigDict(populate_by_name=True, extra="forbid")

    assets: list[MarketAssetRequest] = Field(max_length=200)
    include_exchange_rates: bool = Field(
        default=True,
        alias="includeExchangeRates",
    )
    include_indices: bool = Field(default=True, alias="includeIndices")


class MarketQuoteResponse(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    symbol: str
    provider_symbol: str = Field(alias="providerSymbol")
    price: float = Field(gt=0)
    currency: str
    day_change_percent: float | None = Field(alias="dayChangePercent")
    market_time: datetime = Field(alias="marketTime")


class MarketIndicatorResponse(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    id: str
    label: str
    value: float = Field(gt=0)
    day_change_percent: float = Field(alias="dayChangePercent")
    type: Literal["equityIndex", "exchangeRate"]
    source: str
    as_of: datetime = Field(alias="asOf")


class MarketDataSnapshotResponse(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    provider: str
    quotes: list[MarketQuoteResponse]
    exchange_rates: dict[str, float] = Field(alias="exchangeRates")
    indicators: list[MarketIndicatorResponse]
    as_of: datetime = Field(alias="asOf")
    failed_symbols: list[str] = Field(alias="failedSymbols")


class MarketHistoryAssetRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    ticker: str = Field(min_length=1, max_length=64)
    type: MarketHistoryAssetTypeName
    market: str = Field(min_length=1, max_length=32)
    currency: str = Field(min_length=3, max_length=8)


class MarketDataHistoryRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    asset: MarketHistoryAssetRequest
    range: MarketHistoryRangeName
    interval: MarketHistoryIntervalName


class DailyMarketCandleResponse(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    time: datetime
    open: float = Field(gt=0)
    high: float = Field(gt=0)
    low: float = Field(gt=0)
    close: float = Field(gt=0)
    volume: float = Field(ge=0)


class MarketHistoryFreshnessResponse(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    status: MarketHistoryFreshnessStatusName
    as_of: datetime = Field(alias="asOf")
    message: str | None = None


class MarketDataHistoryResponse(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    provider: str
    provider_symbol: str = Field(alias="providerSymbol")
    interval: MarketHistoryIntervalName
    range: MarketHistoryRangeName
    currency: str
    adjusted: bool
    as_of: datetime = Field(alias="asOf")
    freshness: MarketHistoryFreshnessResponse
    candles: list[DailyMarketCandleResponse]
    failed_symbols: list[str] = Field(alias="failedSymbols")
