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

Map<String, MarketMap> _demoMarketMaps(DateTime asOf) => {
  'US': MarketMap(
    market: 'US',
    asOf: asOf,
    isOpen: true,
    sectors: [
      _demoSector('Technology', 'USD', [
        ('AAPL', 'Apple', 2900, 196.45, 0.012),
        ('MSFT', 'Microsoft', 3300, 447.35, -0.004),
        ('NVDA', 'NVIDIA', 3100, 119.60, 0.034),
        ('AVGO', 'Broadcom', 820, 165.25, -0.0177),
      ]),
      _demoSector('Financials', 'USD', [
        ('BRK.B', 'Berkshire Hathaway', 890, 405.30, 0.001),
        ('JPM', 'JPMorgan Chase', 590, 206.29, -0.006),
      ]),
      _demoSector('Consumer Discretionary', 'USD', [
        ('AMZN', 'Amazon', 1920, 187.11, 0.009),
        ('TSLA', 'Tesla', 690, 220.30, -0.031),
      ]),
      _demoSector('Energy', 'USD', [
        ('XOM', 'Exxon Mobil', 520, 115.54, -0.014),
        ('CVX', 'Chevron', 290, 158.57, 0.004),
      ]),
    ],
  ),
  'KR': MarketMap(
    market: 'KR',
    asOf: asOf,
    isOpen: false,
    sectors: [
      _demoSector('Technology', 'KRW', [
        ('005930.KS', 'Samsung Electronics', 350, 58400, -0.007),
        ('000660.KS', 'SK Hynix', 140, 192600, 0.024),
      ]),
      _demoSector('Consumer Discretionary', 'KRW', [
        ('005380.KS', 'Hyundai Motor', 48, 236500, 0.009),
        ('000270.KS', 'Kia', 38, 95200, -0.005),
      ]),
      _demoSector('Financials', 'KRW', [
        ('105560.KS', 'KB Financial Group', 32, 79500, 0.0005),
        ('055550.KS', 'Shinhan Financial Group', 24, 47500, -0.012),
      ]),
    ],
  ),
};

MarketMapSector _demoSector(
  String name,
  String currency,
  List<(String, String, double, double, double)> quotes,
) => MarketMapSector(
  name: name,
  marketCap: quotes.fold(0.0, (sum, quote) => sum + quote.$3),
  tiles: [
    for (final (ticker, company, cap, price, change) in quotes)
      MarketMapTile(
        ticker: ticker,
        name: company,
        marketCap: cap,
        price: price,
        changePercent: change,
        currency: currency,
      ),
  ],
);

void main() {
  final asOf = DateTime.now().toUtc();
  runApp(
    InvestmentApp(
      repository: MockInvestmentRepository.seeded(
        marketIndicators: _demoMarketIndicators(asOf),
        marketMaps: _demoMarketMaps(asOf),
      ),
      refreshPreferencesStore: MemoryRefreshPreferencesStore(),
    ),
  );
}
