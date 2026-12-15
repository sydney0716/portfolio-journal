import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/screens/settings_screen.dart';
import 'package:portfolio_journal/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/mock_investment_repository.dart';

void main() {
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

    expect(find.text('Server'), findsNothing);
    expect(find.text('Brokers'), findsNothing);
    expect(find.text('Portfolio storage'), findsNothing);
    expect(find.text('Change server'), findsNothing);
    expect(find.text('Status chip'), findsOneWidget);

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
