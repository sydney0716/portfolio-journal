import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/app/investment_app.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/investment_repository.dart';
import 'package:portfolio_journal/screens/dashboard_screen.dart';
import 'package:portfolio_journal/screens/journal_screen.dart';
import 'package:portfolio_journal/screens/markets_screen.dart';
import 'package:portfolio_journal/screens/portfolio_screen.dart';
import 'package:portfolio_journal/screens/settings_screen.dart';
import 'package:portfolio_journal/screens/transactions_screen.dart';

import '../support/memory_refresh_preferences_store.dart';
import '../support/mock_investment_repository.dart';

void main() {
  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

  testWidgets('macOS menu exposes the native items and Command shortcuts', (
    tester,
  ) async {
    await _pumpApp(tester);
    final menus = tester
        .widget<PlatformMenuBar>(find.byType(PlatformMenuBar))
        .menus
        .cast<PlatformMenu>();
    expect(menus.map((menu) => menu.label), [
      'Portfolio Journal',
      'File',
      'View',
      'Window',
    ]);
    expect(menus.map((menu) => menu.menus.map(_menuItemIdentity)), [
      [
        PlatformProvidedMenuItemType.about,
        'Settings…',
        PlatformProvidedMenuItemType.servicesSubmenu,
        PlatformProvidedMenuItemType.hide,
        PlatformProvidedMenuItemType.hideOtherApplications,
        PlatformProvidedMenuItemType.showAllApplications,
        PlatformProvidedMenuItemType.quit,
      ],
      ['New Transaction'],
      [
        'Dashboard',
        'Portfolio',
        'Transactions',
        'Journal',
        'Markets',
        'Refresh Prices',
      ],
      [
        PlatformProvidedMenuItemType.minimizeWindow,
        PlatformProvidedMenuItemType.zoomWindow,
      ],
    ]);
    const shortcuts = {
      'Settings…': LogicalKeyboardKey.comma,
      'New Transaction': LogicalKeyboardKey.keyN,
      'Dashboard': LogicalKeyboardKey.digit1,
      'Portfolio': LogicalKeyboardKey.digit2,
      'Transactions': LogicalKeyboardKey.digit3,
      'Journal': LogicalKeyboardKey.digit4,
      'Markets': LogicalKeyboardKey.digit5,
      'Refresh Prices': LogicalKeyboardKey.keyR,
    };
    for (final MapEntry(:key, :value) in shortcuts.entries) {
      final item = _menuItem(tester, key);
      expect(item.onSelected, isNotNull);
      final shortcut = item.shortcut! as SingleActivator;
      expect(shortcut.trigger, value, reason: key);
      expect(shortcut.meta, isTrue, reason: key);
      expect(shortcut.control || shortcut.alt || shortcut.shift, isFalse);
    }
  }, variant: macOS);

  testWidgets(
    'macOS menu selects screens and opens the existing entry dialog',
    (tester) async {
      await _pumpApp(tester);
      final destinations = {
        'Portfolio': PortfolioScreen,
        'Settings…': SettingsScreen,
        'Transactions': TransactionsScreen,
        'Journal': JournalScreen,
        'Markets': MarketsScreen,
        'Dashboard': DashboardScreen,
      };
      for (final MapEntry(:key, :value) in destinations.entries) {
        _menuItem(tester, key).onSelected!();
        await tester.pumpAndSettle();
        expect(find.byType(value), findsOneWidget);
      }

      final newTransaction = _menuItem(tester, 'New Transaction').onSelected!;
      newTransaction();
      newTransaction();
      await tester.pumpAndSettle();
      expect(find.text('Record ledger entry'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(TransactionsScreen), findsOneWidget);
      expect(find.text('Record ledger entry'), findsNothing);
    },
    variant: macOS,
  );

  testWidgets('New Transaction shows the offline cache feedback', (
    tester,
  ) async {
    await _pumpApp(tester, repository: _ReadOnlyRepository());

    _menuItem(tester, 'New Transaction').onSelected!();
    await tester.pumpAndSettle();

    expect(find.byType(TransactionsScreen), findsOneWidget);
    expect(find.text('Record ledger entry'), findsNothing);
    expect(
      find.text(
        'The server is offline. Cached records are read-only until it reconnects.',
      ),
      findsOneWidget,
    );
  }, variant: macOS);

  testWidgets('Refresh Prices shares dashboard refresh from another screen', (
    tester,
  ) async {
    final repository = _PendingRefreshRepository();
    await _pumpApp(tester, repository: repository);
    _menuItem(tester, 'Portfolio').onSelected!();
    await tester.pumpAndSettle();

    final refreshPrices = _menuItem(tester, 'Refresh Prices').onSelected!;
    refreshPrices();
    refreshPrices();
    await tester.pump();
    expect(repository.refreshes, hasLength(1));
    expect(find.byType(PortfolioScreen), findsOneWidget);
    repository.refreshes.single.complete(await repository.getSnapshot());
    await tester.pumpAndSettle();

    _menuItem(tester, 'Dashboard').onSelected!();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Refresh latest prices'));
    refreshPrices();
    expect(repository.refreshes, hasLength(2));
    repository.refreshes.last.complete(await repository.getSnapshot());
    await tester.pumpAndSettle();

    _menuItem(tester, 'Settings…').onSelected!();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-refresh-button')));
    refreshPrices();
    expect(repository.refreshes, hasLength(3));
    repository.refreshes.last.complete(await repository.getSnapshot());
    await tester.pumpAndSettle();
  }, variant: macOS);

  testWidgets(
    'offline status retries and reconnects before edits are enabled',
    (tester) async {
      final repository = _ReadOnlyRepository();
      await _pumpApp(tester, repository: repository);

      await tester.tap(find.text('Offline cache'));
      await tester.pumpAndSettle();
      expect(repository.reconnects, 1);
      expect(find.text('Server not reachable.'), findsOneWidget);
      expect(find.text('Offline cache'), findsOneWidget);

      repository.canReconnect = true;
      await tester.tap(find.text('Offline cache'));
      await tester.pumpAndSettle();
      expect(repository.reconnects, 2);
      expect(find.text('Server'), findsOneWidget);

      _menuItem(tester, 'New Transaction').onSelected!();
      await tester.pumpAndSettle();
      expect(find.text('Record ledger entry'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
    variant: macOS,
  );

  testWidgets('resuming and both manual price refresh actions try reconnect', (
    tester,
  ) async {
    final repository = _ReadOnlyRepository();
    await _pumpApp(tester, repository: repository);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(repository.reconnects, 1);
    expect(find.text('Server not reachable.'), findsNothing);

    await tester.tap(find.byTooltip('Refresh latest prices'));
    await tester.pumpAndSettle();
    expect(repository.reconnects, 2);

    _menuItem(tester, 'Portfolio').onSelected!();
    await tester.pumpAndSettle();
    repository.canReconnect = true;
    _menuItem(tester, 'Refresh Prices').onSelected!();
    await tester.pumpAndSettle();
    expect(repository.reconnects, 3);
    expect(find.text('Server'), findsOneWidget);
    expect(find.byType(PortfolioScreen), findsOneWidget);
  }, variant: macOS);

  testWidgets('compact storage status can retry while offline', (tester) async {
    final repository = _ReadOnlyRepository()..canReconnect = true;
    await _pumpApp(tester, repository: repository);
    await tester.binding.setSurfaceSize(const Size(390, 780));
    await tester.pumpAndSettle();
    final status = find.descendant(
      of: find.byType(AppBar),
      matching: find.text('Offline cache'),
    );
    await tester.tap(status);
    await tester.pumpAndSettle();
    expect(repository.reconnects, 1);
    expect(find.text('Server'), findsOneWidget);
  });

  testWidgets('Refresh Prices is ignored during automatic refresh', (
    tester,
  ) async {
    final repository = _PendingRefreshRepository();
    await _pumpApp(
      tester,
      repository: repository,
      preferences: const MarketRefreshPreferences(),
    );
    expect(repository.refreshes, hasLength(1));

    final refreshPrices = _menuItem(tester, 'Refresh Prices').onSelected!;
    refreshPrices();
    expect(repository.refreshes, hasLength(1));
    repository.refreshes.single.complete(await repository.getSnapshot());
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: macOS);

  testWidgets(
    'Android shell has no platform menu',
    (tester) async {
      await _pumpApp(tester);
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(PlatformMenuBar), findsNothing);
      _expectNavigationOrder(tester);
      await tester.tap(find.byKey(const Key('nav-journal')));
      await tester.pumpAndSettle();
      expect(find.byType(JournalScreen), findsOneWidget);

      await tester.tap(find.byKey(const Key('nav-markets')));
      await tester.pumpAndSettle();
      expect(find.byType(MarketsScreen), findsOneWidget);

      await tester.binding.setSurfaceSize(const Size(390, 780));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      _expectNavigationOrder(tester);
      await tester.tap(find.byKey(const Key('nav-transactions')));
      await tester.pumpAndSettle();
      expect(find.byType(TransactionsScreen), findsOneWidget);
      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('nav-journal')));
      await tester.pumpAndSettle();
      expect(find.byType(JournalScreen), findsOneWidget);
      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('nav-markets')));
      await tester.pumpAndSettle();
      expect(find.byType(MarketsScreen), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}

void _expectNavigationOrder(WidgetTester tester) {
  final positions = [
    for (final label in [
      'dashboard',
      'portfolio',
      'transactions',
      'journal',
      'markets',
      'settings',
    ])
      tester.getTopLeft(find.byKey(Key('nav-$label'))).dy,
  ];
  expect(positions, orderedEquals([...positions]..sort()));
}

Object _menuItemIdentity(PlatformMenuItem item) =>
    item is PlatformProvidedMenuItem ? item.type : item.label;

PlatformMenuItem _menuItem(WidgetTester tester, String label) => tester
    .widget<PlatformMenuBar>(find.byType(PlatformMenuBar))
    .menus
    .expand((menu) => menu.descendants)
    .singleWhere((item) => item.label == label);

Future<void> _pumpApp(
  WidgetTester tester, {
  InvestmentRepository? repository,
  MarketRefreshPreferences preferences = const MarketRefreshPreferences(
    crypto: MarketRefreshInterval.manual,
    securities: MarketRefreshInterval.manual,
    fx: MarketRefreshInterval.manual,
  ),
}) async {
  await tester.binding.setSurfaceSize(const Size(1280, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    InvestmentApp(
      repository: repository ?? MockInvestmentRepository.seeded(),
      refreshPreferencesStore: MemoryRefreshPreferencesStore(
        preferences: preferences,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _ReadOnlyRepository extends MockInvestmentRepository {
  _ReadOnlyRepository() : super.seeded();

  bool _offline = true;
  bool canReconnect = false;
  int reconnects = 0;
  int marketRefreshes = 0;

  @override
  RepositoryStorageStatus get storageStatus => RepositoryStorageStatus(
    label: _offline ? 'Offline cache' : 'Server',
    isServerBacked: true,
    isReadOnlyCache: _offline,
  );

  @override
  Future<bool> reconnect() async {
    reconnects++;
    if (canReconnect) _offline = false;
    return canReconnect;
  }

  @override
  Future<PortfolioSnapshot> refreshMarketData({
    Set<MarketDataCategory> categories = allMarketDataCategories,
  }) {
    marketRefreshes++;
    return super.refreshMarketData(categories: categories);
  }
}

class _PendingRefreshRepository extends MockInvestmentRepository {
  _PendingRefreshRepository() : super.seeded();

  final refreshes = <Completer<PortfolioSnapshot>>[];

  @override
  Future<PortfolioSnapshot> refresh() {
    final pending = Completer<PortfolioSnapshot>();
    refreshes.add(pending);
    return pending.future;
  }
}
