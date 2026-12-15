from datetime import UTC, datetime

from pydantic import ValidationError

from .models import BrokerHolding, BrokerRecord, BrokerRecords, BrokerRecordsUnavailable
from .toss import TossClient, TossUnavailable


def fetch_toss_records(
    client: TossClient | None,
) -> BrokerRecords | BrokerRecordsUnavailable:
    if client is None:
        return BrokerRecordsUnavailable()
    try:
        return _fetch_toss_records(client)
    except (TossUnavailable, ValidationError):
        # Provider errors and validation details can contain private data.
        return BrokerRecordsUnavailable()


def _fetch_toss_records(client: TossClient) -> BrokerRecords:
    account_seq = next(
        (
            row.get("accountSeq")
            for row in client.accounts()
            if row.get("accountType") == "BROKERAGE"
        ),
        None,
    )
    if type(account_seq) is not int:
        raise TossUnavailable("account-unavailable")

    settled = []
    unsettled = cancellations = 0
    for row in client.transactions(account_seq):
        is_settled = row.get("settled")
        is_cancellation = row.get("isCancellation")
        if type(is_settled) is not bool or type(is_cancellation) is not bool:
            raise TossUnavailable("malformed-body")
        if is_cancellation:
            cancellations += 1
        elif not is_settled:
            unsettled += 1
        else:
            settled.append(row)

    holdings = [
        BrokerHolding.model_validate(row) for row in client.holdings(account_seq)
    ]
    symbols = [
        row["symbol"]
        for row in settled
        if row.get("assetClass") == "STOCK"
        and isinstance(row.get("symbol"), str)
        and row["symbol"]
    ]
    stocks = {
        (row["symbol"], row.get("currency")): row
        for row in client.stock_details(symbols)
        if isinstance(row.get("symbol"), str) and isinstance(row.get("currency"), str)
    }
    records = []
    for row in settled:
        symbol = row.get("symbol")
        currency = row.get("currency")
        if not isinstance(symbol, (str, type(None))) or not isinstance(currency, str):
            raise TossUnavailable("malformed-body")
        stock = stocks.get((symbol, currency), {})
        record = {key: row.get(key) for key in BrokerRecord.model_fields}
        record["type"] = row.get("transactionType")
        record["price"] = row.get("filledPrice")
        record["name"] = stock.get("name")
        record["securityType"] = stock.get("securityType")
        records.append(BrokerRecord.model_validate(record))

    return BrokerRecords(
        records=records,
        holdings=holdings,
        fetchedAt=datetime.now(UTC),
        skippedUnsettled=unsettled,
        skippedCancellation=cancellations,
    )
