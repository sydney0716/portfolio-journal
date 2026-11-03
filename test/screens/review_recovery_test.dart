import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/charts/portfolio_heatmap.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/investment_repository.dart';
import 'package:portfolio_journal/screens/app_shell.dart';
import 'package:portfolio_journal/screens/asset_detail_screen.dart';
import 'package:portfolio_journal/screens/transactions_screen.dart';
import 'package:portfolio_journal/services/display_preferences_store.dart';
import 'package:portfolio_journal/theme/app_theme.dart';

import '../support/memory_refresh_preferences_store.dart';
import '../support/mock_investment_repository.dart';

void main() {
  testWidgets(
    'destination selection and automatic refresh preserve heatmap choice',
    (tester) async {
      final repository = _RefreshRepository();
      final store = MemoryRefreshPreferencesStore(
        preferences: MarketRefreshPreferences(
          securities: MarketRefreshInterval.manual,
          fx: MarketRefreshInterval.manual,
        ),
      );
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: AppShell(
            repository: repository,
            refreshPreferencesStore: store,
            initialRefreshPreferences: store.preferences,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('P/L'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Portfolio holdings'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Dashboard overview'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SegmentedButton<PortfolioHeatmapMetric>>(
              find.byType(SegmentedButton<PortfolioHeatmapMetric>),
            )
            .selected
            .single,
        PortfolioHeatmapMetric.gainLoss,
      );
      repository.pending.complete();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(repository.refreshes, 1);
      expect(
        tester
            .widget<SegmentedButton<PortfolioHeatmapMetric>>(
              find.byType(SegmentedButton<PortfolioHeatmapMetric>),
            )
            .selected
            .single,
        PortfolioHeatmapMetric.gainLoss,
      );
    },
  );

  testWidgets(
    'journal save failure retains note rationale tags and assessment',
    (tester) async {
      final repository = _FailingJournalRepository();
      final transaction = (await repository.getTransactions()).first;
      await _pump(tester, TransactionsScreen(repository: repository));
      await tester.tap(
        find.byKey(Key('transaction-journal-button-${transaction.id}')),
      );
      await tester.pumpAndSettle();
      for (final pair in {
        'note': 'Draft note',
        'rationale': 'Quality business',
        'tags': 'review, quality',
        'assessment': 'Review next quarter',
      }.entries) {
        final field = find.byKey(Key('transaction-journal-${pair.key}-field'));
        await tester.ensureVisible(field);
        await tester.enterText(field, pair.value);
      }
      await tester.tap(
        find.byKey(const Key('transaction-journal-save-button')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('transaction-journal-note-field')),
            )
            .controller!
            .text,
        'Draft note',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('transaction-journal-rationale-field')),
            )
            .controller!
            .text,
        'Quality business',
      );
      expect(find.byKey(const Key('journal-save-error')), findsOneWidget);
      repository.fail = false;
      await tester.tap(
        find.byKey(const Key('transaction-journal-save-button')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      final saved = (await repository.getEntries()).firstWhere(
        (entry) => entry.transactionId == transaction.id,
      );
      expect(saved.investmentRationale, 'Quality business');
      expect(saved.tags, ['review', 'quality']);
      expect(saved.postTradeEvaluation, 'Review next quarter');
    },
  );

  testWidgets(
    'offline journal exposes complete content without allowing writes',
    (tester) async {
      final repository = _OfflineRepository();
      final transaction = (await repository.getTransactions()).first;
      await _pump(tester, TransactionsScreen(repository: repository));
      await tester.tap(
        find.byKey(Key('transaction-journal-button-${transaction.id}')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Offline · read-only journal'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('transaction-journal-note-field')),
            )
            .readOnly,
        isTrue,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const Key('transaction-journal-save-button')),
            )
            .onPressed,
        isNull,
      );
      expect(find.text('Gross amount'), findsOneWidget);
      expect(find.text('Cash impact'), findsOneWidget);
      expect(repository.writes, 0);
    },
  );

  testWidgets('transaction load can retry after transient failure', (
    tester,
  ) async {
    final repository = _RetryRepository();
    await _pump(tester, TransactionsScreen(repository: repository));
    expect(find.text('Could not load transactions'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load transactions'), findsNothing);
    expect(find.byType(DataTable), findsOneWidget);
  });

  testWidgets('asset profile failed write preserves draft and can retry', (
    tester,
  ) async {
    final repository = _FailingProfileRepository();
    final asset = repository.allAssets.first;
    await _pump(
      tester,
      AssetDetailScreen(repository: repository, asset: asset),
    );
    await tester.tap(find.byKey(const Key('asset-edit-profile')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('asset-name-override')),
      'My retained name',
    );
    await tester.tap(find.byKey(const Key('asset-profile-save')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('asset-name-override')))
          .controller!
          .text,
      'My retained name',
    );
    expect(find.byKey(const Key('profile-save-error')), findsOneWidget);
    repository.fail = false;
    await tester.tap(find.byKey(const Key('asset-profile-save')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      (await repository.getAssetProfile(asset.ticker))!.nameOverride,
      'My retained name',
    );
  });

  testWidgets(
    'pending range replaces retained chart with honest loading state',
    (tester) async {
      final repository = _HistoryRepository();
      await _pump(
        tester,
        AssetDetailScreen(
          repository: repository,
          asset: repository.allAssets.first,
        ),
      );
      expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
      await tester.tap(find.text('1M'));
      await tester.pump();
      expect(
        find.byKey(const Key('asset-price-history-loading')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('asset-candle-chart')), findsNothing);
      repository.pending.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('asset-history-retry')), findsOneWidget);
    },
  );

  testWidgets('asset recent transactions link opens complete ticker history', (
    tester,
  ) async {
    final repository = MockInvestmentRepository.seeded();
    await _pump(
      tester,
      AssetDetailScreen(
        repository: repository,
        asset: repository.allAssets.first,
      ),
    );
    await tester.ensureVisible(
      find.byKey(const Key('asset-view-all-transactions')),
    );
    await tester.tap(find.byKey(const Key('asset-view-all-transactions')));
    await tester.pumpAndSettle();
    expect(find.byType(TransactionsScreen), findsOneWidget);
    expect(
      tester
          .widget<TransactionsScreen>(find.byType(TransactionsScreen))
          .initialTicker,
      repository.allAssets.first.ticker,
    );
  });

  testWidgets('display choices persist through a new shell', (tester) async {
    final displayStore = MemoryDisplayPreferencesStore();
    final preferences = MemoryRefreshPreferencesStore(
      preferences: const MarketRefreshPreferences(
        crypto: MarketRefreshInterval.manual,
        securities: MarketRefreshInterval.manual,
        fx: MarketRefreshInterval.manual,
      ),
    );
    final repository = MockInvestmentRepository.seeded();
    Widget shell(Key key) => MaterialApp(
      theme: AppTheme.dark(),
      home: AppShell(
        key: key,
        repository: repository,
        refreshPreferencesStore: preferences,
        initialRefreshPreferences: preferences.preferences,
        displayPreferencesStore: displayStore,
        initialDisplayPreferences: displayStore.preferences,
      ),
    );
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(shell(const ValueKey(1)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('App settings and status'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(displayStore.preferences.showStatusChip, isFalse);
    await tester.pumpWidget(shell(const ValueKey(2)));
    await tester.pumpAndSettle();
    expect(find.text('Local'), findsNothing);
  });

  testWidgets('journal tag and rating filters use saved journal fields', (
    tester,
  ) async {
    await _pump(
      tester,
      TransactionsScreen(repository: MockInvestmentRepository.seeded()),
    );
    await tester.tap(find.byKey(const Key('transaction-filter-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('transaction-filter-tag')),
      'semiconductor',
    );
    await tester.tap(find.byKey(const Key('transaction-filter-apply-button')));
    await tester.pumpAndSettle();
    expect(find.text('1-1 of 1'), findsOneWidget);
    expect(find.text('NVDA'), findsOneWidget);
    await tester.tap(find.byKey(const Key('transaction-filter-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('transaction-filter-rating')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bad').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('transaction-filter-apply-button')));
    await tester.pumpAndSettle();
    expect(find.text('No matching entries'), findsOneWidget);
  });

  testWidgets(
    'compact journal remains scrollable at 200 percent text with keyboard',
    (tester) async {
      final repository = _FailingJournalRepository();
      final transaction = (await repository.getTransactions()).first;
      await tester.binding.setSurfaceSize(const Size(390, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _pump(tester, TransactionsScreen(repository: repository), scale: 2);
      await tester.ensureVisible(
        find.byKey(Key('transaction-journal-button-${transaction.id}')),
      );
      await tester.tap(
        find.byKey(Key('transaction-journal-button-${transaction.id}')),
      );
      await tester.pumpAndSettle();
      final field = find.byKey(const Key('transaction-journal-note-field'));
      await tester.ensureVisible(field);
      await tester.enterText(field, 'Draft with keyboard');
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('transaction-journal-save-button')),
      );
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  double scale = 1,
}) async {
  if (scale == 1) {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(body: child),
    ),
  );
  await tester.pumpAndSettle();
}

class _RefreshRepository extends MockInvestmentRepository
    implements MarketDataRefreshRepository {
  _RefreshRepository() : super.seeded();
  int refreshes = 0;
  final pending = Completer<void>();
  @override
  Future<PortfolioSnapshot> refreshMarketData({
    Set<MarketDataCategory> categories = allMarketDataCategories,
  }) async {
    refreshes++;
    await pending.future;
    return getSnapshot();
  }
}

class _FailingJournalRepository extends MockInvestmentRepository {
  _FailingJournalRepository() : super.seeded();
  bool fail = true;
  @override
  Future<void> saveEntry(TradeJournalEntry entry) async {
    if (fail) throw StateError('write failed');
    await super.saveEntry(entry);
  }
}

class _OfflineRepository extends MockInvestmentRepository
    implements RepositoryStorageStatusProvider {
  _OfflineRepository() : super.seeded();
  int writes = 0;
  @override
  RepositoryStorageStatus get storageStatus => const RepositoryStorageStatus(
    label: 'Offline',
    detail: 'Read only',
    isReadOnlyCache: true,
    isServerBacked: true,
  );
  @override
  Future<void> saveEntry(TradeJournalEntry entry) async {
    writes++;
  }
}

class _RetryRepository extends MockInvestmentRepository {
  _RetryRepository() : super.seeded();
  bool first = true;
  @override
  Future<List<TransactionRecord>> getTransactions() async {
    if (first) {
      first = false;
      throw StateError('offline');
    }
    return super.getTransactions();
  }
}

class _FailingProfileRepository extends MockInvestmentRepository {
  _FailingProfileRepository() : super.seeded();
  bool fail = true;
  @override
  Future<AssetProfile> saveAssetProfile({
    required String assetTicker,
    required String? nameOverride,
    required String? sectorOverride,
    required String memo,
  }) async {
    if (fail) throw StateError('write failed');
    return super.saveAssetProfile(
      assetTicker: assetTicker,
      nameOverride: nameOverride,
      sectorOverride: sectorOverride,
      memo: memo,
    );
  }
}

class _HistoryRepository extends MockInvestmentRepository
    implements AssetPriceHistoryRepository {
  _HistoryRepository() : super.seeded();
  final pending = Completer<AssetPriceHistory>();
  @override
  Future<AssetPriceHistory> fetchAssetPriceHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) async {
    if (range == MarketHistoryRange.oneMonth) return pending.future;
    return AssetPriceHistory(
      asset: asset,
      range: range,
      interval: interval,
      currency: asset.currency,
      freshness: DataFreshness(
        source: 'fixture',
        status: DataFreshnessStatus.fresh,
        asOf: DateTime.utc(2026, 11, 3),
      ),
      candles: [
        AssetPriceCandle(
          time: DateTime.utc(2026, 11, 3),
          open: 10,
          high: 12,
          low: 9,
          close: 11,
          volume: 1,
        ),
      ],
    );
  }
}
