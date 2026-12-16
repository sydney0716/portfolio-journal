import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/asset.dart';
import 'package:portfolio_journal/models/asset_price_history.dart';
import 'package:portfolio_journal/models/market_map.dart';
import 'package:portfolio_journal/models/performance_market_history.dart';
import 'package:portfolio_journal/models/portfolio_snapshot.dart';
import 'package:portfolio_journal/services/market_data_service.dart';
import 'package:portfolio_journal/services/portfolio_server_client.dart';

void main() {
  test(
    'loads adjusted ETFs and unadjusted FX alongside batched closes',
    () async {
      final api = _PerformanceApi();
      final service = CompositeMarketDataService(
        securitiesAndFx: ServerMarketDataService(api),
      );
      addTearDown(service.close);
      final start = DateTime.utc(2026, 5, 1);
      final assets = [
        for (var i = 0; i < 101; i++)
          Asset(
            ticker: 'ETF$i',
            name: '',
            type: AssetType.etf,
            market: 'KR',
            sector: '',
            currency: 'KRW',
          ),
      ];
      final result = await service.fetchPerformanceMarketHistory(
        assets,
        start: start,
      );
      expect(api.closesBatches.map((batch) => batch.assets.length), [100, 1]);
      expect(api.closesBatches.map((batch) => batch.start), [start, start]);
      expect(api.closesBatches.first.assets.first.market, 'KR');
      expect(
        api.requests,
        unorderedEquals([
          ('USD_KRW', 'indicator', 'ALL', '1d'),
          ('SPY', 'etf', 'ALL', '1d'),
          ('ONEQ', 'etf', 'ALL', '1d'),
          ('AGG', 'etf', 'ALL', '1d'),
        ]),
      );
      expect(result.usdKrw.single.close, 1340);
      expect(
        result.benchmarks.keys,
        unorderedEquals(PerformanceBenchmark.values),
      );
      expect(result.closes.length, 101);
    },
  );

  test('parses Upbit KRW crypto ticker payload fields', () {
    final quote = MarketQuote.fromUpbitJson({
      'market': 'KRW-BTC',
      'trade_price': 103500000,
      'acc_trade_volume_24h': 1234.5,
      'signed_change_rate': 0.025,
      'timestamp': 1780916400000,
    });

    expect(quote.symbol, 'KRW-BTC');
    expect(quote.currency, 'KRW');
    expect(quote.price, 103500000);
    expect(quote.dayChangePercent, 0.025);
    expect(quote.marketTime?.isUtc, isTrue);
  });

  test('normalizes BTC and ETH into Upbit KRW market symbols', () {
    expect(upbitMarketForSymbol('BTC'), 'KRW-BTC');
    expect(upbitMarketForSymbol('eth'), 'KRW-ETH');
    expect(upbitMarketForSymbol('KRW-BTC'), 'KRW-BTC');
  });

  test(
    'composite snapshot routes crypto to Upbit and keeps equity unsupported locally',
    () async {
      final upbit = _FakeUpbitMarketDataService({
        'KRW-BTC': MarketQuote(
          symbol: 'KRW-BTC',
          price: 103500000,
          currency: 'KRW',
          marketTime: DateTime.utc(2026, 6, 14),
        ),
      });
      final service = CompositeMarketDataService(upbit: upbit);

      final snapshot = await service.fetchSnapshot(const [
        Asset(
          ticker: 'AAPL',
          name: 'Apple',
          type: AssetType.stock,
          market: 'US',
          sector: 'Technology',
        ),
        Asset(
          ticker: 'BTC',
          name: 'Bitcoin',
          type: AssetType.crypto,
          market: 'Upbit',
          sector: 'Crypto',
          currency: 'KRW',
        ),
      ]);
      final quotes = snapshot.quotes;

      expect(upbit.requestedSymbols, ['BTC']);
      expect(quotes.keys, containsAll(['KRW-BTC', 'BTC']));
      expect(quotes.keys, isNot(contains('AAPL')));
    },
  );

  test('composite local snapshot reports missing USD FX as skipped', () async {
    final upbit = _FakeUpbitMarketDataService(const {});
    final service = CompositeMarketDataService(upbit: upbit);

    final snapshot = await service.fetchSnapshot(const [
      Asset(
        ticker: 'AAPL',
        name: 'Apple Inc.',
        type: AssetType.stock,
        market: 'US',
        sector: 'Technology',
        currency: 'USD',
      ),
    ]);

    expect(snapshot.quotes, isEmpty);
    expect(snapshot.exchangeRates, {'KRW': 1.0});
    expect(snapshot.exchangeRatesFreshness.status, DataFreshnessStatus.skipped);
    expect(snapshot.exchangeRatesFreshness.source, 'local-cache');
  });

  test('server provider maps yfinance quotes, FX, and indices', () async {
    final api = _FakeServerMarketDataApi();
    final service = ServerMarketDataService(api);

    final snapshot = await service.fetchSnapshot(const [
      Asset(
        ticker: 'AAPL',
        name: 'Apple Inc.',
        type: AssetType.stock,
        market: 'US',
        sector: 'Technology',
        currency: 'USD',
      ),
    ], includeIndices: true);

    expect(api.assets.single.ticker, 'AAPL');
    expect(api.includeExchangeRates, isTrue);
    expect(api.includeIndices, isTrue);
    expect(snapshot.quotes['AAPL']?.price, 200);
    expect(snapshot.exchangeRates['USD'], 1380);
    expect(snapshot.marketIndicators.single.id, 'SP500');
    expect(snapshot.source, 'yfinance');
  });

  test(
    'server ages Toss values by fetch time only without observation time',
    () async {
      final now = DateTime.now().toUtc();
      final old = now.subtract(const Duration(days: 4));
      for (final (source, asOf, fetchedAt, expected) in [
        ('toss', null, now, DataFreshnessStatus.fresh),
        ('toss', null, old, DataFreshnessStatus.stale),
        ('toss', old, now, DataFreshnessStatus.stale),
        ('toss', null, null, DataFreshnessStatus.unavailable),
        ('yfinance', null, now, DataFreshnessStatus.unavailable),
      ]) {
        final service = ServerMarketDataService(
          _FakeServerMarketDataApi(
            marketSnapshot: PortfolioServerMarketSnapshot.fromJson({
              'provider': 'toss',
              'quotes': [],
              'exchangeRates': {'KRW': 1, 'USD': 1400},
              'asOf': now.toIso8601String(),
              'fetchedAt': now.toIso8601String(),
              'failedSymbols': [],
              'indicators': [
                for (final (id, type) in [
                  ('KOSPI', 'equityIndex'),
                  ('KOSDAQ', 'equityIndex'),
                  ('USD_KRW', 'exchangeRate'),
                ])
                  {
                    'id': id,
                    'label': id,
                    'value': 1400,
                    'dayChangePercent': .01,
                    'type': type,
                    'source': source,
                    'asOf': asOf?.toIso8601String(),
                    'fetchedAt': fetchedAt?.toIso8601String(),
                  },
              ],
            }),
          ),
        );
        final snapshot = await service.fetchSnapshot([], includeIndices: true);
        expect(snapshot.exchangeRatesFreshness.status, expected);
        expect(snapshot.exchangeRatesFreshness.asOf, asOf);
        expect(snapshot.exchangeRatesFreshness.fetchedAt, fetchedAt);
        for (final indicator in snapshot.marketIndicators) {
          expect(
            indicator.isFreshAt(now),
            expected == DataFreshnessStatus.fresh,
          );
          expect(indicator.asOf, asOf);
          expect(indicator.fetchedAt, fetchedAt);
        }
      }
    },
  );

  test(
    'Toss FX without an indicator uses the server snapshot fetch time',
    () async {
      final fetchedAt = DateTime.now().toUtc();
      final service = ServerMarketDataService(
        _FakeServerMarketDataApi(
          marketSnapshot: PortfolioServerMarketSnapshot(
            provider: 'toss',
            quotes: const [],
            exchangeRates: const {'KRW': 1, 'USD': 1400},
            indicators: const [],
            asOf: fetchedAt.subtract(const Duration(days: 4)),
            fetchedAt: fetchedAt,
            failedSymbols: const [],
          ),
        ),
      );
      final snapshot = await service.fetchSnapshot([]);
      expect(snapshot.exchangeRatesFreshness.status, DataFreshnessStatus.fresh);
      expect(snapshot.exchangeRatesFreshness.asOf, isNull);
      expect(snapshot.exchangeRatesFreshness.fetchedAt, fetchedAt);
    },
  );

  test('server provider maps daily candle history and freshness', () async {
    final api = _FakeServerMarketDataApi();
    final service = ServerMarketDataService(api);
    const asset = Asset(
      ticker: 'NVDA',
      name: 'NVIDIA Corp.',
      type: AssetType.stock,
      market: 'US',
      sector: 'Technology',
      currency: 'USD',
    );

    final history = await service.fetchHistory(
      asset,
      range: MarketHistoryRange.oneMonth,
    );

    expect(api.historyAsset?.ticker, 'NVDA');
    expect(api.historyRange, '1M');
    expect(api.historyInterval, '1d');
    expect(history.provider, 'yfinance');
    expect(history.providerSymbol, 'NVDA');
    expect(history.range, MarketHistoryRange.oneMonth);
    expect(history.interval, MarketHistoryInterval.oneDay);
    expect(history.freshness.status, DataFreshnessStatus.stale);
    expect(history.candles.map((candle) => candle.close), [184, 182]);
  });

  test('server provider treats cached candle history as non-problem', () async {
    final api = _FakeServerMarketDataApi(historyFreshnessStatus: 'cached');
    final service = ServerMarketDataService(api);
    const asset = Asset(
      ticker: 'NVDA',
      name: 'NVIDIA Corp.',
      type: AssetType.stock,
      market: 'US',
      sector: 'Technology',
      currency: 'USD',
    );

    final history = await service.fetchHistory(asset);

    expect(history.freshness.status, DataFreshnessStatus.cached);
    expect(history.freshness.isProblem, isFalse);
    expect(history.candles, isNotEmpty);
  });

  test('server provider rejects unknown candle freshness status', () async {
    final api = _FakeServerMarketDataApi(historyFreshnessStatus: 'warming');
    final service = ServerMarketDataService(api);
    const asset = Asset(
      ticker: 'NVDA',
      name: 'NVIDIA Corp.',
      type: AssetType.stock,
      market: 'US',
      sector: 'Technology',
      currency: 'USD',
    );

    await expectLater(
      service.fetchHistory(asset),
      throwsA(isA<FormatException>()),
    );
  });
}

class _FakeUpbitMarketDataService extends UpbitMarketDataService {
  _FakeUpbitMarketDataService(this.quotes);

  final Map<String, MarketQuote> quotes;
  final requestedSymbols = <String>[];

  @override
  Future<Map<String, MarketQuote>> fetchQuotes(Iterable<String> symbols) async {
    requestedSymbols.addAll(symbols);
    return {
      for (final entry in quotes.entries) entry.key: entry.value,
      for (final entry in quotes.entries)
        if (entry.key.startsWith('KRW-'))
          entry.key.split('-').last: entry.value,
    };
  }
}

class _FakeServerMarketDataApi implements PortfolioServerMarketDataApi {
  @override
  Future<MarketMap> fetchMarketMap(String market) => throw UnimplementedError();

  @override
  Future<List<Asset>> searchMarketAssets(String query) async => const [];

  _FakeServerMarketDataApi({
    this.historyFreshnessStatus = 'stale',
    this.marketSnapshot,
  });

  final PortfolioServerMarketSnapshot? marketSnapshot;

  List<PortfolioServerMarketAsset> assets = const [];
  bool? includeExchangeRates;
  bool? includeIndices;
  PortfolioServerMarketAsset? historyAsset;
  String? historyRange;
  String? historyInterval;
  final String historyFreshnessStatus;

  @override
  Future<PortfolioServerMarketSnapshot> fetchMarketData({
    required Iterable<PortfolioServerMarketAsset> assets,
    required bool includeExchangeRates,
    required bool includeIndices,
  }) async {
    this.assets = assets.toList();
    this.includeExchangeRates = includeExchangeRates;
    this.includeIndices = includeIndices;
    return marketSnapshot ??
        PortfolioServerMarketSnapshot(
          provider: 'yfinance',
          quotes: [
            PortfolioServerMarketQuote(
              symbol: 'AAPL',
              price: 200,
              currency: 'USD',
              dayChangePercent: 0.01,
              marketTime: DateTime.utc(2026, 7, 28),
            ),
          ],
          exchangeRates: const {'KRW': 1, 'USD': 1380},
          indicators: [
            PortfolioServerMarketIndicator(
              id: 'SP500',
              label: 'S&P 500',
              value: 6400,
              dayChangePercent: 0.005,
              type: 'equityIndex',
              source: 'yfinance',
              asOf: DateTime.utc(2026, 7, 28),
            ),
          ],
          asOf: DateTime.utc(2026, 7, 28),
          failedSymbols: const [],
        );
  }

  @override
  Future<PortfolioServerMarketHistory> fetchMarketHistory({
    required PortfolioServerMarketAsset asset,
    required String range,
    required String interval,
  }) async {
    historyAsset = asset;
    historyRange = range;
    historyInterval = interval;
    return PortfolioServerMarketHistory(
      provider: 'yfinance',
      providerSymbol: asset.ticker,
      interval: interval,
      range: range,
      currency: asset.currency,
      adjusted: true,
      asOf: DateTime.utc(2026, 8, 8),
      freshness: PortfolioServerMarketHistoryFreshness(
        status: historyFreshnessStatus,
        asOf: DateTime.utc(2026, 8, 7),
        message: historyFreshnessStatus == 'stale'
            ? 'History cache is stale.'
            : null,
      ),
      candles: [
        PortfolioServerMarketCandle(
          time: DateTime.utc(2026, 8, 6),
          open: 180,
          high: 185,
          low: 178,
          close: 184,
          volume: 12345678,
        ),
        PortfolioServerMarketCandle(
          time: DateTime.utc(2026, 8, 7),
          open: 184,
          high: 186,
          low: 181,
          close: 182,
          volume: 11234567,
        ),
      ],
      failedSymbols: const [],
    );
  }
}

class _PerformanceApi extends _FakeServerMarketDataApi
    implements PortfolioServerClosesApi {
  final requests = <(String, String, String, String)>[];
  final closesBatches =
      <({List<PortfolioServerMarketAsset> assets, DateTime start})>[];

  @override
  Future<Map<String, List<DailyClose>>> fetchDailyCloses({
    required List<PortfolioServerMarketAsset> assets,
    required DateTime start,
  }) async {
    closesBatches.add((assets: assets, start: start));
    return {for (final asset in assets) asset.ticker: []};
  }

  @override
  Future<PortfolioServerMarketHistory> fetchMarketHistory({
    required PortfolioServerMarketAsset asset,
    required String range,
    required String interval,
  }) async {
    requests.add((asset.ticker, asset.type, range, interval));
    final fx = asset.type == 'indicator';
    final close = fx ? 1340.0 : 100.0;
    return PortfolioServerMarketHistory(
      provider: 'yfinance',
      providerSymbol: asset.ticker,
      interval: interval,
      range: range,
      currency: asset.currency,
      adjusted: !fx,
      asOf: DateTime.utc(2026, 7, 1),
      freshness: const PortfolioServerMarketHistoryFreshness(status: 'cached'),
      candles: [
        PortfolioServerMarketCandle(
          time: DateTime.utc(2026, 7, 1),
          open: close,
          high: close,
          low: close,
          close: close,
        ),
      ],
      failedSymbols: const [],
    );
  }
}
