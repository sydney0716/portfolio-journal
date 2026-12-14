import 'package:portfolio_journal/app/investment_app.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/investment_repository.dart';
import 'package:portfolio_journal/services/display_preferences_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/mock_investment_repository.dart';
import 'support/memory_refresh_preferences_store.dart';

void main() {
  testWidgets('investment app opens dashboard', (WidgetTester tester) async {
    final displayStore = MemoryDisplayPreferencesStore();
    await _pumpInvestmentApp(tester, displayPreferencesStore: displayStore);

    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    final status = find.byKey(const Key('sidebar-storage-status'));
    expect(tester.widget<TextButton>(status).child, isA<Text>());
    expect(
      find.descendant(of: status, matching: find.text('Local')),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(status).dy,
      greaterThan(
        tester.getBottomLeft(find.byKey(const Key('nav-settings'))).dy,
      ),
    );

    expect(find.text('Portfolio Journal'), findsOneWidget);
    for (final label in [
      'Dashboard',
      'Portfolio',
      'Transactions',
      'Settings',
    ]) {
      expect(
        find.descendant(
          of: find.byKey(Key('nav-${label.toLowerCase()}')),
          matching: find.text(label),
        ),
        findsOneWidget,
      );
    }

    await tester.tap(status);
    await tester.pumpAndSettle();

    final toggle = find.text('Status chip');
    expect(toggle, findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(status, findsNothing);
    expect((await displayStore.load()).showStatusChip, isFalse);
  });

  testWidgets('compact shell opens settings from the drawer', (
    WidgetTester tester,
  ) async {
    await _pumpInvestmentApp(tester, size: const Size(390, 820));

    expect(find.byKey(const Key('nav-dashboard')), findsNothing);
    expect(find.widgetWithText(AppBar, 'Dashboard'), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Local'), findsOneWidget);
    expect(find.byKey(const Key('sidebar-storage-status')), findsNothing);

    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();

    expect(find.text('Portfolio Journal'), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav-settings')));
    await tester.pumpAndSettle();

    expect(find.text('Settings'), findsWidgets);
    expect(find.text('Data'), findsOneWidget);
    expect(find.text('Display'), findsOneWidget);
    expect(find.text('Latest price refresh'), findsOneWidget);
    expect(find.text('Crypto refresh'), findsOneWidget);
    expect(find.text('Stocks & ETFs refresh'), findsOneWidget);
    expect(find.text('FX refresh'), findsOneWidget);
    expect(find.text('Navigation labels'), findsNothing);
    expect(find.text('Status chip'), findsOneWidget);
    expect(find.text('Compact holdings rows'), findsOneWidget);
  });

  testWidgets('medium shell opens portfolio from the sidebar', (
    WidgetTester tester,
  ) async {
    await _pumpInvestmentApp(tester, size: const Size(900, 820));

    expect(find.byKey(const Key('nav-portfolio')), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav-portfolio')));
    await tester.pumpAndSettle();

    expect(find.text('Portfolio'), findsOneWidget);
    expect(find.text('Portfolio holdings'), findsNothing);
    expect(find.text('Type'), findsWidgets);
  });

  testWidgets('shell exposes only portfolio destinations', (
    WidgetTester tester,
  ) async {
    await _pumpInvestmentApp(tester, size: const Size(1100, 820));

    expect(find.byKey(const Key('nav-dashboard')), findsOneWidget);
    expect(find.byKey(const Key('nav-portfolio')), findsOneWidget);
    expect(find.byKey(const Key('nav-transactions')), findsOneWidget);
    expect(find.byKey(const Key('nav-settings')), findsOneWidget);
  });

  testWidgets('automatic refresh requests only due market categories', (
    WidgetTester tester,
  ) async {
    final repository = _TrackingMarketDataRepository();
    final store = MemoryRefreshPreferencesStore(
      preferences: const MarketRefreshPreferences(
        securities: MarketRefreshInterval.manual,
        fx: MarketRefreshInterval.manual,
      ),
    );
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      InvestmentApp(repository: repository, refreshPreferencesStore: store),
    );
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();

    expect(repository.refreshRequests, [
      {MarketDataCategory.crypto},
    ]);
    expect(store.preferences.cryptoLastAttemptAt, isNotNull);
    expect(store.preferences.securitiesLastAttemptAt, isNull);
    expect(store.preferences.fxLastAttemptAt, isNull);
  });
}

Future<void> _pumpInvestmentApp(
  WidgetTester tester, {
  Size size = const Size(1280, 900),
  DisplayPreferencesStore? displayPreferencesStore,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    InvestmentApp(
      repository: MockInvestmentRepository.seeded(),
      refreshPreferencesStore: MemoryRefreshPreferencesStore(),
      displayPreferencesStore: displayPreferencesStore,
    ),
  );
  await tester.pumpAndSettle();
}

class _TrackingMarketDataRepository extends MockInvestmentRepository
    implements MarketDataRefreshRepository {
  _TrackingMarketDataRepository() : super.seeded();

  final List<Set<MarketDataCategory>> refreshRequests = [];

  @override
  Future<PortfolioSnapshot> refreshMarketData({
    Set<MarketDataCategory> categories = allMarketDataCategories,
  }) {
    refreshRequests.add(Set.of(categories));
    return getSnapshot();
  }
}
