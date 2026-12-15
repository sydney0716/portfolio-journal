import 'dart:async';

import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/investment_repository.dart';
import 'package:portfolio_journal/screens/settings_screen.dart';
import 'package:portfolio_journal/services/broker_import.dart';
import 'package:portfolio_journal/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/mock_investment_repository.dart';

void main() {
  testWidgets(
    'broker sync confirms the first replacement and shows skip details',
    (tester) async {
      final repository = _SettingsBrokerRepository();
      var successfulSyncs = 0;
      await tester.pumpWidget(
        _brokerSettings(repository, () => successfulSyncs++),
      );
      await tester.tap(find.text('Sync'));
      await tester.pump();
      expect(find.bySemanticsLabel('Syncing brokers'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.ancestor(
                of: find.bySemanticsLabel('Syncing brokers'),
                matching: find.byType(FilledButton),
              ),
            )
            .onPressed,
        isNull,
      );

      repository.fetched.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text('Replace all 3 transactions with broker history?'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Imported'), findsNothing);
      expect(successfulSyncs, 0);

      await tester.tap(find.text('Sync'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
      final result = find.text('Imported 4 · skipped 3 · mismatches 1');
      expect(result, findsOneWidget);
      expect(successfulSyncs, 1);

      await tester.tap(result);
      await tester.pumpAndSettle();
      expect(find.textContaining('Unsettled · 2'), findsOneWidget);
      expect(find.textContaining('Holdings mismatches'), findsOneWidget);
      expect(
        find.textContaining('PORT · ledger 2.0 · broker 3.0'),
        findsOneWidget,
      );
      expect(find.textContaining('Unpaired exchange rows · 1'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Sync'));
      await tester.pumpAndSettle();
      expect(find.text('Replace'), findsNothing);
      expect(successfulSyncs, 2);
    },
  );

  testWidgets('broker sync is disabled for offline storage', (tester) async {
    await tester.pumpWidget(
      _brokerSettings(_SettingsBrokerRepository(offline: true), () {}),
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Sync'))
          .onPressed,
      isNull,
    );
  });

  testWidgets('broker sync shows a validation failure without success', (
    tester,
  ) async {
    final repository = _SettingsBrokerRepository()
      ..error = const BrokerImportException(
        '2026-08-15 · PORT: Insufficient inventory.',
      );
    repository.fetched.complete();
    await tester.pumpWidget(
      _brokerSettings(repository, () => fail('Unexpected success')),
    );
    await tester.tap(find.text('Sync'));
    await tester.pumpAndSettle();
    expect(
      find.text('2026-08-15 · PORT: Insufficient inventory.'),
      findsOneWidget,
    );
    expect(find.textContaining('Imported'), findsNothing);
  });

  testWidgets('settings refresh shows failed outcome instead of success', (
    tester,
  ) async {
    final repository = _SettingsRefreshRepository();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: SettingsScreen(
            repository: repository,
            showStatusChip: true,
            onShowStatusChipChanged: (_) {},
            twoLineCompactHoldings: true,
            onTwoLineCompactHoldingsChanged: (_) {},
            refreshPreferences: const MarketRefreshPreferences(),
            onRefreshPreferencesChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('settings-refresh-button')));
    await tester.pumpAndSettle();

    expect(repository.refreshCount, 1);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('Latest price refresh failed.'), findsOneWidget);
    expect(find.textContaining('Server quote refresh failed'), findsNothing);
    expect(find.textContaining('cached data'), findsNothing);
    expect(find.textContaining('Latest prices refreshed'), findsNothing);
    expect(find.text('Refresh state'), findsOneWidget);
  });

  testWidgets('settings exposes one-hour defaults by market category', (
    tester,
  ) async {
    MarketRefreshPreferences? changedPreferences;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: SettingsScreen(
            repository: MockInvestmentRepository.seeded(),
            showStatusChip: true,
            onShowStatusChipChanged: (_) {},
            twoLineCompactHoldings: true,
            onTwoLineCompactHoldingsChanged: (_) {},
            refreshPreferences: const MarketRefreshPreferences(),
            onRefreshPreferencesChanged: (preferences) {
              changedPreferences = preferences;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final category in MarketDataCategory.values) {
      final dropdown = tester.widget<DropdownButton<MarketRefreshInterval>>(
        find.byKey(Key('settings-refresh-interval-${category.name}')),
      );
      expect(dropdown.value, MarketRefreshInterval.oneHour);
    }

    final cryptoDropdown = tester.widget<DropdownButton<MarketRefreshInterval>>(
      find.byKey(const Key('settings-refresh-interval-crypto')),
    );
    cryptoDropdown.onChanged!(MarketRefreshInterval.fifteenMinutes);

    expect(changedPreferences?.crypto, MarketRefreshInterval.fifteenMinutes);
    expect(changedPreferences?.securities, MarketRefreshInterval.oneHour);
    expect(changedPreferences?.fx, MarketRefreshInterval.oneHour);
  });
}

class _SettingsRefreshRepository extends MockInvestmentRepository {
  _SettingsRefreshRepository() : super.seeded();

  int refreshCount = 0;

  @override
  Future<PortfolioSnapshot> refresh() async {
    refreshCount += 1;
    final snapshot = await getSnapshot();
    final outcome = RefreshOutcome.failed(
      attemptedAt: DateTime.utc(2026, 6, 1, 9, 45),
      source: 'server-cache',
      message: 'Server quote refresh failed.',
    );
    return snapshot.copyWith(
      refreshOutcome: outcome,
      priceFreshness: outcome.toPriceFreshness(
        asOf: snapshot.priceFreshness.asOf,
      ),
    );
  }
}

Widget _brokerSettings(
  InvestmentRepository repository,
  VoidCallback onSynced,
) => MaterialApp(
  theme: AppTheme.dark(),
  home: Scaffold(
    body: SettingsScreen(
      repository: repository,
      showStatusChip: true,
      onShowStatusChipChanged: (_) {},
      twoLineCompactHoldings: true,
      onTwoLineCompactHoldingsChanged: (_) {},
      refreshPreferences: const MarketRefreshPreferences(),
      onRefreshPreferencesChanged: (_) {},
      onBrokerSynced: onSynced,
    ),
  ),
);

class _SettingsBrokerRepository extends MockInvestmentRepository {
  _SettingsBrokerRepository({this.offline = false}) : super.seeded();

  final bool offline;
  final fetched = Completer<void>();
  bool imported = false;
  BrokerImportException? error;

  @override
  RepositoryStorageStatus get storageStatus => RepositoryStorageStatus(
    label: offline ? 'Offline server cache' : 'Server',
    isServerBacked: true,
    isReadOnlyCache: offline,
  );

  @override
  Future<BrokerSyncResult?> syncBrokers({
    required Future<bool> Function(int transactionCount) confirmReplacement,
  }) async {
    await fetched.future;
    if (error case final error?) throw error;
    if (!imported && !await confirmReplacement(3)) return null;
    imported = true;
    return const BrokerSyncResult(
      imported: 4,
      holdingsMismatches: [
        (ticker: 'PORT', ledgerQuantity: 2.0, brokerQuantity: 3.0),
      ],
      skipped: {
        BrokerSkipReason.unsettled: 2,
        BrokerSkipReason.unpairedExchange: 1,
      },
    );
  }
}
