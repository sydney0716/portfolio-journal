from concurrent.futures import Future, ThreadPoolExecutor
from datetime import UTC, datetime, timedelta
from threading import Event, current_thread
from types import SimpleNamespace

import pandas as pd
import pytest
from fastapi.testclient import TestClient
from support import InMemoryPortfolioStore

from app import market_map
from app.config import Settings
from app.history import MarketPreviousCloses
from app.kr_sector_groups import GROUP_ORDER, GROUP_OVERRIDES
from app.main import create_app
from app.market_data import MarketDataUnavailable
from app.market_map import MarketMapService
from app.store import MarketUniverseMember, StoredMarketUniverse
from app.toss import TossPrice, TossSector, TossSectorStock, TossUnavailable

OPEN = datetime(2026, 6, 5, 13, 30, tzinfo=UTC)  # Friday, 09:30 EDT
KR_OPEN = datetime(2026, 6, 5, tzinfo=UTC)  # Friday, 09:00 KST
BRK = MarketUniverseMember("BRK.B", "Berkshire Hathaway", "Financials", 600)
SAMSUNG = MarketUniverseMember("005930.KS", "Samsung Electronics", "Technology", 700)


def test_korean_sector_overrides_use_six_digit_tickers_and_known_groups():
    for ticker, group in GROUP_OVERRIDES.items():
        assert len(ticker) == 6 and ticker.isascii() and ticker.isdecimal()
        assert group in GROUP_ORDER, f"{ticker} overrides to unknown group {group!r}"


@pytest.mark.parametrize("hyundai_cap", [50, 250])
def test_toss_override_ranks_in_destination_group(hyundai_cap):
    hyundai = TossSectorStock("005380", "현대차", hyundai_cap, "KRW")
    automakers = [
        TossSectorStock(f"100{i:03d}", f"Automaker {i}", 100 + i, "KRW")
        for i in range(15)
    ]
    listings = {
        "finance": [hyundai, TossSectorStock("200000", "Bank", 1000, "KRW")],
        "retail": [hyundai, TossSectorStock("300000", "Retailer", 10, "KRW")],
        "auto": automakers,
    }
    toss = SimpleNamespace(
        sectors=lambda: [
            TossSector("finance", "금융", 0, None),
            TossSector("retail", "유통", 0, None),
            TossSector("auto", "자동차", 0, None),
        ],
        sector_stocks=lambda sector_id, market: listings[sector_id],
    )
    store = InMemoryPortfolioStore()
    pending = []
    service = MarketMapService(
        store, toss=toss, now=lambda: KR_OPEN, run_build=pending.append
    )
    with pytest.raises(MarketDataUnavailable):
        service.fetch_map("KR")
    pending.pop()()

    saved = store.get_market_universe("KR")
    assert saved.source == "toss"
    expected_auto = [stock.symbol for stock in reversed(automakers)]
    if hyundai_cap == 250:
        expected_auto = [hyundai.symbol, *expected_auto[:-1]]
    assert [
        member.ticker for member in saved.members if member.sector == "자동차"
    ] == expected_auto
    assert {
        member.ticker: member.sector
        for member in saved.members
        if member.sector != "자동차"
    } == {
        "200000": "금융",
        "300000": "소비재",
    }


def test_toss_groups_korean_sectors_and_assigns_by_raw_sector_cap(caplog):
    calls = []
    samsung = TossSectorStock("005930", "Samsung Electronics", 300, "KRW")
    listings = {
        "1": ("가전제품", [samsung, TossSectorStock("000010", "Appliance", 30, "KRW")]),
        "2": ("반도체", [samsung, TossSectorStock("000660", "Memory", 1000, "KRW")]),
        "3": (
            "전자부품",
            [
                TossSectorStock(f"{i:05d}0", f"Part {i}", 100 + i, "KRW")
                for i in range(20, 29)
            ],
        ),
        "4": (
            "디스플레이",
            [
                TossSectorStock(f"{i:05d}0", f"Display {i}", 100 + i, "KRW")
                for i in range(30, 39)
            ],
        ),
        "5": ("미분류 분야", [TossSectorStock("007770", "New industry", 900, "KRW")]),
        "6": ("미분류 분야", []),
    }

    def sector_stocks(sector_id, market):
        calls.append((sector_id, market))
        return listings[sector_id][1]

    def prices(symbols):
        return {symbol: TossPrice(110, "KRW", KR_OPEN) for symbol in symbols}

    toss = SimpleNamespace(
        sectors=lambda: (
            [
                TossSector(sector_id, name, 0, None)
                for sector_id, (name, _) in listings.items()
            ]
            + [TossSector("7", "Child", 1, "1")]
        ),
        sector_stocks=sector_stocks,
        prices=prices,
        stocks=lambda symbols: {symbol: "KOSPI" for symbol in symbols},
    )
    store = InMemoryPortfolioStore()
    old_member = MarketUniverseMember("005930", samsung.name, "가전제품", 300)
    store.upsert_market_universe(
        StoredMarketUniverse("KR", KR_OPEN, (old_member,), "toss")
    )
    pending = []
    service = MarketMapService(
        store,
        toss=toss,
        now=lambda: KR_OPEN,
        run_build=pending.append,
        previous_closes=lambda queries: dict.fromkeys(queries, 100),
    )
    with pytest.raises(MarketDataUnavailable):
        service.fetch_map("KR")
    pending.pop()()

    saved = store.get_market_universe("KR")
    assert saved.source == "toss"
    response = service.fetch_map("KR")
    assert [sector.name for sector in response.sectors] == ["반도체", "IT/전자", "기타"]
    semiconductors, electronics, other = response.sectors
    assert [tile.ticker for tile in semiconductors.tiles] == ["000660", "005930"]
    assert [tile.ticker for tile in electronics.tiles] == [
        f"{i:05d}0" for i in (*range(38, 29, -1), *range(28, 22, -1))
    ]
    assert [tile.ticker for tile in other.tiles] == ["007770"]
    assert caplog.text.count("미분류 분야") == 1
    assert calls == [(sector_id, "KR") for sector_id in listings]
    assert not pending


@pytest.mark.parametrize("failure", ["prices", "no_quotes", "no_close"])
def test_korean_map_omits_unavailable_toss_tiles_without_yahoo_quotes(
    monkeypatch, failure
):
    def unavailable(*args):
        raise TossUnavailable("network")

    def yahoo(*args, **kwargs):
        pytest.fail("Yahoo live quote fallback was called")

    def previous_closes(queries):
        assert failure == "no_close"
        assert [query.symbol for query in queries] == ["247540.KQ"]
        return {}

    toss = SimpleNamespace(
        prices=unavailable
        if failure == "prices"
        else lambda _: (
            {}
            if failure == "no_quotes"
            else {"247540": TossPrice(83500, "KRW", KR_OPEN)}
        ),
        stocks=lambda symbols: (
            {"247540": "KOSDAQ"} if list(symbols) == ["247540"] else {}
        ),
    )
    monkeypatch.setattr(market_map.yfinance, "download", yahoo)
    store = InMemoryPortfolioStore()
    member = MarketUniverseMember("247540", "Stock", "배터리", 700)
    original = StoredMarketUniverse("KR", KR_OPEN, (member,), "toss")
    store.upsert_market_universe(original)
    response = MarketMapService(
        store, toss=toss, now=lambda: KR_OPEN, previous_closes=previous_closes
    ).fetch_map("KR")

    assert response.sectors == []
    assert store.get_market_universe("KR") == original


def test_configured_kr_map_rebuilds_saved_yahoo_universe_and_never_falls_back(
    monkeypatch,
):
    clock = SimpleNamespace(now=KR_OPEN)
    behavior = SimpleNamespace(fail=True)
    pending = []
    store = InMemoryPortfolioStore()
    yahoo_universe = StoredMarketUniverse("KR", KR_OPEN, (SAMSUNG,), "yahoo")
    store.upsert_market_universe(yahoo_universe)

    def unexpected_yahoo(*args):
        pytest.fail("Yahoo universe fallback was called")

    monkeypatch.setattr(market_map, "_build_kr_universe", unexpected_yahoo)

    def toss_stocks(sector, market):
        assert (sector, market) == ("1", "KR")
        if behavior.fail:
            raise TossUnavailable("network")
        return [TossSectorStock("000660", "Replacement", 190, "KRW")]

    toss = SimpleNamespace(
        sectors=lambda: [TossSector("1", "반도체", 0, None)],
        sector_stocks=toss_stocks,
        prices=lambda _: {"000660": TossPrice(150, "KRW", clock.now)},
        stocks=lambda _: {"000660": "KOSPI"},
    )
    service = MarketMapService(
        store,
        toss=toss,
        now=lambda: clock.now,
        run_build=pending.append,
        previous_closes=lambda queries: dict.fromkeys(queries, 100),
    )
    with pytest.raises(MarketDataUnavailable):
        service.fetch_map("KR")
    pending.pop()()
    assert store.get_market_universe("KR") == yahoo_universe
    behavior.fail = False
    clock.now += timedelta(minutes=59, seconds=59)
    with pytest.raises(MarketDataUnavailable):
        service.fetch_map("KR")
    assert not pending
    clock.now += timedelta(seconds=1)
    with pytest.raises(MarketDataUnavailable):
        service.fetch_map("KR")
    assert len(pending) == 1
    pending.pop()()
    assert store.get_market_universe("KR").source == "toss"
    assert service.fetch_map("KR").sectors[0].tiles[0].ticker == "000660"
    assert not pending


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


@pytest.mark.parametrize("legacy_toss_universe", [False, True])
def test_us_deduplicates_share_classes_and_batches_toss_live_and_yahoo_history(
    monkeypatch, fake_sources, legacy_toss_universe
):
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
    if legacy_toss_universe:
        unrelated = MarketUniverseMember("OTHER", "Other stock", "Other sector", 900)
        store.upsert_market_universe(
            StoredMarketUniverse("US", OPEN, (unrelated,), "toss")
        )
    live_calls = []
    history_calls = []
    clock = SimpleNamespace(now=OPEN)

    def prices(symbols):
        symbols = tuple(symbols)
        live_calls.append(symbols)
        return {symbol: TossPrice(120, "USD", clock.now) for symbol in symbols}

    def download(symbols, **options):
        history_calls.append(tuple(symbols))
        assert options["auto_adjust"] is True
        assert options["group_by"] == "ticker"
        return pd.DataFrame(
            {
                (symbol, field): [95, 100, 110 if len(history_calls) == 1 else 115, 999]
                for symbol in symbols
                for field in ("Open", "High", "Low", "Close", "Volume")
            },
            index=pd.to_datetime(
                ["2026-06-03", "2026-06-04", "2026-06-05", "2026-06-08"]
            ),
        )

    toss = SimpleNamespace(prices=prices)
    monkeypatch.setattr(market_map.yfinance, "download", download)
    pending = []
    service = MarketMapService(
        store,
        toss=toss,
        now=lambda: clock.now,
        run_build=pending.append,
        previous_closes=MarketPreviousCloses(store, now=lambda: clock.now).load,
    )
    with pytest.raises(MarketDataUnavailable):
        service.fetch_map("US")
    assert seen.quotes == []
    pending.pop()()
    result = service.fetch_map("US")

    technology, financials = result.sectors
    expected = ["GOOGL", *(f"T{i}" for i in range(17, 3, -1))]
    assert [tile.ticker for tile in technology.tiles] == expected
    assert technology.market_cap == 1797
    assert financials.tiles[0].ticker == "BRK.B"
    assert financials.tiles[0].price == 120
    assert financials.tiles[0].source == "toss"
    assert financials.tiles[0].change_percent == pytest.approx(0.20)
    assert seen.wiki == 1
    assert "BRK-B" in seen.caps and "BRK.B" not in seen.caps
    assert len(history_calls) == len(live_calls) == 1
    assert set(history_calls[0]) == {*expected, "BRK-B"}
    assert set(live_calls[0]) == {*expected, "BRK.B"}
    assert store.get_market_universe("US").built_at == OPEN
    assert store.get_market_universe("US").source == "yahoo"
    clock.now += timedelta(minutes=4)
    assert service.fetch_map("US") == result
    clock.now += timedelta(minutes=1)
    service.fetch_map("US")
    assert len(live_calls) == 2
    assert len(history_calls) == 1
    clock.now = OPEN + timedelta(hours=8)
    service.fetch_map("US")
    assert len(live_calls) == 2
    clock.now = OPEN + timedelta(days=3)
    monday = service.fetch_map("US")
    assert len(live_calls) == 3
    assert len(history_calls) == 2
    assert monday.sectors[-1].tiles[0].change_percent == pytest.approx(120 / 115 - 1)
    assert pending == []


def test_kr_screen_filters_common_shares_and_ranks_each_sector(
    monkeypatch, fake_sources
):
    tech = {f"{i:05d}0.KQ": 100 + i for i in range(1, 18)}
    rows = [
        {"symbol": symbol, "exchange": "KOE", "marketCap": cap}
        for symbol, cap in tech.items()
    ]
    rows += [
        {
            "symbol": SAMSUNG.ticker,
            "exchange": "KSC",
            "marketCap": 700,
            "shortName": "Samsung",
            "longName": "Samsung Electronics",
        },
        {
            "symbol": "006120.KS",
            "exchange": "KSC",
            "marketCap": 50,
            "longName": "Other Co",
        },
        *(
            {"symbol": symbol, "exchange": exchange, "marketCap": 900}
            for symbol, exchange in (
                ("005935.KS", "KSC"),
                ("005385.KS", "KSC"),
                ("00612K.KQ", "KOE"),
                ("000020.KS", "NMS"),
                ("006130.KQ", "KSC"),
                ("0000200.KQ", "KOE"),
            )
        ),
        {"symbol": "006140.KQ", "exchange": "KOE", "marketCap": None},
    ]
    sectors = {symbol: {"sector": "Technology"} for symbol in (*tech, SAMSUNG.ticker)}
    sectors["006120.KS"] = {}
    seen = fake_sources([], {}, {symbol: [90, 100, 120] for symbol in sectors})
    screen_calls, info_symbols = [], []

    def screen(query, **options):
        screen_calls.append(query.to_dict())
        assert isinstance(query, market_map.yfinance.EquityQuery)
        assert options == {
            "size": 250,
            "sortField": "intradaymarketcap",
            "sortAsc": False,
        }
        return {"quotes": rows}

    def ticker(symbol):
        info_symbols.append(symbol)
        return SimpleNamespace(info=sectors[symbol])

    monkeypatch.setattr(market_map.yfinance, "screen", screen)
    monkeypatch.setattr(market_map.yfinance, "Ticker", ticker)
    store = InMemoryPortfolioStore()
    service = MarketMapService(
        store, now=lambda: KR_OPEN, run_build=lambda build: build()
    )
    with pytest.raises(MarketDataUnavailable):
        service.fetch_map("KR")
    result = service.fetch_map("KR")

    assert screen_calls == [
        {
            "operator": "AND",
            "operands": [
                {"operator": "EQ", "operands": ["region", "kr"]},
                {
                    "operator": "OR",
                    "operands": [
                        {"operator": "EQ", "operands": ["exchange", "KSC"]},
                        {"operator": "EQ", "operands": ["exchange", "KOE"]},
                    ],
                },
            ],
        }
    ]
    assert sorted(info_symbols) == sorted(sectors)
    expected = ["005930", *(f"{i:05d}0" for i in range(17, 3, -1))]
    technology, other = result.sectors
    assert technology.name == "Technology"
    assert [tile.ticker for tile in technology.tiles] == expected
    assert technology.market_cap == 2247
    assert [tile.name for tile in technology.tiles[:2]] == ["Samsung", "000170"]
    assert {tile.currency for tile in technology.tiles} == {"KRW"}
    assert technology.tiles[0].change_percent == pytest.approx(0.20)
    assert (other.name, other.tiles[0].ticker, other.tiles[0].name) == (
        "Other",
        "006120",
        "Other Co",
    )
    provider_symbols = (
        "005930.KS",
        *(f"{code}.KQ" for code in expected[1:]),
        "006120.KS",
    )
    assert seen.quotes == [provider_symbols]
    assert store.get_market_universe("KR").built_at == KR_OPEN
    assert store.get_market_universe("US") is None


def test_korean_session_and_quote_cache_are_independent_of_us(fake_sources):
    clock = SimpleNamespace(now=KR_OPEN - timedelta(minutes=1))
    seen = fake_sources([], {}, {"005930.KS": [95, 100, 110], "BRK-B": [80, 90, 100]})
    store = InMemoryPortfolioStore()
    store.upsert_market_universe(StoredMarketUniverse("KR", clock.now, (SAMSUNG,)))
    store.upsert_market_universe(StoredMarketUniverse("US", clock.now, (BRK,)))
    service = MarketMapService(store, now=lambda: clock.now)

    assert not service.fetch_map("KR").is_open
    us_before_open = service.fetch_map("US")
    assert not us_before_open.is_open
    clock.now = KR_OPEN
    kr_at_open = service.fetch_map("KR")
    assert kr_at_open.is_open and kr_at_open.as_of == KR_OPEN
    assert service.fetch_map("US") == us_before_open

    clock.now += timedelta(minutes=4, seconds=59)
    assert service.fetch_map("KR") == kr_at_open
    clock.now += timedelta(seconds=1)
    kr_refreshed = service.fetch_map("KR")
    assert kr_refreshed.as_of == clock.now
    clock.now = KR_OPEN + timedelta(hours=6, minutes=30)
    kr_closed = service.fetch_map("KR")
    assert not kr_closed.is_open and kr_closed.as_of == kr_refreshed.as_of

    clock.now = OPEN
    assert service.fetch_map("US").is_open
    assert service.fetch_map("KR") == kr_closed
    clock.now = KR_OPEN + timedelta(days=1)
    assert service.fetch_map("KR") == kr_closed
    clock.now = KR_OPEN + timedelta(days=3)
    assert service.fetch_map("KR").as_of == clock.now
    assert seen.quotes == [
        ("005930.KS",),
        ("BRK-B",),
        ("005930.KS",),
        ("005930.KS",),
        ("BRK-B",),
        ("005930.KS",),
    ]


def test_universe_build_reservation_and_retry_are_independent(
    monkeypatch, fake_sources
):
    clock = SimpleNamespace(now=KR_OPEN)
    seen = fake_sources([], {}, {"005930.KS": [95, 100, 110], "BRK-B": [90, 95, 105]})
    store = InMemoryPortfolioStore()
    old = KR_OPEN - timedelta(days=8)
    us_original = StoredMarketUniverse("US", old, (BRK,))
    store.upsert_market_universe(us_original)
    store.upsert_market_universe(StoredMarketUniverse("KR", old, (SAMSUNG,)))
    pending = []
    service = MarketMapService(store, now=lambda: clock.now, run_build=pending.append)
    seen.fail_wiki = True
    monkeypatch.setattr(market_map, "_build_kr_universe", lambda: (SAMSUNG,))

    for market in ("US", "US", "KR", "KR"):
        assert service.fetch_map(market).market == market
    assert len(pending) == 2
    pending.pop(0)()
    assert store.get_market_universe("US") == us_original
    assert service.fetch_map("US").market == "US"
    assert service.fetch_map("KR").market == "KR"
    assert len(pending) == 1
    pending.pop()()
    assert store.get_market_universe("KR").built_at == KR_OPEN
    assert service.fetch_map("US").market == "US"
    assert pending == []

    clock.now += timedelta(days=8)
    service.fetch_map("US")
    pending.pop()()
    service.fetch_map("KR")
    assert len(pending) == 1
    pending.pop()()
    assert store.get_market_universe("KR").built_at == clock.now


@pytest.mark.parametrize("fail_write", [False, True])
def test_failed_rebuild_retries_one_hour_after_failure(
    monkeypatch, fake_sources, fail_write
):
    clock = SimpleNamespace(now=OPEN)
    caps = {"BRK-B": 700}
    seen = fake_sources(
        [(BRK.ticker, BRK.name, BRK.sector, "901")], caps, {"BRK-B": [98, 100, 98]}
    )
    store = InMemoryPortfolioStore()
    original = StoredMarketUniverse("US", OPEN - timedelta(days=7), (BRK,))
    store.upsert_market_universe(original)
    pending = []
    service = MarketMapService(store, now=lambda: clock.now, run_build=pending.append)
    assert service.fetch_map("US").sectors[0].market_cap == BRK.market_cap
    assert pending == []

    clock.now += timedelta(seconds=1)
    assert service.fetch_map("US").sectors[0].market_cap == BRK.market_cap
    assert len(pending) == 1
    clock.now += timedelta(minutes=10)
    with monkeypatch.context() as patch:
        if fail_write:

            def unavailable(_):
                raise OSError("store unavailable")

            patch.setattr(store, "upsert_market_universe", unavailable)
        else:
            patch.setattr(seen, "fail_wiki", True)
        pending.pop()()
    assert seen.wiki == 1
    assert store.get_market_universe("US") == original

    clock.now += timedelta(minutes=59, seconds=59)
    assert service.fetch_map("US").sectors[0].market_cap == BRK.market_cap
    assert pending == []
    clock.now += timedelta(seconds=1)
    assert service.fetch_map("US").sectors[0].market_cap == BRK.market_cap
    assert len(pending) == 1
    pending.pop()()
    assert service.fetch_map("US").sectors[0].market_cap == 700
    assert seen.wiki == 2
    assert store.get_market_universe("US").built_at == clock.now


@pytest.mark.parametrize("has_universe", [False, True])
def test_market_map_requests_use_storage_while_daemon_builds(
    monkeypatch, fake_sources, has_universe
):
    clock = SimpleNamespace(now=OPEN)
    closes = {"BRK-B": [98, 100, 98]}
    seen = fake_sources(
        [(BRK.ticker, BRK.name, BRK.sector, "901")], {"BRK-B": 700}, closes
    )
    store = InMemoryPortfolioStore()
    original = StoredMarketUniverse("US", OPEN - timedelta(days=8), (BRK,))
    if has_universe:
        store.upsert_market_universe(original)
    started, release = Event(), Event()
    workers = []
    build_universe = market_map._build_us_universe

    def held_build():
        workers.append(current_thread())
        started.set()
        assert release.wait(5)
        return build_universe()

    monkeypatch.setattr(market_map, "_build_us_universe", held_build)
    token = "test-token-that-is-at-least-thirty-two-characters"
    app = create_app(
        settings=Settings("postgresql://unused", token, "test-server", "primary"),
        store=store,
        market_map_now=lambda: clock.now,
    )
    with TestClient(app) as api:

        def post_map():
            return api.post(
                "/v1/market-data/map",
                headers={"Authorization": f"Bearer {token}"},
                json={"market": "US"},
            )

        try:
            first = post_map()
            assert started.wait(5)
            assert workers[0].daemon
            clock.now += timedelta(minutes=5)
            closes["BRK-B"][-1] = 105
            with ThreadPoolExecutor(max_workers=2) as executor:
                calls = [executor.submit(post_map) for _ in range(2)]
                later = [call.result(timeout=5) for call in calls]
            if has_universe:
                assert first.status_code == 200
                assert first.json()["sectors"][0]["tiles"][0]["price"] == 98
                for response in later:
                    assert response.status_code == 200
                    sector = response.json()["sectors"][0]
                    assert sector["marketCap"] == BRK.market_cap
                    assert sector["tiles"][0]["price"] == 105
                assert len(seen.quotes) == 2
            else:
                for response in (first, *later):
                    assert response.status_code == 503
                    assert response.json() == {
                        "detail": "Market map data is unavailable."
                    }
                assert seen.quotes == []
            assert store.get_market_universe("US") == (
                original if has_universe else None
            )
        finally:
            release.set()
            for worker in workers:
                worker.join(timeout=5)
        assert len(workers) == 1
        assert not workers[0].is_alive()
        assert seen.wiki == 1
        response = post_map()
        assert response.status_code == 200
        assert response.json()["sectors"][0]["marketCap"] == 700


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
    service = MarketMapService(store, now=lambda: OPEN, run_build=lambda build: build())
    result = service.fetch_map("US")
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


def test_empty_quotes_while_closed_are_retried():
    quotes = [TossUnavailable("network"), {"247540": TossPrice(110, "KRW", KR_OPEN)}]

    def prices(_):
        result = quotes.pop(0)
        if isinstance(result, Exception):
            raise result
        return result

    toss = SimpleNamespace(prices=prices, stocks=lambda _: {"247540": "KOSDAQ"})
    store = InMemoryPortfolioStore()
    member = MarketUniverseMember("247540", "Stock", "배터리", 700)
    store.upsert_market_universe(StoredMarketUniverse("KR", KR_OPEN, (member,), "toss"))
    service = MarketMapService(
        store,
        toss=toss,
        now=lambda: KR_OPEN + timedelta(hours=12),
        previous_closes=lambda queries: dict.fromkeys(queries, 100),
    )

    assert service.fetch_map("KR").sectors == []
    recovered = service.fetch_map("KR")
    assert not recovered.is_open
    assert [tile.ticker for tile in recovered.sectors[0].tiles] == ["247540"]
    assert service.fetch_map("KR") == recovered
    assert quotes == []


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


@pytest.mark.parametrize("fail_quotes", [False, True])
def test_concurrent_requests_share_quote_refresh_and_failure(monkeypatch, fail_quotes):
    quote_started, waiter_joined, resume_quotes = Event(), Event(), Event()
    calls = []

    def held_download(symbols, **_):
        calls.append(symbols)
        if symbols == ["005930.KS"]:
            return frame({"005930.KS": [95, 100, 120]})
        quote_started.set()
        assert resume_quotes.wait(5)
        if fail_quotes:
            raise OSError("quotes unavailable")
        return frame({"BRK-B": [95, 100, 110]})

    class ObservedFuture(Future):
        def result(self, timeout=None):
            waiter_joined.set()
            return super().result(timeout)

    monkeypatch.setattr(market_map.yfinance, "download", held_download)
    monkeypatch.setattr(market_map, "Future", ObservedFuture)
    store = InMemoryPortfolioStore()
    store.upsert_market_universe(StoredMarketUniverse("US", OPEN, (BRK,)))
    store.upsert_market_universe(StoredMarketUniverse("KR", OPEN, (SAMSUNG,)))
    service = MarketMapService(store, now=lambda: OPEN)
    with ThreadPoolExecutor(max_workers=3) as executor:
        first = executor.submit(service.fetch_map, "US")
        assert quote_started.wait(5)
        second = executor.submit(service.fetch_map, "US")
        try:
            assert waiter_joined.wait(5)
            kr = executor.submit(service.fetch_map, "KR").result(timeout=5)
            assert kr.sectors[0].tiles[0].ticker == "005930"
        finally:
            resume_quotes.set()
        if fail_quotes:
            for call in (first, second):
                with pytest.raises(MarketDataUnavailable):
                    call.result(timeout=5)
        else:
            assert first.result(timeout=5) == second.result(timeout=5)
    assert calls == [["BRK-B"], ["005930.KS"]]
