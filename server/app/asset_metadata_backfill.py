from __future__ import annotations

import argparse
import copy
import sys
from collections.abc import Callable, Iterable, Mapping
from dataclasses import dataclass
from typing import Any

from .config import Settings
from .models import LedgerDocument
from .store import IdempotencyConflict, PostgresPortfolioStore, RevisionConflict
from .symbols import provider_symbols_for

MetadataLoader = Callable[[Iterable[str]], Mapping[str, "ProviderAssetMetadata"]]

_UNKNOWN_VALUES = {"", "unknown"}
_UNKNOWN_SECTORS = {"", "unknown", "other"}
_YFINANCE_SKIPPED_TYPES = {"cash", "crypto"}


@dataclass(frozen=True)
class ProviderAssetMetadata:
    provider_symbol: str
    name: str | None = None
    sector: str | None = None
    industry: str | None = None
    currency: str | None = None
    asset_type: str | None = None

    @property
    def has_fields(self) -> bool:
        return any(
            value
            for value in (
                self.name,
                self.sector,
                self.industry,
                self.currency,
                self.asset_type,
            )
        )


@dataclass(frozen=True)
class AssetMetadataChange:
    ticker: str
    location: str
    field: str
    before: str | None
    after: str


@dataclass(frozen=True)
class LedgerAssetOccurrence:
    ticker: str
    location: str
    asset: dict[str, Any]


@dataclass(frozen=True)
class AssetMetadataBackfillResult:
    ledger: dict[str, Any]
    changes: tuple[AssetMetadataChange, ...]
    missing_tickers: tuple[str, ...]
    provider_symbols: Mapping[str, str]

    @property
    def changed_occurrence_counts(self) -> Mapping[str, int]:
        occurrences = {
            (change.ticker.upper(), change.location) for change in self.changes
        }
        counts: dict[str, int] = {}
        for ticker, _ in occurrences:
            counts[ticker] = counts.get(ticker, 0) + 1
        return counts


def backfill_asset_metadata(
    ledger: Mapping[str, Any],
    *,
    metadata_loader: MetadataLoader | None = None,
    overwrite_existing: bool = False,
    correct_asset_types: bool = False,
) -> AssetMetadataBackfillResult:
    loader = metadata_loader or _load_yfinance_asset_metadata
    output = copy.deepcopy(dict(ledger))
    occurrences = _collect_asset_occurrences(output)

    candidate_symbols: dict[str, tuple[str, ...]] = {}
    requested_symbols: list[str] = []
    for ticker in sorted(occurrences):
        ticker_occurrences = occurrences[ticker]
        if (
            not overwrite_existing
            and not (
                correct_asset_types
                and any(
                    _normalized_text(o.asset.get("type")) == "stock"
                    for o in ticker_occurrences
                )
            )
            and not any(
                _asset_needs_backfill(occurrence.asset)
                for occurrence in ticker_occurrences
            )
        ):
            continue
        provider_asset = next(
            (
                occurrence.asset
                for occurrence in ticker_occurrences
                if _is_yfinance_supported_asset(occurrence.asset)
            ),
            None,
        )
        if provider_asset is None:
            continue
        candidates = provider_symbols_for(
            str(provider_asset.get("ticker", "")), str(provider_asset.get("market", ""))
        )
        if not candidates:
            continue
        candidate_symbols[ticker] = candidates
        requested_symbols.extend(candidates)

    loaded = {
        symbol.upper(): metadata
        for symbol, metadata in loader(_unique(requested_symbols)).items()
        if metadata.has_fields
    }

    metadata_by_ticker: dict[str, ProviderAssetMetadata] = {}
    provider_symbols: dict[str, str] = {}
    missing_tickers: list[str] = []
    for ticker, candidates in candidate_symbols.items():
        metadata = _first_metadata(loaded, candidates)
        if metadata is None:
            missing_tickers.append(ticker)
            continue
        metadata_by_ticker[ticker] = metadata
        provider_symbols[ticker] = metadata.provider_symbol.upper()

    changes: list[AssetMetadataChange] = []

    def apply_to_asset(occurrence: LedgerAssetOccurrence) -> None:
        ticker = occurrence.ticker
        metadata = metadata_by_ticker.get(ticker)
        if metadata is None:
            return

        for field, after in _metadata_fields(metadata).items():
            if not _should_update(occurrence.asset, field, after, overwrite_existing):
                continue
            before = _clean_text(occurrence.asset.get(field))
            if before == after:
                continue
            occurrence.asset[field] = after
            changes.append(
                AssetMetadataChange(
                    ticker=ticker,
                    location=occurrence.location,
                    field=field,
                    before=before,
                    after=after,
                )
            )

    for ticker_occurrences in occurrences.values():
        for occurrence in ticker_occurrences:
            apply_to_asset(occurrence)

    return AssetMetadataBackfillResult(
        ledger=output,
        changes=tuple(changes),
        missing_tickers=tuple(sorted(missing_tickers)),
        provider_symbols=provider_symbols,
    )


def main(argv: list[str] | None = None) -> int:
    parser = _build_parser()
    args = parser.parse_args(argv)
    settings = Settings.from_environment()
    store = PostgresPortfolioStore(settings.database_url)
    store.open()
    try:
        stored = store.get(settings.portfolio_id)
        if stored is None:
            print("Portfolio is not initialized.", file=sys.stderr)
            return 1

        result = backfill_asset_metadata(
            stored.ledger,
            overwrite_existing=args.overwrite_existing,
            correct_asset_types=args.correct_asset_types,
        )
        _print_result(
            result,
            portfolio_id=settings.portfolio_id,
            revision=stored.revision,
        )

        if not result.changes:
            print("No ledger metadata changes are needed.")
            return 0
        if not args.confirm_write:
            print("Dry run only. Re-run with --confirm-write to update the ledger.")
            return 0

        ledger = LedgerDocument.model_validate(result.ledger).model_dump(
            by_alias=True,
            mode="json",
        )
        saved = store.replace(
            owner_id=settings.portfolio_id,
            expected_revision=stored.revision,
            ledger=ledger,
            idempotency_key=f"asset-metadata-yfinance-v1-{stored.revision}",
        )
        print(f"Asset metadata backfill applied. New revision: {saved.revision}")
        return 0
    except RevisionConflict as error:
        print(
            "The portfolio changed while the backfill was running. "
            f"Current revision: {error.current_revision}. Re-run the command.",
            file=sys.stderr,
        )
        return 409
    except IdempotencyConflict:
        print(
            "The yfinance metadata backfill idempotency key was already used "
            "with different content. Re-run after fetching the latest server code.",
            file=sys.stderr,
        )
        return 409
    finally:
        store.close()


def _load_yfinance_asset_metadata(
    symbols: Iterable[str],
) -> Mapping[str, ProviderAssetMetadata]:
    import yfinance
    from yfinance.exceptions import YFException

    requested = _unique(symbol.upper() for symbol in symbols)
    if not requested:
        return {}

    tickers = yfinance.Tickers(" ".join(requested)).tickers
    metadata: dict[str, ProviderAssetMetadata] = {}
    for symbol in requested:
        ticker = tickers.get(symbol)
        if ticker is None:
            continue
        try:
            info = ticker.get_info()
        except (KeyError, TypeError, ValueError, YFException):
            info = None
        if not isinstance(info, dict):
            continue
        item = _metadata_from_yfinance_info(symbol, info)
        if item.has_fields:
            metadata[symbol] = item
    return metadata


def _metadata_from_yfinance_info(
    provider_symbol: str,
    info: Mapping[str, Any],
) -> ProviderAssetMetadata:
    quote_type = _info_text(info, "quoteType", "quote_type")
    asset_type = _asset_type_from_quote_type(quote_type)
    industry = _info_text(info, "industry")
    sector = _info_text(info, "sector")
    if sector is None and asset_type == "stock":
        sector = industry
    if sector is None and asset_type == "etf":
        sector = _info_text(info, "category") or "ETF"
    if sector is None and asset_type == "crypto":
        sector = "Crypto"

    return ProviderAssetMetadata(
        provider_symbol=provider_symbol.upper(),
        name=_info_text(info, "longName", "shortName", "displayName"),
        sector=sector,
        industry=industry,
        currency=_info_text(info, "currency", "financialCurrency"),
        asset_type=asset_type,
    )


def _metadata_fields(metadata: ProviderAssetMetadata) -> Mapping[str, str]:
    fields: dict[str, str] = {}
    if metadata.name:
        fields["name"] = metadata.name
    if metadata.sector:
        fields["sector"] = metadata.sector
    if metadata.currency:
        fields["currency"] = metadata.currency.upper()
    if metadata.asset_type:
        fields["type"] = metadata.asset_type
    return fields


def _collect_asset_occurrences(
    ledger: Mapping[str, Any],
) -> Mapping[str, tuple[LedgerAssetOccurrence, ...]]:
    assets: dict[str, list[LedgerAssetOccurrence]] = {}

    def collect(value: object, location: str) -> None:
        if not isinstance(value, dict):
            return
        raw_ticker = value.get("ticker")
        if not isinstance(raw_ticker, str) or not raw_ticker.strip():
            return
        ticker = raw_ticker.strip().upper()
        assets.setdefault(ticker, []).append(
            LedgerAssetOccurrence(
                ticker=ticker,
                location=location,
                asset=value,
            )
        )

    for index, asset in enumerate(_required_list(ledger, "assets")):
        collect(asset, f"assets[{index}]")
    for transaction in _required_list(ledger, "transactions"):
        if not isinstance(transaction, dict):
            continue
        transaction_id = str(transaction.get("id", "?"))
        collect(transaction.get("asset"), f"transactions[{transaction_id}].asset")
        collect(
            transaction.get("linkedAsset"),
            f"transactions[{transaction_id}].linkedAsset",
        )
    for entry in _required_list(ledger, "journalEntries"):
        if not isinstance(entry, dict):
            continue
        entry_id = str(entry.get("id", "?"))
        collect(entry.get("asset"), f"journalEntries[{entry_id}].asset")
    return {ticker: tuple(items) for ticker, items in assets.items()}


def _asset_needs_backfill(asset: Mapping[str, Any]) -> bool:
    return (
        _needs_name_backfill(asset)
        or _needs_sector_backfill(asset)
        or _normalized_text(asset.get("currency")) in _UNKNOWN_VALUES
        or _normalized_text(asset.get("type")) in {"", "other"}
    )


def _needs_name_backfill(asset: Mapping[str, Any]) -> bool:
    current = _normalized_text(asset.get("name"))
    ticker = _normalized_text(asset.get("ticker"))
    return current in _UNKNOWN_VALUES or (bool(ticker) and current == ticker)


def _needs_sector_backfill(asset: Mapping[str, Any]) -> bool:
    return _normalized_text(asset.get("sector")) in _UNKNOWN_SECTORS


def _is_yfinance_supported_asset(asset: Mapping[str, Any]) -> bool:
    asset_type = _normalized_text(asset.get("type"))
    if asset_type in _YFINANCE_SKIPPED_TYPES:
        return False
    market = _normalized_text(asset.get("market"))
    return market not in {"cash", "crypto"}


def _first_metadata(
    loaded: Mapping[str, ProviderAssetMetadata],
    candidates: Iterable[str],
) -> ProviderAssetMetadata | None:
    for candidate in candidates:
        metadata = loaded.get(candidate.upper())
        if metadata is not None:
            return metadata
    return None


def _should_update(
    asset: Mapping[str, Any],
    field: str,
    after: str,
    overwrite_existing: bool,
) -> bool:
    if overwrite_existing:
        return _clean_text(asset.get(field)) != after
    if field == "name":
        return _needs_name_backfill(asset)
    if field == "sector":
        return _needs_sector_backfill(asset)
    if field == "currency":
        return _normalized_text(asset.get(field)) in _UNKNOWN_VALUES
    if field == "type":
        current = _normalized_text(asset.get(field))
        return current in {"", "other"} or (current == "stock" and after == "etf")
    return False


def _asset_type_from_quote_type(quote_type: str | None) -> str | None:
    normalized = _normalized_text(quote_type)
    if normalized in {"equity", "stock"}:
        return "stock"
    if normalized in {"etf"}:
        return "etf"
    if normalized in {"cryptocurrency", "crypto"}:
        return "crypto"
    if normalized in {"mutualfund", "fund"}:
        return "etf"
    return None


def _required_list(ledger: Mapping[str, Any], key: str) -> list[Any]:
    value = ledger.get(key)
    if not isinstance(value, list):
        raise TypeError(f'Ledger field "{key}" must be a list.')
    return value


def _info_text(info: Mapping[str, Any], *keys: str) -> str | None:
    for key in keys:
        value = _clean_text(info.get(key))
        if value is not None:
            return value
    return None


def _clean_text(value: object) -> str | None:
    if value is None:
        return None
    text = str(value).strip()
    if not text or text.lower() in {"none", "null", "nan"}:
        return None
    return text


def _normalized_text(value: object) -> str:
    text = _clean_text(value)
    return "" if text is None else text.casefold()


def _unique(values: Iterable[str]) -> list[str]:
    return list(dict.fromkeys(value for value in values if value))


def _print_result(
    result: AssetMetadataBackfillResult,
    *,
    portfolio_id: str,
    revision: int,
) -> None:
    print(f"Ledger source: PostgreSQL portfolio {portfolio_id} revision {revision}")
    print("Metadata provider: yfinance")
    if result.provider_symbols:
        print(f"Matched tickers: {len(result.provider_symbols)}")
    print(f"Changed fields: {len(result.changes)}")
    counts = result.changed_occurrence_counts
    for ticker in sorted(counts):
        provider_symbol = result.provider_symbols.get(ticker, "?")
        print(f"  {ticker}: {counts[ticker]} ledger records via {provider_symbol}")
    if result.missing_tickers:
        print(f"Missing yfinance metadata: {', '.join(result.missing_tickers)}")


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Backfill Portfolio Journal asset names, sectors, currencies, "
            "and ETF types from yfinance."
        )
    )
    parser.add_argument(
        "--confirm-write",
        action="store_true",
        help="Write the updated ledger to PostgreSQL. Without this, dry-run only.",
    )
    parser.add_argument(
        "--correct-asset-types",
        action="store_true",
        help="Also inspect otherwise complete stock records for ETF corrections.",
    )
    parser.add_argument(
        "--overwrite-existing",
        action="store_true",
        help=(
            "Replace existing metadata too. Default only fills Unknown, empty, "
            "Other, ticker-only names, and stock->ETF corrections."
        ),
    )
    return parser


if __name__ == "__main__":
    raise SystemExit(main())
