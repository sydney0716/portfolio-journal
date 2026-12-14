import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/app/investment_app.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/investment_repository.dart';
import 'package:portfolio_journal/screens/dashboard_screen.dart';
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
      ['Dashboard', 'Portfolio', 'Transactions', 'Refresh Prices'],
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
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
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

  @override
  RepositoryStorageStatus get storageStatus => const RepositoryStorageStatus(
    label: 'Offline cache',
    isServerBacked: true,
    isReadOnlyCache: true,
  );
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
