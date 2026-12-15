import re
from bisect import bisect_right
from collections import defaultdict
from dataclasses import dataclass
from datetime import UTC, date, datetime, time, timedelta
from decimal import Decimal, DecimalException
from fractions import Fraction
from typing import Any, Literal

import psycopg
from psycopg_pool import PoolTimeout
from pydantic import ValidationError

from .kis import KST, KisClient, KisUnavailable
from .models import BrokerHolding, BrokerRecord, BrokerRecords, BrokerRecordsUnavailable
from .toss import TossClient, TossUnavailable

_TOSS_NAMES_BY_ISIN = {"US9314271084": "Walgreens Boots Alliance"}


def fetch_toss_records(
    client: TossClient | None,
) -> BrokerRecords | BrokerRecordsUnavailable:
    if client is None:
        return BrokerRecordsUnavailable(error="not-configured")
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
        if (
            row.get("assetClass") == "STOCK"
            or (
                row.get("assetClass") is None
                and row.get("transactionType") == "SECURITIES_TRANSFER_IN"
            )
        )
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
        isin = row.get("isinCode")
        if (
            not symbol
            and row.get("assetClass") == "STOCK"
            and isinstance(isin, str)
            and re.fullmatch(r"[A-Z]{2}[A-Z0-9]{9}[0-9]", isin)
        ):
            record["symbol"] = isin
            record["name"] = _TOSS_NAMES_BY_ISIN.get(isin, isin)
        records.append(BrokerRecord.model_validate(record))

    return BrokerRecords(
        records=records,
        holdings=holdings,
        fetchedAt=datetime.now(UTC),
        skippedUnsettled=unsettled,
        skippedCancellation=cancellations,
    )


def fetch_kis_records(
    client: KisClient | None, toss: TossClient | None
) -> BrokerRecords | BrokerRecordsUnavailable:
    if client is None:
        return BrokerRecordsUnavailable(broker="kis", error="not-configured")
    try:
        return _fetch_kis_records(client, toss)
    except (
        KisUnavailable,
        ValidationError,
        DecimalException,
        psycopg.Error,
        PoolTimeout,
    ):
        return BrokerRecordsUnavailable(broker="kis")


@dataclass(frozen=True)
class _KisOrder:
    id: str
    ticker: str
    name: str
    side: Literal["BUY", "SELL"]
    timestamp: datetime
    quantity: Decimal
    price: Decimal
    amount: Decimal

    @property
    def day(self) -> date:
        return self.timestamp.date()


def _fetch_kis_records(client: KisClient, toss: TossClient | None) -> BrokerRecords:
    today = client.today()
    orders: dict[str, _KisOrder] = {}
    fees_by_day: dict[tuple[date, str], Decimal] = defaultdict(Decimal)
    tax_by_day: dict[tuple[date, str], Decimal] = defaultdict(Decimal)
    cancellations = unfilled = 0
    for rows, costs in client.trade_windows(today):
        for row in rows:
            if row.get("cncl_yn") == "Y":
                cancellations += 1
                continue
            quantity = _decimal(row.get("tot_ccld_qty"))
            if quantity == 0:
                unfilled += 1
                continue
            order = _kis_order(row, quantity)
            if order.id in orders and orders[order.id] != order:
                raise KisUnavailable("duplicate-order")
            orders[order.id] = order
        for row in costs:
            key = (_kis_date(row.get("trad_dt")), _required_text(row, "pdno"))
            fees_by_day[key] += _decimal(row.get("fee"))
            tax_by_day[key] += _decimal(row.get("tl_tax"))

    by_ticker: dict[str, list[_KisOrder]] = defaultdict(list)
    by_day: dict[tuple[date, str], list[_KisOrder]] = defaultdict(list)
    for order in orders.values():
        by_ticker[order.ticker].append(order)
        by_day[(order.day, order.ticker)].append(order)

    security_types = dict.fromkeys(by_ticker, "STOCK")
    if toss is not None:
        try:
            security_types.update(
                {
                    row["symbol"]: row["securityType"]
                    for row in toss.stock_details(by_ticker)
                    if row.get("currency") == "KRW"
                    and isinstance(row.get("symbol"), str)
                    and isinstance(row.get("securityType"), str)
                }
            )
        except TossUnavailable:
            # KIS records are still available. The app needs a verified type
            # before creating a new catalog asset during this sync.
            security_types.clear()

    records = []
    for key in sorted(by_day.keys() | fees_by_day.keys() | tax_by_day.keys()):
        grouped = by_day.get(key, [])
        fees = _allocate(fees_by_day.get(key, Decimal(0)), grouped)
        taxes = _allocate(
            tax_by_day.get(key, Decimal(0)),
            [order for order in grouped if order.side == "SELL"],
        )
        for order in grouped:
            records.append(
                _kis_record(
                    order.id,
                    order.ticker,
                    order.name,
                    order.side,
                    order.timestamp,
                    order.quantity,
                    order.price,
                    fees.get(order.id, Decimal(0)),
                    taxes.get(order.id, Decimal(0)),
                    security_types.get(order.ticker),
                    amount=order.amount,
                )
            )

    skipped_dividends = 0
    for ticker, trades in sorted(by_ticker.items()):
        dividends, skipped = _kis_dividends(
            client, ticker, trades, today, security_types.get(ticker)
        )
        records.extend(dividends)
        skipped_dividends += skipped
    holdings = [
        BrokerHolding(
            symbol=_required_text(row, "pdno"),
            name=_required_text(row, "prdt_name"),
            marketCountry="KR",
            currency="KRW",
            quantity=_decimal(row.get("hldg_qty")),
        )
        for row in client.holdings()
    ]
    return BrokerRecords(
        broker="kis",
        records=records,
        holdings=holdings,
        fetchedAt=datetime.now(UTC),
        skippedUnsettled=unfilled,
        skippedCancellation=cancellations,
        skippedStockDividend=skipped_dividends,
    )


def _kis_order(row: dict[str, Any], quantity: Decimal) -> _KisOrder:
    day = _kis_date(row.get("ord_dt"))
    time_text = row.get("ord_tmd")
    if not isinstance(time_text, str) or not re.fullmatch(r"[0-9]{6}", time_text):
        raise KisUnavailable("invalid-order-time")
    try:
        timestamp = datetime.strptime(
            day.strftime("%Y%m%d") + time_text, "%Y%m%d%H%M%S"
        ).replace(tzinfo=KST)
    except ValueError:
        raise KisUnavailable("invalid-order-time") from None
    code = row.get("sll_buy_dvsn_cd")
    if code not in ("01", "02"):
        raise KisUnavailable("invalid-order-side")
    amount = _decimal(row.get("tot_ccld_amt"))
    price = _decimal(row.get("avg_prvs"))
    return _KisOrder(
        id=f"kis:{day:%Y%m%d}-{_required_text(row, 'odno')}",
        ticker=_required_text(row, "pdno"),
        name=_required_text(row, "prdt_name"),
        side="SELL" if code == "01" else "BUY",
        timestamp=timestamp,
        quantity=quantity,
        price=price if price != 0 else amount / quantity,
        amount=amount,
    )


def _allocate(total: Decimal, orders: list[_KisOrder]) -> dict[str, Decimal]:
    if not total:
        return {}
    weight = sum((Fraction(order.amount) for order in orders), Fraction(0))
    if weight <= 0:
        raise KisUnavailable("unmatched-trade-costs")
    largest = max(orders, key=lambda order: (order.amount, order.id))
    # Allocate whole won, then assign the residual to the largest fill.
    amounts = {
        order.id: Decimal(Fraction(total) * Fraction(order.amount) // weight)
        for order in orders
    }
    amounts[largest.id] += total - sum(amounts.values())
    return amounts


def _kis_dividends(
    client: KisClient,
    ticker: str,
    trades: list[_KisOrder],
    today: date,
    security_type: str | None,
) -> tuple[list[BrokerRecord], int]:
    trades.sort(key=lambda order: (order.timestamp, order.id))
    dates: list[date] = []
    balances = [Decimal(0)]
    for trade in trades:
        dates.append(trade.day)
        change = trade.quantity if trade.side == "BUY" else -trade.quantity
        balances.append(balances[-1] + change)

    records: dict[str, BrokerRecord] = {}
    skipped = 0
    for row in client.dividends(ticker, dates[0], today):
        if _decimal(row.get("stk_divi_rate"), blank_zero=True) > 0:
            skipped += 1
            continue
        per_share = _decimal(row.get("per_sto_divi_amt"), blank_zero=True)
        pay_value = row.get("divi_pay_dt")
        if isinstance(pay_value, str):
            pay_value = pay_value.strip()
        if not per_share or pay_value in (None, "", "00000000"):
            continue
        pay_date = _kis_date(pay_value)
        if pay_date > today:
            continue
        record_date = _kis_date(row.get("record_date"))
        cutoff = record_date
        for _ in range(2):
            cutoff -= timedelta(days=1)
            while cutoff.weekday() >= 5:
                cutoff -= timedelta(days=1)
        quantity = balances[bisect_right(dates, cutoff)]
        if quantity <= 0:
            continue
        gross = Fraction(quantity) * Fraction(per_share)
        income_tax = (gross * Fraction(14, 100) // 10) * 10
        local_tax = (income_tax * Fraction(1, 10) // 10) * 10
        tax = Decimal(income_tax + local_tax)
        record_id = f"kis:div:{ticker}:{record_date:%Y%m%d}"
        record = _kis_record(
            record_id,
            ticker,
            trades[-1].name,
            "DIVIDEND",
            datetime.combine(pay_date, time.min, KST),
            quantity,
            per_share,
            Decimal(0),
            tax,
            security_type,
            amount=quantity * per_share,
            memo="Dividend (KSD calc)",
        )
        if record_id in records and records[record_id] != record:
            raise KisUnavailable("conflicting-dividend")
        records[record_id] = record
    return list(records.values()), skipped


def _kis_record(
    id: str,
    ticker: str,
    name: str,
    side: str,
    timestamp: datetime,
    quantity: Decimal,
    price: Decimal,
    fees: Decimal,
    tax: Decimal,
    security_type: str | None,
    *,
    amount: Decimal,
    memo: str | None = None,
) -> BrokerRecord:
    return BrokerRecord(
        id=id,
        memo=memo,
        type=side,
        marketCountry="KR",
        currency="KRW",
        symbol=ticker,
        name=name,
        assetClass="STOCK",
        securityType=security_type,
        quantity=quantity,
        price=price,
        amount=amount,
        commission=fees,
        tax=tax,
        netAmount=None if side != "DIVIDEND" else amount - tax,
        exchangeRate=None,
        settlementDate=None,
        transactionTime=timestamp.isoformat(),
    )


def _decimal(value: Any, *, blank_zero: bool = False) -> Decimal:
    if blank_zero and (value is None or isinstance(value, str) and not value.strip()):
        return Decimal(0)
    if not isinstance(value, (str, int)) or isinstance(value, bool):
        raise KisUnavailable("invalid-number")
    parsed = Decimal(value)
    if not parsed.is_finite() or parsed < 0:
        raise KisUnavailable("invalid-number")
    return parsed


def _kis_date(value: Any) -> date:
    # KSD sends record dates as YYYYMMDD and pay dates as YYYY/MM/DD.
    if isinstance(value, str) and re.fullmatch(r"[0-9]{4}/[0-9]{2}/[0-9]{2}", value):
        value = value.replace("/", "")
    if isinstance(value, str) and re.fullmatch(r"[0-9]{8}", value):
        try:
            return date.fromisoformat(value)
        except ValueError:
            pass
    raise KisUnavailable("invalid-date")


def _required_text(row: dict[str, Any], field: str) -> str:
    value = row.get(field)
    if not isinstance(value, str) or not value.strip():
        raise KisUnavailable("invalid-text")
    return value.strip()
