from datetime import UTC, date, datetime, time, timedelta
from threading import Barrier, Lock
from zoneinfo import ZoneInfo

import pytest
from support import InMemoryPortfolioStore

from app import closes
from app.closes import MarketClosesService
from app.models import MarketDataClosesRequest

NEW_YORK = ZoneInfo("America/New_York")


def day(number):
    return date(2026, 7, number)


def stamp(number):
    return int(datetime.combine(day(number), time(9, 30), NEW_YORK).timestamp())


def request(start, *tickers):
    return MarketDataClosesRequest(
        start=day(start),
        assets=[
            {"ticker": ticker, "type": "stock", "market": "US", "currency": "USD"}
            for ticker in tickers
        ],
    )


def prices(response, index=0):
    return [(point.date, point.close) for point in response.series[index].closes]


def install_chart(monkeypatch, *, bars, splits=(), unavailable=()):
    calls = []

    def chart(_self, url, *, params, timeout):
        symbol = url.rsplit("/", 1)[1]
        first, stop = params["period1"], params["period2"]
        interval = params["interval"]
        calls.append((symbol, datetime.fromtimestamp(first, NEW_YORK).date(), interval))
        if symbol in unavailable:
            raise OSError("provider down")

        # Include out-of-range rows, as Yahoo can append a newer observation.
        data = bars.get(symbol, {})
        return {
            "chart": {
                "result": [
                    {
                        "meta": {"currency": "USD"},
                        "timestamp": [stamp(number) for number in data],
                        "indicators": {
                            "quote": [{"close": list(data.values())}],
                            "adjclose": [{"adjclose": [1.0] * len(data)}],
                        },
                        "events": {
                            "dividends": {"dividend": {"date": stamp(10), "amount": 5}},
                            "splits": {
                                str(number): {
                                    "date": stamp(number),
                                    "numerator": numerator,
                                    "denominator": denominator,
                                }
                                for number, numerator, denominator in splits
                                if first <= stamp(number) < stop
                            },
                        },
                    }
                ],
                "error": None,
            }
        }

    monkeypatch.setattr(closes.YfData, "get_raw_json", chart)
    return calls


def test_closes_reverse_only_later_splits_including_todays_unfinished_session(
    monkeypatch,
):
    # July 7 is already in post-split units. July 10 splits 2:1, and July 13
    # reverse splits 1:5 while its trading session is still open.
    calls = install_chart(
        monkeypatch,
        bars={"TEST": {13: 177, 10: 160, 9: None, 8: 150, 7: 145}},
        splits=[(6, 4, 1), (7, 3, 1), (10, 2, 1), (13, 1, 5)],
    )
    service = MarketClosesService(
        InMemoryPortfolioStore(), now=lambda: datetime(2026, 7, 13, 18, tzinfo=UTC)
    )
    result = service.fetch(request(7, "TEST"))
    assert prices(result) == [(day(7), 58), (day(8), 60), (day(10), 32)]
    assert result.failed_symbols == []
    assert calls == [("TEST", day(7), "1d"), ("TEST", day(10), "3mo")]
    assert prices(service.fetch(request(7, "TEST"))) == prices(result)
    assert len(calls) == 2


def test_top_up_preserves_pre_split_prices_and_fetches_only_new_daily_bars(monkeypatch):
    bars = {"TEST": {8: 100, 9: 102}}
    splits = []
    calls = install_chart(monkeypatch, bars=bars, splits=splits)
    now = datetime(2026, 7, 9, 21, tzinfo=UTC)
    store = InMemoryPortfolioStore()
    service = MarketClosesService(store, now=lambda: now)

    initial = service.fetch(request(8, "TEST"))
    assert prices(initial) == [(day(8), 100), (day(9), 102)]
    now += timedelta(days=1)
    bars["TEST"] = {8: 50, 9: 51, 10: 52}
    splits.append((10, 2, 1))
    updated = service.fetch(request(8, "TEST"))
    assert prices(updated) == [*prices(initial), (day(10), 52)]
    assert updated.failed_symbols == []
    assert calls == [("TEST", day(8), "1d"), ("TEST", day(10), "1d")]

    # Extending backward uses the later split without downloading stored daily bars.
    bars["TEST"][7] = 49
    earlier = service.fetch(request(7, "TEST"))
    assert prices(earlier) == [(day(7), 98), *prices(updated)]
    assert earlier.failed_symbols == []
    assert calls[2:] == [("TEST", day(7), "1d"), ("TEST", day(7), "3mo")]


def test_one_failure_and_missing_recent_prices_preserve_other_series(monkeypatch):
    bars = {"TEST": {8: 100}, "OTHER": {8: 92, 9: 93, 10: 94}}
    calls = install_chart(monkeypatch, bars=bars, unavailable={"BAD"})
    now = datetime(2026, 7, 10, 21, tzinfo=UTC)
    service = MarketClosesService(InMemoryPortfolioStore(), now=lambda: now)
    result = service.fetch(request(8, "BAD", "TEST", "OTHER"))
    assert result.failed_symbols == ["BAD", "TEST"]
    assert prices(result, 0) == []
    assert prices(result, 1) == [(day(8), 100)]
    assert prices(result, 2) == [(day(8), 92), (day(9), 93), (day(10), 94)]

    calls.clear()
    bars["TEST"].update({9: 101, 10: 102})
    now += timedelta(hours=1)
    retry = service.fetch(request(8, "TEST", "OTHER"))
    assert retry.failed_symbols == []
    assert prices(retry) == [(day(8), 100), (day(9), 101), (day(10), 102)]
    assert calls == [("TEST", day(9), "1d")]


def test_provider_outage_and_disabled_provider_return_cached_prices(monkeypatch):
    unavailable = set()
    calls = install_chart(monkeypatch, bars={"TEST": {9: 100}}, unavailable=unavailable)
    now = datetime(2026, 7, 9, 21, tzinfo=UTC)
    store = InMemoryPortfolioStore()
    service = MarketClosesService(store, now=lambda: now)

    assert service.fetch(request(9, "TEST")).failed_symbols == []
    unavailable.add("TEST")
    assert service.fetch(request(9, "TEST")).failed_symbols == []
    now += timedelta(days=1)
    result = service.fetch(request(9, "TEST"))
    assert result.failed_symbols == ["TEST"]
    assert prices(result) == [(day(9), 100)]
    assert calls == [("TEST", day(9), "1d"), ("TEST", day(10), "1d")]

    disabled = MarketClosesService(store, enabled=False, now=lambda: now)
    assert disabled.fetch(request(9, "TEST")) == result
    assert len(calls) == 2


@pytest.mark.parametrize(("pool_size", "expected"), [(2, 2), (12, 8)])
def test_assets_overlap_within_limit_and_keep_request_order(
    monkeypatch, pool_size, expected
):
    ready = Barrier(expected, timeout=5)
    lock = Lock()
    active = peak = 0

    def download(symbol, currency, market, start, end, now):
        nonlocal active, peak
        with lock:
            active += 1
            peak = max(peak, active)
        try:
            ready.wait()
            return {start: int(symbol[1:])}
        finally:
            with lock:
                active -= 1

    monkeypatch.setattr(closes, "_download_closes", download)
    service = MarketClosesService(
        InMemoryPortfolioStore(),
        now=lambda: datetime(2026, 7, 10, 21, tzinfo=UTC),
        max_workers=pool_size,
    )
    tickers = [f"T{i}" for i in range(2 * expected, 0, -1)]
    result = service.fetch(request(10, *tickers))
    assert peak == expected
    assert result.failed_symbols == []
    assert [series.ticker for series in result.series] == tickers
    assert [prices(result, i) for i in range(len(tickers))] == [
        [(day(10), int(ticker[1:]))] for ticker in tickers
    ]


def test_aliases_share_provider_coverage(monkeypatch):
    calls = install_chart(monkeypatch, bars={"BRK-B": {10: 100}})
    service = MarketClosesService(
        InMemoryPortfolioStore(), now=lambda: datetime(2026, 7, 10, 21, tzinfo=UTC)
    )
    result = service.fetch(request(10, "BRK.B", "BRK-B"))
    assert [series.ticker for series in result.series] == ["BRK.B", "BRK-B"]
    assert prices(result, 0) == prices(result, 1) == [(day(10), 100)]
    assert result.failed_symbols == []
    assert calls == [("BRK-B", day(10), "1d")]


@pytest.mark.parametrize("partial", [False, True])
def test_missing_tail_cooldown_expires_without_recording_coverage(monkeypatch, partial):
    bars = {"TEST": {9: 100} if partial else {}}
    calls = install_chart(monkeypatch, bars=bars)
    now = datetime(2026, 7, 10, 21, tzinfo=UTC)
    store = InMemoryPortfolioStore()
    service = MarketClosesService(store, now=lambda: now)
    query = request(9, "TEST")

    initial = service.fetch(query)
    assert initial.failed_symbols == ["TEST"]
    assert prices(initial) == ([(day(9), 100)] if partial else [])
    assert store.market_close_coverage("TEST", "USD") == (
        [(day(9), day(10))] if partial else []
    )
    bars["TEST"].update({9: 100, 10: 101})
    calls.clear()
    now += timedelta(minutes=59, seconds=59)
    assert service.fetch(query) == initial
    assert calls == []

    now += timedelta(seconds=1)
    result = service.fetch(query)
    assert result.failed_symbols == []
    assert prices(result) == [(day(9), 100), (day(10), 101)]
    assert calls == [("TEST", day(10 if partial else 9), "1d")]


@pytest.mark.parametrize("error", [OSError, TimeoutError])
def test_provider_error_can_retry_immediately(monkeypatch, error):
    def fail(*args):
        raise error("temporary")

    service = MarketClosesService(
        InMemoryPortfolioStore(), now=lambda: datetime(2026, 7, 10, 21, tzinfo=UTC)
    )
    query = request(10, "TEST")
    with monkeypatch.context() as patch:
        patch.setattr(closes, "_download_closes", fail)
        assert service.fetch(query).failed_symbols == ["TEST"]
    install_chart(monkeypatch, bars={"TEST": {10: 100}})
    result = service.fetch(query)
    assert result.failed_symbols == []
    assert prices(result) == [(day(10), 100)]
