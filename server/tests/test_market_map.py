from concurrent.futures import Future, ThreadPoolExecutor
from datetime import UTC, datetime, timedelta
from threading import Event
from types import SimpleNamespace

import pandas as pd
import pytest
from support import InMemoryPortfolioStore

from app import market_map
from app.market_data import MarketDataUnavailable
from app.market_map import MarketMapService
from app.store import MarketUniverseMember, StoredMarketUniverse

OPEN = datetime(2026, 6, 5, 13, 30, tzinfo=UTC)  # Friday, 09:30 EDT
BRK = MarketUniverseMember("BRK.B", "Berkshire Hathaway", "Financials", 600)


def frame(closes):
    return pd.DataFrame(
        {("Close", symbol): values for symbol, values in closes.items()},
        index=pd.to_datetime(["2026-06-03", "2026-06-04", "2026-06-05"]),
    )


@pytest.fixture
def fake_sources(monkeypatch):
    def install(rows, caps, closes):
        seen = SimpleNamespace(wiki=0, caps=[], quotes=[], fail_wiki=False)

        def wikipedia(url, **options):
            assert url.endswith("List_of_S%26P_500_companies")
            assert options["timeout"] > 0
            seen.wiki += 1
            if seen.fail_wiki:
                raise OSError("unavailable")
            heading = "<tr><th>Symbol</th><th>Security</th><th>GICS<br>Sector</th><th>CIK</th></tr>"
            body = "".join(
                "<tr>" + "".join(f"<td>{value}</td>" for value in row) + "</tr>"
                for row in rows
            )
            return SimpleNamespace(
                raise_for_status=lambda: None,
                content=f'<table id="constituents">{heading}{body}</table>'.encode(),
            )

        def ticker(symbol):
            seen.caps.append(symbol)
            return SimpleNamespace(fast_info={"market_cap": caps[symbol]})

        def download(symbols, **options):
            assert options["interval"] == "1d"
            assert options["auto_adjust"] is False
            assert options["prepost"] is False
            seen.quotes.append(tuple(symbols))
            return frame(
                {symbol: closes[symbol] for symbol in symbols if symbol in closes}
            )

        monkeypatch.setattr(market_map.requests, "get", wikipedia)
        monkeypatch.setattr(market_map.yfinance, "Ticker", ticker)
        monkeypatch.setattr(market_map.yfinance, "download", download)
        return seen

    return install


def test_selects_top_15_deduplicates_by_issuer_and_maps_provider_symbol(fake_sources):
    rows = [(f"T{i}", f"Company {i}", "Technology", str(i)) for i in range(1, 18)]
    rows += [
        ("GOOG", "Alphabet Class C", "Technology", "900"),
        ("GOOGL", "Alphabet Class A", "Technology", "900"),
        (BRK.ticker, BRK.name, BRK.sector, "901"),
    ]
    caps = {f"T{i}": 100 + i for i in range(1, 18)}
    caps.update({"GOOG": 200, "GOOGL": 250, "BRK-B": BRK.market_cap})
    closes = {symbol: [95, 100, 110] for symbol in caps}
    seen = fake_sources(rows, caps, closes)
    store = InMemoryPortfolioStore()
    result = MarketMapService(store, now=lambda: OPEN).fetch_map("US")

    technology, financials = result.sectors
    expected = ["GOOGL", *(f"T{i}" for i in range(17, 3, -1))]
    assert [tile.ticker for tile in technology.tiles] == expected
    assert technology.market_cap == 1797
    assert financials.tiles[0].ticker == "BRK.B"
    assert financials.tiles[0].price == 110
    assert financials.tiles[0].change_percent == pytest.approx(0.10)
    assert seen.wiki == 1
    assert "BRK-B" in seen.caps and "BRK.B" not in seen.caps
    assert len(seen.quotes) == 1
    assert set(seen.quotes[0]) == {*expected, "BRK-B"}
    assert store.get_market_universe("US").built_at == OPEN


def test_universe_weekly_refresh_reuses_persisted_universe_after_failure(fake_sources):
    clock = SimpleNamespace(now=OPEN)
    caps = {"BRK-B": BRK.market_cap}
    seen = fake_sources(
        [(BRK.ticker, BRK.name, BRK.sector, "901")], caps, {"BRK-B": [98, 100, 98]}
    )
    store = InMemoryPortfolioStore()
    MarketMapService(store, now=lambda: clock.now).fetch_map("US")
    original = store.get_market_universe("US")
    reopened = MarketMapService(store, now=lambda: clock.now)
    clock.now += timedelta(days=7)
    reopened.fetch_map("US")
    assert seen.wiki == 1

    clock.now += timedelta(seconds=1)
    seen.fail_wiki = True
    assert reopened.fetch_map("US").sectors[0].market_cap == BRK.market_cap
    assert seen.wiki == 2
    assert store.get_market_universe("US") == original

    seen.fail_wiki = False
    caps["BRK-B"] = 700
    assert reopened.fetch_map("US").sectors[0].market_cap == 700
    assert seen.wiki == 3
    assert store.get_market_universe("US").built_at == clock.now


def test_no_universe_on_failed_build_then_recovers(fake_sources):
    seen = fake_sources(
        [(BRK.ticker, BRK.name, BRK.sector, "901")],
        {"BRK-B": BRK.market_cap},
        {"BRK-B": [98, 100, 98]},
    )
    store = InMemoryPortfolioStore()
    service = MarketMapService(store, now=lambda: OPEN)
    seen.fail_wiki = True
    with pytest.raises(MarketDataUnavailable):
        service.fetch_map("US")
    assert store.get_market_universe("US") is None
    assert seen.quotes == []

    seen.fail_wiki = False
    assert service.fetch_map("US").sectors


def test_rate_limited_cap_rebuild_keeps_previous_universe(monkeypatch, fake_sources):
    fake_sources(
        [(BRK.ticker, BRK.name, BRK.sector, "901"), ("T", "T", "Technology", "902")],
        {"BRK-B": 800},
        {"BRK-B": [98, 100, 98]},
    )
    ticker = market_map.yfinance.Ticker

    def rate_limited(symbol):
        if symbol == "T":
            raise market_map.YFRateLimitError()
        return ticker(symbol)

    monkeypatch.setattr(market_map.yfinance, "Ticker", rate_limited)
    store = InMemoryPortfolioStore()
    original = StoredMarketUniverse("US", OPEN - timedelta(days=8), (BRK,))
    store.upsert_market_universe(original)
    result = MarketMapService(store, now=lambda: OPEN).fetch_map("US")
    assert result.sectors[0].market_cap == BRK.market_cap
    assert store.get_market_universe("US") == original


def test_quote_cache_expires_during_open_and_reuses_last_batch_while_closed(
    fake_sources,
):
    clock = SimpleNamespace(now=OPEN + timedelta(hours=6, minutes=22))
    closes = {"BRK-B": [95, 100, 110]}
    seen = fake_sources([], {}, closes)
    store = InMemoryPortfolioStore()
    store.upsert_market_universe(StoredMarketUniverse("US", OPEN, (BRK,)))
    service = MarketMapService(store, now=lambda: clock.now)

    initial = service.fetch_map("US")
    assert initial.is_open
    closes["BRK-B"][-1] = 105
    clock.now += timedelta(minutes=4, seconds=59)
    assert service.fetch_map("US") == initial
    clock.now += timedelta(seconds=1)
    refreshed = service.fetch_map("US")
    assert refreshed.as_of == clock.now
    assert refreshed.sectors[0].tiles[0].price == 105
    assert len(seen.quotes) == 2

    for closed in (
        OPEN + timedelta(hours=6, minutes=30),
        OPEN + timedelta(days=1),
        OPEN + timedelta(days=3, seconds=-1),
    ):
        clock.now = closed
        result = service.fetch_map("US")
        assert not result.is_open
        assert result.as_of == refreshed.as_of
        assert result.sectors == refreshed.sectors
    assert len(seen.quotes) == 2

    clock.now = OPEN + timedelta(days=3)
    assert service.fetch_map("US").is_open
    assert len(seen.quotes) == 3


def test_first_quote_at_open_replaces_preopen_batch_even_if_under_five_minutes(
    fake_sources,
):
    clock = SimpleNamespace(now=OPEN - timedelta(minutes=1))
    seen = fake_sources([], {}, {"BRK-B": [95, 100, 110]})
    store = InMemoryPortfolioStore()
    store.upsert_market_universe(StoredMarketUniverse("US", clock.now, (BRK,)))
    service = MarketMapService(store, now=lambda: clock.now)

    assert not service.fetch_map("US").is_open
    clock.now = OPEN
    assert service.fetch_map("US").is_open
    assert len(seen.quotes) == 2


def test_missing_current_or_previous_quote_drops_tiles_and_empty_sector(fake_sources):
    seen = fake_sources(
        [],
        {},
        {"BRK-B": [90, 100, 95], "T": [20, 25, None], "U": [12, None, 15]},
    )
    store = InMemoryPortfolioStore()
    store.upsert_market_universe(
        StoredMarketUniverse(
            "US",
            OPEN,
            (
                BRK,
                MarketUniverseMember("T", "Ticker T", "Financials", 300),
                MarketUniverseMember("U", "Ticker U", "Utilities", 700),
                MarketUniverseMember("V", "Ticker V", "Materials", 900),
            ),
        )
    )
    result = MarketMapService(store, now=lambda: OPEN).fetch_map("US")
    assert [sector.name for sector in result.sectors] == ["Financials"]
    assert result.sectors[0].market_cap == 600
    assert [tile.ticker for tile in result.sectors[0].tiles] == ["BRK.B"]
    assert result.sectors[0].tiles[0].change_percent == pytest.approx(-0.05)
    assert len(seen.quotes) == 1


@pytest.mark.parametrize("fail_build", [False, True])
def test_concurrent_requests_share_refresh_and_failure(
    monkeypatch, fake_sources, fail_build
):
    seen = fake_sources(
        [(BRK.ticker, BRK.name, BRK.sector, "901")],
        {"BRK-B": BRK.market_cap},
        {"BRK-B": [95, 100, 110]},
    )
    build_started, waiter_joined, resume_build = Event(), Event(), Event()
    actual_get = market_map.requests.get

    def held_get(*args, **kwargs):
        build_started.set()
        assert resume_build.wait(5)
        return actual_get(*args, **kwargs)

    class ObservedFuture(Future):
        def result(self, timeout=None):
            waiter_joined.set()
            return super().result(timeout)

    monkeypatch.setattr(market_map.requests, "get", held_get)
    monkeypatch.setattr(market_map, "Future", ObservedFuture)
    seen.fail_wiki = fail_build
    service = MarketMapService(InMemoryPortfolioStore(), now=lambda: OPEN)
    with ThreadPoolExecutor(max_workers=2) as executor:
        first = executor.submit(service.fetch_map, "US")
        assert build_started.wait(5)
        second = executor.submit(service.fetch_map, "US")
        try:
            assert waiter_joined.wait(5)
        finally:
            resume_build.set()
        if fail_build:
            for call in (first, second):
                with pytest.raises(MarketDataUnavailable):
                    call.result(timeout=5)
        else:
            assert first.result(timeout=5) == second.result(timeout=5)
    assert seen.wiki == 1
    assert len(seen.quotes) == (0 if fail_build else 1)
