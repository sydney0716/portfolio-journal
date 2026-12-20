import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/app/investment_app.dart';
import 'package:portfolio_journal/models/display_preferences.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/screens/dashboard_screen.dart';
import 'package:portfolio_journal/services/display_preferences_store.dart';
import '../support/memory_refresh_preferences_store.dart';

import '../support/mock_investment_repository.dart';

void main() {
  testWidgets(
    'AppShell asset navigation is read-only and Back preserves dashboard state',
    (tester) async {
      final repository = _WriteTrackingRepository();
      await tester.binding.setSurfaceSize(const Size(1280, 650));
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

      final apple = find.text('Apple Inc.').last;
      await tester.ensureVisible(apple);
      final dashboardScroll = find
          .descendant(
            of: find.byType(DashboardScreen, skipOffstage: false),
            matching: find.byType(Scrollable, skipOffstage: false),
            skipOffstage: false,
          )
          .first;
      final dashboardPosition = tester
          .state<ScrollableState>(dashboardScroll)
          .position;
      final dashboardOffset = dashboardPosition.pixels;
      expect(dashboardOffset, greaterThan(0));
      await tester.tap(apple);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('asset-detail-top-row')), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('asset-detail-header-name')))
            .data,
        'AAPL',
      );
      expect(find.byKey(const Key('nav-dashboard')), findsNothing);
      final appBar = find.byType(AppBar);
      for (final key in [
        'asset-detail-header-name',
        'asset-latest-price',
        'asset-history-range-selector',
        'asset-history-indicators',
        'asset-edit-profile',
      ]) {
        expect(
          find.descendant(of: appBar, matching: find.byKey(Key(key))),
          findsOneWidget,
        );
      }
      for (final action in [
        'Search assets',
        'Refresh latest prices',
        'Add transaction',
      ]) {
        expect(find.byTooltip(action), findsNothing);
      }
      expect(find.text('Add'), findsNothing);
      expect(repository.ledgerWrites, 0);

      final viewAll = find.byKey(const Key('asset-view-all-transactions'));
      await tester.ensureVisible(viewAll);
      await tester.tap(viewAll);
      await tester.pumpAndSettle();
      expect(find.text('AAPL transactions'), findsOneWidget);
      expect(find.byKey(const Key('nav-dashboard')), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(viewAll.hitTestable(), findsOneWidget);
      expect(find.text('AAPL transactions'), findsNothing);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      expect(find.text('Dashboard'), findsWidgets);
      expect(_dashboardTable(tester).sortAscending, isTrue);
      expect(dashboardPosition.pixels, dashboardOffset);
      expect(repository.ledgerWrites, 0);

      expect(_selectedDestination(tester, 'dashboard'), isTrue);
      await tester.tap(find.byKey(const Key('nav-portfolio')));
      await tester.pumpAndSettle();
      expect(_selectedDestination(tester, 'portfolio'), isTrue);

      await tester.tap(find.byTooltip('Search assets'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'AAPL');
      await tester.pumpAndSettle(const Duration(milliseconds: 350));
      await tester.tap(find.widgetWithText(ListTile, 'Apple Inc.'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('asset-detail-top-row')), findsOneWidget);
      expect(find.byKey(const Key('nav-portfolio')), findsNothing);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Search assets'), findsOneWidget);
      expect(_selectedDestination(tester, 'portfolio'), isTrue);
    },
  );

  for (final width in [390.0, 320.0]) {
    testWidgets('compact asset bar uses two rows at ${width.toInt()} px', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = MemoryDisplayPreferencesStore()
        ..preferences = const DisplayPreferences(expandedAssetChart: true);
      await tester.pumpWidget(
        InvestmentApp(
          repository: MockInvestmentRepository.seeded(),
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
      expect(find.byType(DrawerButton), findsOneWidget);
      await _openApple(tester);
      expect(find.byType(DrawerButton), findsNothing);
      final back = find.byTooltip('Back');
      final title = find.byKey(const Key('asset-detail-header-name'));
      final price = find.byKey(const Key('asset-latest-price'));
      final ranges = find.byKey(const Key('asset-history-range-selector'));
      final indicators = find.byKey(const Key('asset-history-indicators'));
      expect(tester.getCenter(back).dy, closeTo(tester.getCenter(title).dy, 3));
      expect(
        tester.getCenter(price).dy,
        closeTo(tester.getCenter(title).dy, 3),
      );
      expect(
        tester.getTopLeft(ranges).dy,
        greaterThan(tester.getBottomLeft(title).dy),
      );
      expect(tester.getCenter(indicators).dy, tester.getCenter(ranges).dy);
      expect(indicators.hitTestable(), findsOneWidget);
      expect(find.byTooltip('Expand chart'), findsNothing);
      expect(find.byTooltip('Collapse chart'), findsNothing);
      expect(
        tester.getTopLeft(find.text('Current position')).dy,
        greaterThan(
          tester
              .getBottomLeft(find.byKey(const Key('asset-detail-top-row')))
              .dy,
        ),
      );
      expect(
        tester.getSize(find.byKey(const Key('asset-detail-top-row'))).height,
        290,
      );
      expect((await store.load()).expandedAssetChart, isTrue);
      expect(tester.takeException(), isNull);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(DrawerButton), findsOneWidget);
    });
  }

  testWidgets('asset layout and chart preferences survive relaunch', (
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
    await tester.tap(find.byTooltip('Expand chart'));
    await tester.pumpAndSettle();
    expect((await store.load()).expandedAssetChart, isTrue);
    await tester.tap(find.text('5Y'));
    await tester.pumpAndSettle();
    expect((await store.load()).historyRange, MarketHistoryRange.fiveYears);
    await tester.tap(find.byKey(const Key('asset-history-indicators')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'rsi');
    await tester.pumpAndSettle();
    await tester.tap(find.text('RSI'));
    await tester.pumpAndSettle();
    expect((await store.load()).indicators.map((item) => item.label), [
      'MA 20',
      'MA 60',
      'RSI 14',
    ]);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await open('Microsoft Corp.');
    expect(find.byTooltip('Collapse chart'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await launch();
    await open('Microsoft Corp.');
    expect(find.byTooltip('Collapse chart'), findsOneWidget);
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

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    final index = find.byKey(const Key('indicator-SP500'));
    await tester.ensureVisible(index);
    await tester.tap(index);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('nav-dashboard')), findsNothing);
    expect(find.byTooltip('Collapse chart'), findsNothing);
    expect(find.byTooltip('Expand chart'), findsNothing);
    expect(find.byKey(const Key('asset-edit-profile')), findsNothing);
    await tester.tap(find.byKey(const Key('asset-history-indicators')));
    await tester.pumpAndSettle();
    expect(find.text('RSI 14'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(_selectedDestination(tester, 'dashboard'), isTrue);
  });
}

Future<void> _openApple(WidgetTester tester) async {
  final apple = find.text('Apple Inc.').last;
  await tester.ensureVisible(apple);
  await tester.tap(apple);
  await tester.pumpAndSettle();
}

bool? _selectedDestination(WidgetTester tester, String name) => tester
    .widget<Semantics>(
      find
          .descendant(
            of: find.byKey(Key('nav-$name')),
            matching: find.byType(Semantics),
          )
          .first,
    )
    .properties
    .selected;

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
