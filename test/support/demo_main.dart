// Debug-only entry point that runs the app on the in-memory sample portfolio.
// It never reads or writes the real ledger. Run with:
//   flutter run -d macos -t test/support/demo_main.dart
import 'package:flutter/material.dart';
import 'package:portfolio_journal/app/investment_app.dart';
import 'package:portfolio_journal/models/models.dart';

import 'memory_refresh_preferences_store.dart';
import 'mock_investment_repository.dart';

// Sample values for layout work only; they are not market data.
List<MarketIndicator> _demoMarketIndicators(DateTime asOf) => [
  MarketIndicator(
    id: 'KOSPI',
    label: 'KOSPI',
    value: 2650.30,
    dayChangePercent: 0.0042,
    source: 'demo',
    asOf: asOf,
  ),
  MarketIndicator(
    id: 'SP500',
    label: 'S&P 500',
    value: 5480.12,
    dayChangePercent: -0.0031,
    source: 'demo',
    asOf: asOf,
  ),
  MarketIndicator(
    id: 'NASDAQ',
    label: 'NASDAQ',
    value: 17690.45,
    dayChangePercent: 0.0068,
    source: 'demo',
    asOf: asOf,
  ),
  MarketIndicator(
    id: 'USD_KRW',
    label: 'USD/KRW',
    value: 1375.40,
    dayChangePercent: 0.0012,
    type: MarketIndicatorType.exchangeRate,
    source: 'demo',
    asOf: asOf,
  ),
];

void main() {
  runApp(
    InvestmentApp(
      repository: MockInvestmentRepository.seeded(
        marketIndicators: _demoMarketIndicators(DateTime.now().toUtc()),
      ),
      refreshPreferencesStore: MemoryRefreshPreferencesStore(),
    ),
  );
}
