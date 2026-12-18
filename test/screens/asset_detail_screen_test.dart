import 'package:flutter/gestures.dart';
import 'package:portfolio_journal/charts/asset_price_history_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/investment_repository.dart';
import 'package:portfolio_journal/screens/asset_detail_screen.dart';
import 'package:portfolio_journal/theme/app_theme.dart';

import '../support/mock_investment_repository.dart';
import '../transaction_test_helpers.dart';

const _apple = Asset(
  ticker: 'AAPL',
  name: 'Apple Inc.',
  type: AssetType.stock,
  market: 'US',
  sector: 'Technology',
  currency: 'USD',
);

const _microsoft = Asset(
  ticker: 'MSFT',
  name: 'Microsoft Corp.',
  type: AssetType.stock,
  market: 'US',
  sector: 'Technology',
  currency: 'USD',
);

const _usdCash = Asset(
  ticker: 'USD',
  name: 'US dollar',
  type: AssetType.cash,
  market: 'US',
  sector: 'Cash',
  currency: 'USD',
);

const _krwCash = Asset(
  ticker: 'KRW',
  name: 'Korean won',
  type: AssetType.cash,
  market: 'KR',
  sector: 'Cash',
  currency: 'KRW',
);

void main() {
  for (final status in [DataFreshnessStatus.stale, DataFreshnessStatus.fresh]) {
    testWidgets('asset market value marker with ${status.label} prices', (
      tester,
    ) async {
      final repository = _AssetDetailRepository(
        holdings: const [
          Holding(
            asset: _apple,
            quantity: 4,
            averagePrice: 100,
            latestPrice: 125,
          ),
        ],
        transactions: const [],
        priceFreshness: DataFreshness(status: status),
      );

      await _pumpAssetDetail(tester, repository);

      final marker = find.byKey(const Key('valuation-stale-marker'));
      final label = find.text('Market value');
      expect(label, findsOneWidget);
      if (status == DataFreshnessStatus.fresh) {
        expect(marker, findsNothing);
      } else {
        expect(
          find.descendant(of: marker, matching: find.text('Stale')),
          findsOneWidget,
        );
        expect(
          tester.getTopLeft(marker).dx,
          greaterThan(tester.getTopRight(label).dx),
        );
        expect(
          tester.getTopLeft(marker).dy,
          lessThan(tester.getBottomLeft(label).dy),
        );
      }
    });
  }

  testWidgets('asset without a position has no valuation marker', (
    tester,
  ) async {
    final repository = _AssetDetailRepository(
      holdings: const [
        Holding(
          asset: _microsoft,
          quantity: 1,
          averagePrice: 200,
          latestPrice: 250,
        ),
      ],
      transactions: const [],
      priceFreshness: const DataFreshness(status: DataFreshnessStatus.stale),
    );

    await _pumpAssetDetail(tester, repository);

    expect(find.text('No current position'), findsOneWidget);
    expect(find.byKey(const Key('valuation-stale-marker')), findsNothing);
  });

  testWidgets(
    'asset page shows chart, position summary, and filtered activity',
    (tester) async {
      final repository = _AssetDetailRepository(
        holdings: const [
          Holding(
            asset: _apple,
            quantity: 4,
            averagePrice: 100,
            latestPrice: 125,
          ),
        ],
        transactions: [
          testTransaction(
            id: 'apple-old',
            asset: _apple,
            type: TransactionType.buy,
            date: DateTime(2026, 1, 2),
            quantity: 5,
            price: 100,
            memo: 'Opened the position.',
          ),
          testTransaction(
            id: 'unrelated',
            asset: _microsoft,
            type: TransactionType.buy,
            date: DateTime(2026, 8, 1),
            quantity: 1,
            price: 200,
            memo: 'Must not appear.',
          ),
          testTransaction(
            id: 'apple-new',
            asset: _apple,
            type: TransactionType.sell,
            date: DateTime(2026, 7, 1),
            quantity: 1,
            price: 130,
            memo: 'Trimmed the position.',
          ),
        ],
      );

      await _pumpAssetDetail(tester, repository);

      expect(find.text('Asset details'), findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('asset-detail-appbar-name')))
            .data,
        'Apple Inc.',
      );
      expect(find.byKey(const Key('asset-detail-top-row')), findsOneWidget);
      expect(
        find.byKey(const Key('asset-price-history-placeholder')),
        findsOneWidget,
      );
      expect(find.text('Price history unavailable'), findsOneWidget);
      expect(find.text('AAPL'), findsWidgets);
      final summary = find.byKey(const Key('asset-current-position-summary'));
      expect(summary, findsOneWidget);
      expect(
        find.descendant(of: summary, matching: find.text('Market value')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('asset-position-market-value')))
            .data,
        r'$500.00',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('asset-position-unrealized-pnl')),
            )
            .data,
        r'+$100.00',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('asset-position-unrealized-pnl-percent')),
            )
            .data,
        '+25.0%',
      );
      expect(
        find.descendant(of: summary, matching: find.text('Quantity')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: summary, matching: find.text('Avg cost')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: summary, matching: find.text('Latest price')),
        findsNothing,
      );
      expect(find.text('Must not appear.'), findsNothing);
      expect(find.byKey(const Key('asset-edit-profile')), findsOneWidget);

      final newer = find.byKey(const Key('asset-transaction-apple-new'));
      final older = find.byKey(const Key('asset-transaction-apple-old'));
      expect(newer, findsOneWidget);
      expect(older, findsOneWidget);
      expect(
        tester.getTopLeft(newer).dy,
        lessThan(tester.getTopLeft(older).dy),
      );
    },
  );

  testWidgets(
    'position weight includes cash in both currencies and ranks holdings',
    (tester) async {
      final repository = _AssetDetailRepository(
        holdings: const [
          Holding(
            asset: _apple,
            quantity: 2,
            averagePrice: 80,
            latestPrice: 100,
            dayChangePercent: .25,
          ),
          Holding(
            asset: _microsoft,
            quantity: 4,
            averagePrice: 80,
            latestPrice: 100,
          ),
        ],
        transactions: const [],
        cash: const {'KRW': 140000, 'USD': 300},
      );
      await _pumpAssetDetail(tester, repository);
      expect(find.text('20.0%'), findsOneWidget);
      expect(find.text('#2 of 2'), findsOneWidget);
      expect(find.text('₩280,000'), findsOneWidget);
      expect(find.text(r'+$20.00 (+25.0%)'), findsOneWidget);
    },
  );

  testWidgets('closed asset keeps identity and transaction history', (
    tester,
  ) async {
    final repository = _AssetDetailRepository(
      holdings: const [],
      transactions: [
        testTransaction(
          id: 'closed-buy',
          asset: _apple,
          type: TransactionType.buy,
          date: DateTime(2026, 6, 1),
          quantity: 2,
          price: 100,
          memo: '',
        ),
        testTransaction(
          id: 'closed-sale',
          asset: _apple,
          type: TransactionType.sell,
          date: DateTime(2026, 7, 1),
          quantity: 2,
          price: 130,
          memo: 'Closed the position.',
        ),
      ],
    );

    await _pumpAssetDetail(tester, repository, size: const Size(390, 900));

    expect(
      tester
          .widget<Text>(find.byKey(const Key('asset-detail-header-name')))
          .data,
      'Apple Inc.',
    );
    expect(find.text('No current position'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('asset-position-realized-pnl')))
          .data,
      r'+$60.00',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const Key('asset-position-quantity')))
          .data,
      '–',
    );
    expect(
      find.textContaining('transaction history remains available'),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('asset-transaction-closed-sale')),
      findsOneWidget,
    );
  });

  testWidgets('asset page has a useful empty transaction state', (
    tester,
  ) async {
    final repository = _AssetDetailRepository(
      holdings: const [],
      transactions: const [],
    );

    await _pumpAssetDetail(tester, repository);

    expect(find.text('No transactions for this asset'), findsOneWidget);
    expect(
      find.text('Ledger entries for this ticker will appear here.'),
      findsOneWidget,
    );
  });

  testWidgets('asset history includes transactions using it as linked asset', (
    tester,
  ) async {
    final repository = _AssetDetailRepository(
      holdings: const [],
      transactions: [
        testTransaction(
          id: 'krw-to-usd',
          asset: _usdCash,
          linkedAsset: _krwCash,
          type: TransactionType.exchange,
          date: DateTime(2026, 7, 10),
          quantity: 10,
          price: 1400,
          memo: 'Converted KRW to USD.',
        ),
      ],
    );

    await _pumpAssetDetail(tester, repository, asset: _krwCash);

    expect(
      find.byKey(const Key('asset-transaction-krw-to-usd')),
      findsOneWidget,
    );
    expect(find.text('Converted KRW to USD.'), findsOneWidget);
  });

  testWidgets('asset page renders candle history and switches ranges', (
    tester,
  ) async {
    final repository = _HistoryAssetDetailRepository(
      holdings: const [
        Holding(
          asset: _apple,
          quantity: 4,
          averagePrice: 100,
          latestPrice: 125,
        ),
      ],
      transactions: [
        testTransaction(
          id: 'apple-buy',
          asset: _apple,
          type: TransactionType.buy,
          date: DateTime(2026, 7, 1),
          quantity: 4,
          price: 100,
          memo: 'Position remains visible.',
        ),
      ],
    );

    await _pumpAssetDetail(tester, repository);

    expect(repository.historyRanges, [
      MarketHistoryRange.oneYear,
      MarketHistoryRange.all,
    ]);
    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(
      find.byKey(const Key('asset-price-history-placeholder')),
      findsNothing,
    );
    expect(find.byKey(const Key('asset-history-source')), findsNothing);
    expect(find.byKey(const Key('asset-history-freshness')), findsNothing);

    await tester.tap(find.text('1M'));
    await tester.pumpAndSettle();

    expect(repository.historyRanges, [
      MarketHistoryRange.oneYear,
      MarketHistoryRange.all,
    ]);
    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(
      find.byKey(const Key('asset-transaction-apple-buy')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(find.byKey(const Key('asset-detail-header-name')))
          .data,
      'Apple Inc.',
    );
  });

  testWidgets(
    'weekend trades share the next candle marker and notes use the time axis',
    (tester) async {
      final repo = _HistoryAssetDetailRepository(
        holdings: const [],
        transactions: [
          for (final (id, date, quantity) in [
            ('weekend-a', DateTime.utc(2026, 8, 8), 2.0),
            ('weekend-b', DateTime.utc(2026, 8, 7, 15, 30), 3.0),
          ])
            testTransaction(
              id: id,
              asset: _apple,
              date: date,
              quantity: quantity,
              price: 180,
            ),
        ],
      );
      await repo.saveNote(
        Note(
          id: 'note',
          asset: _apple,
          date: DateTime.utc(2026, 8, 8),
          title: 'Review the entry',
          body: '',
          tags: const [],
        ),
      );
      await _pumpAssetDetail(tester, repo);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      // The fourth candle is Monday, August 10. Both Saturday buys attach here.
      final buy = find.byKey(const ValueKey((3, PriceHistoryMarkerKind.buy)));
      expect(find.text('B'), findsOneWidget);
      await mouse.addPointer(location: tester.getCenter(buy));
      await mouse.moveTo(tester.getCenter(buy));
      await tester.pump();
      final tooltip = find.byKey(const Key('asset-chart-marker-tooltip'));
      for (final line in [r'Buy 2 @ $180.00', r'Buy 3 @ $180.00']) {
        expect(
          find.descendant(of: tooltip, matching: find.text(line)),
          findsOneWidget,
        );
      }

      final note = find.byKey(const ValueKey((3, PriceHistoryMarkerKind.note)));
      expect(tester.getCenter(note).dy, greaterThan(tester.getCenter(buy).dy));
      await mouse.moveTo(tester.getCenter(note));
      await tester.pump();
      expect(
        find.descendant(
          of: tooltip,
          matching: find.text('26-08-08 Review the entry'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('asset page keeps chart visible when returning to cached range', (
    tester,
  ) async {
    final repository = _HistoryAssetDetailRepository(
      holdings: const [
        Holding(
          asset: _apple,
          quantity: 4,
          averagePrice: 100,
          latestPrice: 125,
        ),
      ],
      transactions: const [],
      freshnessStatus: DataFreshnessStatus.cached,
    );

    await _pumpAssetDetail(tester, repository);

    expect(repository.historyRanges, [
      MarketHistoryRange.oneYear,
      MarketHistoryRange.all,
    ]);
    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(find.byKey(const Key('asset-price-history-error')), findsNothing);
    expect(find.byKey(const Key('asset-history-stale-warning')), findsNothing);
    expect(find.byKey(const Key('asset-history-freshness')), findsNothing);

    await tester.tap(find.text('1Y'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('6M'));
    await tester.pumpAndSettle();

    expect(repository.historyRanges, [
      MarketHistoryRange.oneYear,
      MarketHistoryRange.all,
    ]);
    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(find.byKey(const Key('asset-price-history-error')), findsNothing);
    expect(find.byKey(const Key('asset-history-stale-warning')), findsNothing);
    expect(find.byKey(const Key('asset-history-freshness')), findsNothing);
  });

  testWidgets('asset page shows stale candle freshness warning', (
    tester,
  ) async {
    final repository = _HistoryAssetDetailRepository(
      holdings: const [],
      transactions: const [],
      freshnessStatus: DataFreshnessStatus.stale,
      freshnessMessage: 'History cache is stale.',
    );

    await _pumpAssetDetail(tester, repository);

    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(find.byKey(const Key('asset-history-stale-warning')), findsNothing);
    expect(find.text('History cache is stale.'), findsNothing);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('asset-history-freshness')))
          .data,
      'Stale',
    );
  });

  testWidgets('asset page keeps local unsupported history as unavailable', (
    tester,
  ) async {
    final repository = _AssetDetailRepository(
      holdings: const [],
      transactions: const [],
    );

    await _pumpAssetDetail(tester, repository);

    expect(
      find.byKey(const Key('asset-price-history-placeholder')),
      findsOneWidget,
    );
    expect(find.text('Price history unavailable'), findsOneWidget);
    expect(find.text('Price history could not be loaded'), findsNothing);
    expect(find.byKey(const Key('asset-candle-chart')), findsNothing);
  });

  testWidgets('asset history error can retry without losing page data', (
    tester,
  ) async {
    final repository = _RetryHistoryAssetDetailRepository(
      holdings: const [
        Holding(
          asset: _apple,
          quantity: 4,
          averagePrice: 100,
          latestPrice: 125,
        ),
      ],
      transactions: [
        testTransaction(
          id: 'apple-buy',
          asset: _apple,
          type: TransactionType.buy,
          date: DateTime(2026, 7, 1),
          quantity: 4,
          price: 100,
          memo: 'Position remains visible.',
        ),
      ],
    );

    await _pumpAssetDetail(tester, repository);

    expect(find.byKey(const Key('asset-price-history-error')), findsOneWidget);
    expect(find.text('Price history could not be loaded'), findsOneWidget);
    expect(
      find.byKey(const Key('asset-transaction-apple-buy')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('asset-history-retry')));
    await tester.pumpAndSettle();

    expect(repository.historyReads, 3);
    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(
      find.byKey(const Key('asset-transaction-apple-buy')),
      findsOneWidget,
    );
  });

  testWidgets('asset settings shows catalog fields and saves only the note', (
    tester,
  ) async {
    final repository = _AssetDetailRepository(
      holdings: const [],
      transactions: const [],
    );
    await repository.saveAssetProfile(
      assetTicker: 'AAPL',
      nameOverride: 'Long-term Apple',
      sectorOverride: 'Platform technology',
      memo: 'Previous note.',
    );
    await _pumpAssetDetail(tester, repository);

    for (final key in const [
      Key('asset-detail-appbar-name'),
      Key('asset-detail-header-name'),
    ]) {
      expect(tester.widget<Text>(find.byKey(key)).data, 'Apple Inc.');
    }

    final settings = find.byKey(const Key('asset-edit-profile'));
    await tester.ensureVisible(settings);
    await tester.tap(settings);
    await tester.pumpAndSettle();
    final dialog = find.byKey(const Key('asset-settings-dialog'));
    for (final text in [
      'Type',
      'Stock',
      'Market',
      'US',
      'Currency',
      'USD',
      'Sector',
      'Technology',
      'Asset note',
    ]) {
      expect(
        find.descendant(of: dialog, matching: find.text(text)),
        findsOneWidget,
      );
    }
    for (final text in [
      'Display name',
      'From asset catalog',
      'Long-term Apple',
      'Platform technology',
    ]) {
      expect(find.text(text), findsNothing);
    }
    expect(find.textContaining('accounting data are read-only'), findsNothing);
    expect(find.textContaining('Leave blank'), findsNothing);
    expect(
      find.byKey(const Key('asset-profile-reset-overrides')),
      findsNothing,
    );

    const noteKey = Key('asset-profile-memo');
    expect(find.byType(TextFormField), findsOneWidget);
    expect(_fieldText(tester, noteKey), 'Previous note.');
    await tester.enterText(find.byKey(noteKey), 'Review · after earnings.');
    await tester.tap(find.byKey(const Key('asset-profile-save')));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);

    final profile = await repository.getAssetProfile('AAPL');
    expect(profile?.nameOverride, 'Long-term Apple');
    expect(profile?.sectorOverride, 'Platform technology');
    expect(profile?.memo, 'Review · after earnings.');
    expect(profile?.revision, 2);

    await tester.tap(settings);
    await tester.pumpAndSettle();
    expect(_fieldText(tester, noteKey), 'Review · after earnings.');
  });

  testWidgets('server cache settings dialog is readable but does not write', (
    tester,
  ) async {
    final repository = _ReadOnlyAssetDetailRepository(
      holdings: const [],
      transactions: const [],
    );
    await _pumpAssetDetail(tester, repository);

    await tester.tap(find.byKey(const Key('asset-edit-profile')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('asset-settings-dialog')), findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('asset-profile-memo')))
          .enabled,
      isFalse,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('asset-profile-save')))
          .onPressed,
      isNull,
    );
    expect(repository.profileWrites, 0);
  });
}

Future<void> _pumpAssetDetail(
  WidgetTester tester,
  _AssetDetailRepository repository, {
  Size size = const Size(1000, 1000),
  Asset asset = _apple,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: AssetDetailScreen(repository: repository, asset: asset),
    ),
  );
  await tester.pumpAndSettle();
}

String _fieldText(WidgetTester tester, Key key) {
  return tester.widget<TextFormField>(find.byKey(key)).controller!.text;
}

class _AssetDetailRepository extends MockInvestmentRepository {
  _AssetDetailRepository({
    required this.holdings,
    required this.transactions,
    this.priceFreshness,
    this.cash = const {'KRW': 0},
  }) : super.seeded();

  final List<Holding> holdings;
  final List<TransactionRecord> transactions;
  final DataFreshness? priceFreshness;
  final Map<String, double> cash;

  @override
  List<Asset> get allAssets => const [_apple, _microsoft, _usdCash, _krwCash];

  @override
  Future<PortfolioSnapshot> getSnapshot() async {
    return PortfolioSnapshot(
      holdings: holdings,
      cashBalances: cash,
      exchangeRates: const {'KRW': 1, 'USD': 1400},
      refreshedAt: DateTime(2026, 8, 1),
      priceFreshness: priceFreshness,
    );
  }

  @override
  Future<List<TransactionRecord>> getTransactions() async => transactions;
}

class _HistoryAssetDetailRepository extends _AssetDetailRepository {
  _HistoryAssetDetailRepository({
    required super.holdings,
    required super.transactions,
    this.freshnessStatus = DataFreshnessStatus.fresh,
    this.freshnessMessage,
  });

  final DataFreshnessStatus freshnessStatus;
  final String? freshnessMessage;
  final historyRanges = <MarketHistoryRange>[];

  @override
  Future<AssetPriceHistory> fetchAssetPriceHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) async {
    historyRanges.add(range);
    return _history(
      asset: asset,
      range: range,
      freshnessStatus: freshnessStatus,
      freshnessMessage: freshnessMessage,
    );
  }
}

class _RetryHistoryAssetDetailRepository extends _AssetDetailRepository {
  _RetryHistoryAssetDetailRepository({
    required super.holdings,
    required super.transactions,
  });

  int historyReads = 0;

  @override
  Future<AssetPriceHistory> fetchAssetPriceHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) async {
    historyReads += 1;
    if (historyReads == 1) {
      throw StateError('History server failed.');
    }
    return _history(asset: asset, range: range);
  }
}

class _ReadOnlyAssetDetailRepository extends _AssetDetailRepository {
  _ReadOnlyAssetDetailRepository({
    required super.holdings,
    required super.transactions,
  });

  int profileWrites = 0;

  @override
  RepositoryStorageStatus get storageStatus => const RepositoryStorageStatus(
    label: 'Server cache',
    isServerBacked: true,
    isReadOnlyCache: true,
  );

  @override
  Future<AssetProfile> saveAssetProfile({
    required String assetTicker,
    required String? nameOverride,
    required String? sectorOverride,
    required String memo,
  }) async {
    profileWrites += 1;
    return super.saveAssetProfile(
      assetTicker: assetTicker,
      nameOverride: nameOverride,
      sectorOverride: sectorOverride,
      memo: memo,
    );
  }
}

AssetPriceHistory _history({
  required Asset asset,
  required MarketHistoryRange range,
  DataFreshnessStatus freshnessStatus = DataFreshnessStatus.fresh,
  String? freshnessMessage,
}) {
  return AssetPriceHistory(
    asset: asset,
    range: range,
    interval: MarketHistoryInterval.oneDay,
    currency: asset.currency,
    provider: 'yfinance',
    providerSymbol: asset.ticker,
    adjusted: true,
    asOf: DateTime.utc(2026, 8, 8),
    freshness: DataFreshness(
      asOf: DateTime.utc(2026, 8, 8),
      source: 'yfinance',
      status: freshnessStatus,
      message: freshnessMessage,
    ),
    candles: [
      AssetPriceCandle(
        time: DateTime.utc(2026, 8, 5),
        open: 180,
        high: 185,
        low: 178,
        close: 184,
        volume: 12345678,
      ),
      AssetPriceCandle(
        time: DateTime.utc(2026, 8, 6),
        open: 184,
        high: 186,
        low: 181,
        close: 182,
        volume: 11234567,
      ),
      AssetPriceCandle(
        time: DateTime.utc(2026, 8, 7),
        open: 182,
        high: 188,
        low: 180,
        close: 187,
        volume: 13234567,
      ),
      AssetPriceCandle(
        time: DateTime.utc(2026, 8, 10),
        open: 187,
        high: 193,
        low: 185,
        close: 192,
        volume: 12111000,
      ),
    ],
  );
}
