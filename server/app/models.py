from __future__ import annotations

import math
import re
from datetime import UTC, date, datetime
from typing import Any, Literal

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    FiniteFloat,
    field_validator,
    model_serializer,
    model_validator,
)

AssetTypeName = Literal["stock", "etf", "crypto", "cash", "other"]
MarketAssetTypeName = Literal["stock", "etf", "crypto", "other"]
MarketHistoryAssetTypeName = Literal["stock", "etf", "crypto", "indicator"]
MarketHistoryRangeName = Literal["1M", "3M", "6M", "1Y", "3Y", "5Y", "ALL"]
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


BrokerName = Literal["toss", "kis"]


class BrokerRecordsRequest(BaseModel):
    brokers: set[BrokerName] = Field(min_length=1)


class BrokerRecord(BaseModel):
    type: str = Field(min_length=1)
    marketCountry: str | None
    currency: str = Field(min_length=1)
    symbol: str | None
    name: str | None
    assetClass: str | None
    securityType: str | None
    quantity: FiniteFloat | None
    price: FiniteFloat | None
    amount: FiniteFloat | None
    commission: FiniteFloat | None
    tax: FiniteFloat | None
    netAmount: FiniteFloat | None
    exchangeRate: FiniteFloat | None
    settlementDate: date | None
    transactionTime: str | None
    filledAt: datetime | None = None
    id: str | None = None
    memo: str | None = None


class BrokerHolding(BaseModel):
    symbol: str
    name: str
    marketCountry: str
    currency: str
    quantity: FiniteFloat


class BrokerRecords(BaseModel):
    broker: BrokerName = "toss"
    records: list[BrokerRecord]
    holdings: list[BrokerHolding]
    fetchedAt: datetime
    skippedUnsettled: int
    skippedCancellation: int
    skippedStockDividend: int = 0
    tradeDatesAvailable: bool | None = None


class BrokerRecordsUnavailable(BaseModel):
    broker: BrokerName = "toss"
    error: Literal["unavailable", "not-configured"] = "unavailable"


def _reject_non_finite(value: Any) -> None:
    if isinstance(value, float) and not math.isfinite(value):
        raise ValueError("Ledger numbers must be finite.")
    if isinstance(value, dict):
        for child in value.values():
            _reject_non_finite(child)
    elif isinstance(value, list):
        for child in value:
            _reject_non_finite(child)


def _trimmed_identity(value: str) -> str:
    if not value.strip() or value != value.strip():
        raise ValueError("Identity fields must be nonempty and trimmed.")
    return value


def _date_input(value: Any) -> Any:
    if not isinstance(value, (str, datetime)):
        raise ValueError("Dates must be ISO timestamps with a UTC offset.")  # noqa: TRY004 -- Pydantic requires ValueError for validation.
    return value


class AssetDocument(BaseModel):
    model_config = ConfigDict(extra="forbid")

    ticker: str = Field(min_length=1, max_length=64)
    name: str = Field(max_length=200)
    type: AssetTypeName
    market: str = Field(min_length=1, max_length=32)
    sector: str = Field(max_length=100)
    currency: Literal["KRW", "USD"]

    _identity = field_validator("ticker", "market")(_trimmed_identity)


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
    price: float = Field(ge=0)
    fees: float = Field(ge=0)
    tax: float = Field(ge=0)
    memo: str = Field(max_length=10_000)
    linked_asset: AssetDocument | None = Field(
        default=None,
        alias="linkedAsset",
    )

    _identity = field_validator("id")(_trimmed_identity)
    _date_type = field_validator("date", mode="before")(_date_input)

    @model_validator(mode="after")
    def require_positive_price_except_buy(self) -> TransactionDocument:
        if self.price == 0 and self.type != "buy":
            raise ValueError("Only buys may have a zero price.")
        return self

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

    _identity = field_validator("id")(_trimmed_identity)
    _date_type = field_validator("date", mode="before")(_date_input)

    @field_validator("transaction_id")
    @classmethod
    def require_transaction_identity(cls, value: str | None) -> str | None:
        return _trimmed_identity(value) if value is not None else None

    @field_validator("date")
    @classmethod
    def require_utc_offset(cls, value: datetime) -> datetime:
        if value.utcoffset() is None:
            raise ValueError("Journal date must include a UTC offset.")
        return value


class NoteDocument(BaseModel):
    model_config = ConfigDict(extra="forbid")

    id: str = Field(min_length=1, max_length=200)
    asset: AssetDocument | None = None
    date: datetime
    title: str = Field(min_length=1, max_length=200)
    body: str = Field(max_length=20_000)
    tags: list[str] = Field(max_length=100)

    _identity = field_validator("id")(_trimmed_identity)

    @field_validator("date", mode="before")
    @classmethod
    def require_offset_timestamp(cls, value: Any) -> Any:
        if not (
            isinstance(value, datetime)
            or (
                isinstance(value, str)
                and re.fullmatch(
                    r"[0-9]{4}-[0-9]{2}-[0-9]{2}[Tt ][0-9]{2}:[0-9]{2}:[0-9]{2}"
                    r"(?:\.[0-9]+)?(?:[Zz]|[+-][0-9]{2}:[0-9]{2})",
                    value,
                )
            )
        ):
            raise ValueError("Note date requires an ISO timestamp with a UTC offset.")
        return value

    @field_validator("date")
    @classmethod
    def require_utc_offset(cls, value: datetime) -> datetime:
        if value.utcoffset() is None:
            raise ValueError("Note date must include a UTC offset.")
        try:
            value.astimezone(UTC)
        except OverflowError as error:
            raise ValueError("Note date is out of range in UTC.") from error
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
    revision: int = Field(ge=1, strict=True)

    @model_validator(mode="before")
    @classmethod
    def require_profile_schema_type(cls, value: Any) -> Any:
        if isinstance(value, dict):
            version = value.get(
                "profileSchemaVersion", value.get("profile_schema_version")
            )
            if type(version) is not int:
                raise ValueError("Profile schema version must be an integer.")
        return value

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

    _date_type = field_validator("created_at", "updated_at", mode="before")(_date_input)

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

    ledger_schema_version: Literal[1, 2, 3]
    calculation_policy_version: Literal["financial-calculation-policy-v3"]
    base_currency: Literal["KRW"]
    cash_balances: dict[str, float]
    cash_balances_are_opening_balances: Literal[True]
    assets: list[AssetDocument]
    transactions: list[TransactionDocument]
    journal_entries: list[JournalEntryDocument]
    asset_profiles: list[AssetProfileDocument] | None = None
    notes: list[NoteDocument] = Field(default_factory=list)

    @model_validator(mode="before")
    @classmethod
    def require_canonical_types(cls, value: Any) -> Any:
        if not isinstance(value, dict):
            raise ValueError("Ledger must be an object.")  # noqa: TRY004 -- validation error
        opening = value.get(
            "cashBalancesAreOpeningBalances",
            value.get("cash_balances_are_opening_balances"),
        )
        if opening is not True:
            raise ValueError("Cash balances must be marked as opening balances.")
        version = value.get("ledgerSchemaVersion", value.get("ledger_schema_version"))
        if type(version) is not int:
            raise ValueError("Ledger schema version must be an integer.")
        balances = value.get("cashBalances", value.get("cash_balances"))
        if isinstance(balances, dict):
            for amount in balances.values():
                if type(amount) not in (int, float):
                    raise ValueError("Cash balances must be numbers.")
        for transaction in (
            value.get("transactions")
            if isinstance(value.get("transactions"), list)
            else []
        ):
            if isinstance(transaction, dict):
                for key in ("quantity", "price", "fees", "tax"):
                    if type(transaction.get(key)) not in (int, float):
                        raise ValueError("Transaction amounts must be numbers.")
        return value

    @model_serializer(mode="wrap")
    def serialize_ledger(self, handler: Any) -> dict[str, Any]:
        document = handler(self)
        if self.ledger_schema_version == 1:
            document.pop("assetProfiles", None)
            document.pop("asset_profiles", None)
        if self.ledger_schema_version < 3:
            document.pop("notes", None)
        return document

    @model_validator(mode="after")
    def validate_ledger(self) -> LedgerDocument:
        _reject_non_finite(self.model_dump())
        if self.ledger_schema_version == 1:
            if "asset_profiles" in self.model_fields_set:
                raise ValueError("Ledger schema v1 cannot contain assetProfiles.")
        elif self.asset_profiles is None:
            raise ValueError("Ledger schema v2 and later require assetProfiles.")
        if (self.ledger_schema_version == 3) != ("notes" in self.model_fields_set):
            raise ValueError("Only ledger schema v3 requires and permits notes.")

        if set(self.cash_balances) - {"KRW", "USD"}:
            raise ValueError("Only KRW and USD opening cash balances are supported.")
        catalog: dict[str, AssetDocument] = {}
        normalized_tickers: set[str] = set()
        for asset in self.assets:
            if asset.ticker.upper() in normalized_tickers:
                raise ValueError("Asset tickers must be unique.")
            normalized_tickers.add(asset.ticker.upper())
            catalog[asset.ticker] = asset

        def canonical_asset(asset: AssetDocument) -> AssetDocument:
            canonical = catalog.get(asset.ticker)
            if canonical is None:
                raise ValueError("Embedded assets must reference the catalog.")
            if any(
                getattr(asset, key) != getattr(canonical, key)
                for key in ("type", "market", "currency")
            ):
                raise ValueError("Embedded asset identity must match the catalog.")
            return canonical.model_copy()

        transaction_ids: set[str] = set()
        for transaction in self.transactions:
            transaction_id = transaction.id
            if transaction_id in transaction_ids:
                raise ValueError("Transaction IDs must be unique.")
            transaction_ids.add(transaction_id)
            transaction.asset = canonical_asset(transaction.asset)
            if transaction.linked_asset is not None:
                transaction.linked_asset = canonical_asset(transaction.linked_asset)
            if transaction.type == "exchange":
                if (
                    transaction.asset.type != "cash"
                    or transaction.linked_asset is None
                    or transaction.linked_asset.type != "cash"
                    or transaction.asset.currency == transaction.linked_asset.currency
                ):
                    raise ValueError("Exchanges require two distinct cash currencies.")
            elif transaction.linked_asset is not None:
                raise ValueError("Only exchanges may contain linkedAsset.")
            if transaction.type not in {"buy", "sell", "dividend", "exchange"} and (
                transaction.fees or transaction.tax
            ):
                raise ValueError(
                    "Cash-only transactions cannot contain linked fees or tax."
                )
        transactions_by_id = {
            transaction.id: transaction for transaction in self.transactions
        }
        journal_ids: set[str] = set()
        for entry in self.journal_entries:
            entry_id = entry.id
            if entry_id in journal_ids:
                raise ValueError("Journal entry IDs must be unique.")
            journal_ids.add(entry_id)
            entry.asset = canonical_asset(entry.asset)
            if entry.transaction_id is not None:
                linked = transactions_by_id.get(entry.transaction_id)
                if (
                    linked is None
                    or linked.asset.ticker != entry.asset.ticker
                    or linked.type != entry.side
                ):
                    raise ValueError(
                        "Journal transaction link must match asset and side."
                    )
        note_ids: set[str] = set()
        for note in self.notes:
            if note.id in note_ids:
                raise ValueError("Note IDs must be unique.")
            note_ids.add(note.id)
            if note.asset is not None:
                note.asset = canonical_asset(note.asset)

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

    expected_revision: int = Field(alias="expectedRevision", ge=0, strict=True)
    ledger: LedgerDocument


class PortfolioStateResponse(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    server_id: str = Field(alias="serverId")
    portfolio_id: str = Field(alias="portfolioId")
    revision: int
    updated_at: datetime = Field(alias="updatedAt")
    ledger: LedgerDocument


class SymbolSearchRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    query: str = Field(min_length=1, max_length=50)


class SymbolSearchResult(AssetDocument):
    type: Literal["stock", "etf"]
    market: Literal["US", "KR"]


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
    market_time: datetime | None = Field(alias="marketTime")
    fetched_at: datetime | None = Field(default=None, alias="fetchedAt")
    source: Literal["toss", "yfinance", "upbit"] | None = Field(
        default=None, exclude_if=lambda source: source is None
    )


class MarketIndicatorResponse(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    id: str
    label: str
    value: float = Field(gt=0)
    day_change_percent: float = Field(alias="dayChangePercent")
    type: Literal["equityIndex", "exchangeRate"]
    source: str
    as_of: datetime | None = Field(alias="asOf")
    fetched_at: datetime | None = Field(default=None, alias="fetchedAt")


class MarketDataSnapshotResponse(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    provider: str
    quotes: list[MarketQuoteResponse]
    exchange_rates: dict[str, float] = Field(alias="exchangeRates")
    indicators: list[MarketIndicatorResponse]
    as_of: datetime | None = Field(alias="asOf")
    fetched_at: datetime | None = Field(default=None, alias="fetchedAt")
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


class MarketCloseAssetRequest(MarketHistoryAssetRequest):
    type: Literal["stock", "etf"]
    market: Literal["US", "KR"]

    _ticker = field_validator("ticker")(_trimmed_identity)


class MarketDataClosesRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    assets: list[MarketCloseAssetRequest] = Field(max_length=100)
    start: date

    @field_validator("start", mode="before")
    @classmethod
    def _start_date(cls, value: Any) -> Any:
        if type(value) is date or (
            isinstance(value, str)
            and re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", value)
        ):
            return value
        raise ValueError("Start must be a calendar date (YYYY-MM-DD).")


class DailyMarketCloseResponse(BaseModel):
    date: date
    close: FiniteFloat = Field(gt=0)


class MarketCloseSeriesResponse(MarketCloseAssetRequest):
    closes: list[DailyMarketCloseResponse]


class MarketDataClosesResponse(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    series: list[MarketCloseSeriesResponse]
    failed_symbols: list[str] = Field(alias="failedSymbols")


class MarketMapRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    market: str


class MarketMapTile(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    ticker: str
    name: str
    market_cap: float = Field(alias="marketCap")
    price: float
    change_percent: float = Field(alias="changePercent")
    currency: str
    source: Literal["toss"] | None = Field(
        default=None, exclude_if=lambda source: source is None
    )


class MarketMapSector(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    name: str
    market_cap: float = Field(alias="marketCap")
    tiles: list[MarketMapTile]


class MarketMapResponse(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    market: str
    as_of: datetime = Field(alias="asOf")
    is_open: bool = Field(alias="isOpen")
    sectors: list[MarketMapSector]
