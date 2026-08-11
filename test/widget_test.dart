import 'package:portfolio_journal/app/investment_app.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/investment_repository.dart';
import 'package:portfolio_journal/services/market_refresh_preferences_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/mock_investment_repository.dart';

void main() {
  testWidgets('investment app opens dashboard', (WidgetTester tester) async {
    await _pumpInvestmentApp(tester);

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.text('Dashboard'), findsWidgets);
    expect(find.text('Portfolio overview'), findsNothing);
    expect(find.textContaining('Total portfolio value:'), findsNothing);
    expect(find.text('Portfolio concentration'), findsNothing);
    expect(find.text('Asset allocation'), findsNothing);
    expect(find.text('Trade Journal'), findsNothing);
    expect(find.text('Quant'), findsNothing);
    expect(find.text('Assets'), findsNothing);
    expect(find.text('Screener'), findsNothing);
    expect(find.text('Heatmap'), findsNothing);
    expect(find.text('Local'), findsOneWidget);

    final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(
      rail.destinations
          .map((destination) => (destination.label as Text).data)
          .toList(),
      ['Dashboard', 'Portfolio', 'Transactions', 'Settings'],
    );
  });

  testWidgets('storage chip toggles compact Android preview on wide screens', (
    WidgetTester tester,
  ) async {
    await _pumpInvestmentApp(tester);

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byTooltip('Open navigation menu'), findsNothing);

    await tester.tap(find.text('Local'));
    await tester.pumpAndSettle();

    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byTooltip('Open navigation menu'), findsOneWidget);
    expect(find.byTooltip('Switch to macOS layout'), findsOneWidget);

    await tester.tap(find.byTooltip('Switch to macOS layout'));
    await tester.pumpAndSettle();

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byTooltip('Open navigation menu'), findsNothing);
  });

  testWidgets('desktop shell can fold and unfold the navigation rail', (
    WidgetTester tester,
  ) async {
    await _pumpInvestmentApp(tester);

    var rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.extended, isFalse);
    expect(find.byTooltip('Unfold navigation menu'), findsOneWidget);

    await tester.tap(find.byTooltip('Unfold navigation menu'));
    await tester.pumpAndSettle();

    rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.extended, isTrue);
    expect(find.byTooltip('Fold navigation menu'), findsOneWidget);

    await tester.tap(find.byTooltip('Fold navigation menu'));
    await tester.pumpAndSettle();

    rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.extended, isFalse);
    expect(rail.labelType, NavigationRailLabelType.none);
    expect(find.byTooltip('Unfold navigation menu'), findsOneWidget);
  });

  testWidgets('compact shell opens settings from the drawer', (
    WidgetTester tester,
  ) async {
    await _pumpInvestmentApp(tester, size: const Size(390, 820));

    expect(find.byType(NavigationRail), findsNothing);

    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();

    expect(find.text('Portfolio workspace'), findsOneWidget);
    expect(find.text('Trade Journal'), findsNothing);

    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();

    expect(find.text('Settings'), findsWidgets);
    expect(find.text('Data'), findsOneWidget);
    expect(find.text('Display'), findsOneWidget);
    expect(find.text('Latest price refresh'), findsOneWidget);
    expect(find.text('Crypto refresh'), findsOneWidget);
    expect(find.text('Stocks & ETFs refresh'), findsOneWidget);
    expect(find.text('FX refresh'), findsOneWidget);
    expect(find.text('Sync Toss Account'), findsNothing);
    expect(find.text('Navigation labels'), findsOneWidget);
    expect(find.text('Status chip'), findsOneWidget);
    expect(find.text('Compact holdings rows'), findsOneWidget);
    expect(find.text('Runtime status'), findsNothing);
    expect(find.text('MVP boundaries'), findsNothing);
  });

  testWidgets('medium shell exposes rail tooltips and navigation', (
    WidgetTester tester,
  ) async {
    await _pumpInvestmentApp(tester, size: const Size(900, 820));

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byTooltip('Portfolio holdings'), findsOneWidget);

    await tester.tap(find.byTooltip('Portfolio holdings'));
    await tester.pumpAndSettle();

    expect(find.text('Portfolio'), findsWidgets);
    expect(find.text('Portfolio holdings'), findsNothing);
    expect(find.text('Type'), findsWidgets);
  });

  testWidgets('shell exposes only portfolio destinations', (
    WidgetTester tester,
  ) async {
    await _pumpInvestmentApp(tester, size: const Size(1100, 820));

    expect(find.byTooltip('Dashboard overview'), findsOneWidget);
    expect(find.byTooltip('Portfolio holdings'), findsOneWidget);
    expect(find.byTooltip('Manual transaction records'), findsOneWidget);
    expect(find.byTooltip('App settings and status'), findsOneWidget);
    expect(find.byTooltip('Asset list'), findsNothing);
    expect(find.byTooltip('Stock screening filters'), findsNothing);
    expect(find.byTooltip('DSL backtesting'), findsNothing);
    expect(find.byTooltip('Market stock heatmap'), findsNothing);
  });

  testWidgets('automatic refresh requests only due market categories', (
    WidgetTester tester,
  ) async {
    final repository = _TrackingMarketDataRepository();
    final store = _MemoryRefreshPreferencesStore(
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
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    InvestmentApp(
      repository: MockInvestmentRepository.seeded(),
      refreshPreferencesStore: _MemoryRefreshPreferencesStore(),
    ),
  );
  await tester.pumpAndSettle();
}

class _MemoryRefreshPreferencesStore implements MarketRefreshPreferencesStore {
  _MemoryRefreshPreferencesStore({
    this.preferences = const MarketRefreshPreferences(),
  });

  MarketRefreshPreferences preferences;

  @override
  Future<MarketRefreshPreferences> load() async => preferences;

  @override
  Future<void> save(MarketRefreshPreferences preferences) async {
    this.preferences = preferences;
  }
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
