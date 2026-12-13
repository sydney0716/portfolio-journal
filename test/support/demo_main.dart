// Debug-only entry point that runs the app on the in-memory sample portfolio.
// It never reads or writes the real ledger. Run with:
//   flutter run -d macos -t test/support/demo_main.dart
import 'package:flutter/material.dart';
import 'package:portfolio_journal/app/investment_app.dart';

import 'memory_refresh_preferences_store.dart';
import 'mock_investment_repository.dart';

void main() {
  runApp(
    InvestmentApp(
      repository: MockInvestmentRepository.seeded(),
      refreshPreferencesStore: MemoryRefreshPreferencesStore(),
    ),
  );
}
