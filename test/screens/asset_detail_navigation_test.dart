import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/app/investment_app.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/services/display_preferences_store.dart';
import '../support/memory_refresh_preferences_store.dart';

import '../support/mock_investment_repository.dart';

void main() {
  testWidgets(
    'AppShell asset navigation is read-only and Back preserves dashboard state',
    (tester) async {
      final repository = _WriteTrackingRepository();
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        InvestmentApp(
          repository: repository,
          refreshPreferencesStore: MemoryRefreshPreferencesStore(
            preferences: const MarketRefreshPreferences(
              crypto: MarketRefreshInterval.manual,
              securities: MarketRefreshInterval.manual,
              fx: MarketRefreshInterval.manual,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Value'));
      await tester.pumpAndSettle();
      expect(_dashboardTable(tester).sortAscending, isTrue);

      await tester.ensureVisible(find.text('Apple Inc.'));
      await tester.tap(find.text('Apple Inc.'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('asset-detail-top-row')), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('asset-detail-appbar-name')))
            .data,
        'Apple Inc.',
      );
      expect(repository.ledgerWrites, 0);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      expect(find.text('Dashboard'), findsWidgets);
      expect(_dashboardTable(tester).sortAscending, isTrue);
      expect(repository.ledgerWrites, 0);
    },
  );

  testWidgets('charts share range and indicators after relaunch', (
    tester,
  ) async {
    final store = MemoryDisplayPreferencesStore();
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    Future<void> launch() async {
      await tester.pumpWidget(
        InvestmentApp(
          repository: MockInvestmentRepository.seeded(
            marketIndicators: const [
              MarketIndicator(
                id: 'SP500',
                label: 'S&P 500',
                value: 6000,
                dayChangePercent: .01,
              ),
            ],
          ),
          displayPreferencesStore: store,
          refreshPreferencesStore: MemoryRefreshPreferencesStore(
            preferences: const MarketRefreshPreferences(
              crypto: MarketRefreshInterval.manual,
              securities: MarketRefreshInterval.manual,
              fx: MarketRefreshInterval.manual,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> open(String name) async {
      await tester.ensureVisible(find.text(name));
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
    }

    await launch();
    await open('Apple Inc.');
    await tester.tap(find.text('5Y'));
    await tester.pumpAndSettle();
    expect((await store.load()).historyRange, MarketHistoryRange.fiveYears);
    await tester.tap(find.byKey(const Key('asset-history-indicators')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('RSI'));
    await tester.pumpAndSettle();
    expect((await store.load()).indicators.map((item) => item.label), [
      'MA 20',
      'MA 60',
      'RSI 14',
    ]);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await launch();
    await open('Microsoft Corp.');
    expect(
      find.descendant(
        of: find.byKey(const Key('asset-history-range-selected')),
        matching: find.text('5Y'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('asset-history-indicators')));
    await tester.pumpAndSettle();
    expect(find.text('RSI 14'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    final index = find.byKey(const Key('indicator-SP500'));
    await tester.ensureVisible(index);
    await tester.tap(index);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('asset-history-indicators')));
    await tester.pumpAndSettle();
    expect(find.text('RSI 14'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);
  });
}

DataTable _dashboardTable(WidgetTester tester) =>
    tester.widget<DataTable>(find.byType(DataTable));

class _WriteTrackingRepository extends MockInvestmentRepository {
  _WriteTrackingRepository() : super.seeded();

  int ledgerWrites = 0;

  @override
  Future<void> addTransaction(TransactionRecord transaction) async {
    ledgerWrites += 1;
    await super.addTransaction(transaction);
  }

  @override
  Future<void> saveEntry(TradeJournalEntry entry) async {
    ledgerWrites += 1;
    await super.saveEntry(entry);
  }

  @override
  Future<AssetProfile> saveAssetProfile({
    required String assetTicker,
    required String? nameOverride,
    required String? sectorOverride,
    required String memo,
  }) async {
    ledgerWrites += 1;
    return super.saveAssetProfile(
      assetTicker: assetTicker,
      nameOverride: nameOverride,
      sectorOverride: sectorOverride,
      memo: memo,
    );
  }
}
