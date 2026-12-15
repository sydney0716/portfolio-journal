import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/screens/portfolio_screen.dart';
import 'package:portfolio_journal/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/mock_investment_repository.dart';
import 'support/pump_screen.dart';

void main() {
  testWidgets('portfolio marks holdings totals when FX is stale', (
    tester,
  ) async {
    await _pumpPortfolio(tester, _StaleFxPortfolioRepository());

    final marker = find.byKey(const Key('valuation-stale-marker'));
    expect(
      find.descendant(of: marker, matching: find.text('Stale')),
      findsOneWidget,
    );
    final table = tester.getTopLeft(find.byType(DataTable));
    final markerTopLeft = tester.getTopLeft(marker);
    expect(markerTopLeft.dx, table.dx);
    expect(markerTopLeft.dy, lessThan(table.dy));
  });

  testWidgets('portfolio leaves holdings totals unmarked when fresh', (
    tester,
  ) async {
    await _pumpPortfolio(tester, MockInvestmentRepository.seeded());

    expect(find.text('Invested'), findsNothing);
    expect(find.text('Total'), findsNothing);
    expect(find.byKey(const Key('valuation-stale-marker')), findsNothing);
  });

  testWidgets('portfolio puts allocation first and keeps heatmap off page', (
    tester,
  ) async {
    final repository = _EmptyPortfolioRepository();

    await _pumpPortfolio(tester, repository, size: const Size(420, 900));

    expect(find.text('No holdings yet'), findsOneWidget);
    expect(find.text('Allocation'), findsNothing);
    expect(find.text('Portfolio holdings'), findsNothing);
    expect(find.text('Concentration heatmap'), findsNothing);
    expect(
      find.text(
        'Record ledger transactions to map concentration by position size and account gain/loss.',
      ),
      findsNothing,
    );
    expect(find.text('Add holding'), findsNothing);

    final allocationTop = tester
        .getTopLeft(find.byKey(const ValueKey('allocation-type')))
        .dy;
    final holdingsTop = tester.getTopLeft(find.text('No holdings yet')).dy;
    expect(allocationTop, lessThan(holdingsTop));
  });

  testWidgets('portfolio holdings are read-only and transaction-derived', (
    tester,
  ) async {
    final repository = MockInvestmentRepository.seeded();

    await _pumpPortfolio(tester, repository);

    final table = find.byType(DataTable);
    expect(
      find.descendant(of: table, matching: find.text('Actions')),
      findsNothing,
    );
    expect(find.byTooltip('Edit Apple Inc.'), findsNothing);
    expect(find.byTooltip('Delete Apple Inc.'), findsNothing);
    expect(find.text('Add holding'), findsNothing);
    expect(
      find.descendant(of: table, matching: find.text('Apple Inc.')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: table, matching: find.text('AAPL')),
      findsNothing,
    );
    expect(
      find.descendant(of: table, matching: find.text('42')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: table, matching: find.text('42.00')),
      findsNothing,
    );
    expect(find.text(r'$174.20'), findsOneWidget);
    expect(find.text('₩62,100'), findsOneWidget);
    expect(find.text('₩58,400'), findsOneWidget);
  });

  testWidgets('desktop holding rows open asset details', (tester) async {
    final repository = MockInvestmentRepository.seeded();

    await _pumpPortfolio(tester, repository);

    await tester.tap(
      find.descendant(
        of: find.byType(DataTable),
        matching: find.text('Apple Inc.'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('asset-detail-top-row')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('asset-detail-header-name')))
          .data,
      'Apple Inc.',
    );
    expect(find.text('Current position'), findsOneWidget);

    await repository.saveAssetProfile(
      assetTicker: 'AAPL',
      nameOverride: null,
      sectorOverride: 'Updated sector',
      memo: '',
    );
    Navigator.of(tester.element(find.text('Current position'))).pop();
    await tester.pumpAndSettle();
    expect(find.textContaining('Updated sector'), findsOneWidget);
  });

  testWidgets('portfolio holdings toggle currency display', (tester) async {
    final repository = MockInvestmentRepository.seeded();

    await _pumpPortfolio(tester, repository);

    expect(find.text('KRW/USD'), findsNothing);
    expect(find.text('KRW/KRW'), findsNothing);
    expect(find.text(r'$'), findsOneWidget);
    expect(find.text('₩'), findsOneWidget);
    expect(find.text(r'$174.20'), findsOneWidget);

    await tester.tap(find.text('₩'));
    await tester.pumpAndSettle();

    expect(find.text('₩239,525'), findsOneWidget);
  });

  testWidgets('compact holdings show two lines of position data', (
    tester,
  ) async {
    await _pumpPortfolio(
      tester,
      _KnownPortfolioRepository(),
      size: const Size(320, 800),
    );

    final apple = find.byKey(const ValueKey('compact-holding-AAPL'));
    expect(find.byType(DataTable), findsNothing);
    expect(find.text('Avg cost'), findsNothing);
    expect(find.text('Realized P&L'), findsNothing);
    expect(find.text('Cash'), findsOneWidget);

    Finder field(String text) =>
        find.descendant(of: apple, matching: find.text(text));
    final name = field('Apple Inc.');
    final value = field(r'$40.00');
    final weight = field('40.0%');
    final price = field(r'1 @ $40.00');
    final day = field('+2.0%');
    final unrealized = field(r'+$30.00 (+300.0%)');
    expect(tester.getCenter(name).dy, closeTo(tester.getCenter(value).dy, 2));
    expect(tester.getCenter(name).dy, closeTo(tester.getCenter(weight).dy, 2));
    expect(tester.getCenter(price).dy, closeTo(tester.getCenter(day).dy, 2));
    expect(
      tester.getCenter(price).dy,
      closeTo(tester.getCenter(unrealized).dy, 2),
    );
    expect(tester.getCenter(price).dy, greaterThan(tester.getCenter(name).dy));
    expect(tester.takeException(), isNull);

    for (final mode in ['type', 'market', 'sector', 'currency']) {
      final bar = find.byKey(ValueKey('allocation-$mode'));
      expect(tester.getSize(bar).width, 300);
    }
  });

  testWidgets('compact holding cards open asset details', (tester) async {
    final repository = MockInvestmentRepository.seeded();

    await _pumpPortfolio(tester, repository, size: const Size(390, 900));

    final apple = find.byKey(const ValueKey('compact-holding-AAPL'));
    await tester.ensureVisible(apple);
    await tester.tap(apple);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('asset-detail-top-row')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('asset-detail-header-name')))
          .data,
      'Apple Inc.',
    );
    expect(find.text('Recent transactions'), findsOneWidget);
  });

  testWidgets(
    'four allocations share the snapshot total and stay in base currency',
    (tester) async {
      await _pumpPortfolio(tester, _KnownPortfolioRepository());
      expect(find.text('Assets'), findsNothing);

      void checkBar(String mode, List<String> labels) {
        final bar = find.byKey(ValueKey('allocation-$mode'));
        for (final label in labels) {
          expect(
            find.descendant(of: bar, matching: find.text(label)),
            findsOneWidget,
          );
        }
      }

      checkBar('type', [
        'Stock ₩5,500 · 55.0%',
        'Cash ₩2,400 · 24.0%',
        'ETF ₩2,000 · 20.0%',
        'Other ₩100 · 1.0%',
      ]);
      checkBar('market', [
        'US ₩6,000 · 60.0%',
        'Cash ₩2,400 · 24.0%',
        'KR ₩1,500 · 15.0%',
        'Other ₩100 · 1.0%',
      ]);
      checkBar('sector', [
        'Custom sector ₩4,000 · 40.0%',
        'Cash ₩2,400 · 24.0%',
        'ETF ₩2,000 · 20.0%',
        'Unknown ₩1,500 · 15.0%',
        'Other ₩100 · 1.0%',
      ]);
      checkBar('currency', ['USD ₩7,000 · 70.0%', 'KRW ₩3,000 · 30.0%']);

      await tester.tap(find.text('₩'));
      await tester.pumpAndSettle();
      checkBar('currency', ['USD ₩7,000 · 70.0%', 'KRW ₩3,000 · 30.0%']);
      expect(_tableRows(tester)['Apple Inc.']![8], '+₩1,400');
    },
  );

  testWidgets('an ETF sector override takes precedence over ETF grouping', (
    tester,
  ) async {
    await _pumpPortfolio(
      tester,
      _KnownPortfolioRepository(fundSectorOverride: 'Bonds'),
    );
    final bar = find.byKey(const ValueKey('allocation-sector'));
    expect(
      find.descendant(of: bar, matching: find.text('Bonds ₩2,000 · 20.0%')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: bar, matching: find.textContaining('ETF')),
      findsNothing,
    );
  });

  testWidgets('group totals, position weights and realized sales reconcile', (
    tester,
  ) async {
    await _pumpPortfolio(tester, _KnownPortfolioRepository());
    final rows = _tableRows(tester);
    expect(rows.keys, [
      'US',
      'Apple Inc.',
      'Fund',
      'KR',
      'Korean Stock',
      'Crypto',
      'Bitcoin',
      'Cash',
      'KRW',
      'USD',
    ]);
    expect(rows['US']!.sublist(4, 6), ['₩6,000', '60.0%']);
    expect(rows['KR']!.sublist(4, 6), ['₩1,500', '15.0%']);
    expect(rows['Crypto']!.sublist(4, 6), ['₩100', '1.0%']);
    expect(rows['Cash']!.sublist(4, 6), ['₩2,400', '24.0%']);
    expect(rows['Apple Inc.'], [
      'Apple Inc.',
      '1',
      r'$10.00',
      r'$40.00',
      r'$40.00',
      '40.0%',
      '+2.0%',
      r'+$30.00 (+300.0%)',
      r'+$14.00',
    ]);
    expect(rows['Fund']!.sublist(6), ['–', r'-$5.00 (-20.0%)', r'-$4.00']);
    expect(rows['Korean Stock']!.last, '–');
    expect(rows['USD'], ['USD', '', '', '', r'$10.00', '10.0%', '', '', '']);
    expect(rows['KRW']!.sublist(4, 6), ['₩1,400', '14.0%']);

    final portfolioWeight =
        ['Apple Inc.', 'Fund', 'Korean Stock', 'Bitcoin', 'KRW', 'USD']
            .map((name) => double.parse(rows[name]![5].replaceAll('%', '')))
            .reduce((a, b) => a + b);
    expect(portfolioWeight, 100);

    for (final (value, color) in [
      ('+2.0%', AppTheme.positive),
      (r'+$14.00', AppTheme.positive),
      (r'-$5.00 (-20.0%)', AppTheme.negative),
      (r'-$4.00', AppTheme.negative),
    ]) {
      expect(tester.widget<Text>(find.text(value)).style?.color, color);
    }
  });

  testWidgets('column sort toggles within markets and cash', (tester) async {
    await _pumpPortfolio(tester, _KnownPortfolioRepository());
    final table = find.byType(DataTable);
    final valueHeader = find.descendant(
      of: table,
      matching: find.text('Value'),
    );
    expect(tester.widget<DataTable>(table).sortAscending, isFalse);
    await tester.tap(valueHeader);
    await tester.pumpAndSettle();
    expect(tester.widget<DataTable>(table).sortAscending, isTrue);
    expect(_tableRows(tester).keys, [
      'US',
      'Fund',
      'Apple Inc.',
      'KR',
      'Korean Stock',
      'Crypto',
      'Bitcoin',
      'Cash',
      'USD',
      'KRW',
    ]);
    await tester.tap(valueHeader);
    await tester.pumpAndSettle();
    expect(_tableRows(tester).keys.take(3), ['US', 'Apple Inc.', 'Fund']);

    await tester.tap(find.descendant(of: table, matching: find.text('Asset')));
    await tester.pumpAndSettle();
    expect(tester.widget<DataTable>(table).sortColumnIndex, 0);
    await tester.tap(find.descendant(of: table, matching: find.text('Asset')));
    await tester.pumpAndSettle();
    expect(_tableRows(tester).keys.take(3), ['US', 'Fund', 'Apple Inc.']);
  });

  testWidgets('cash-only portfolio still shows cash rows', (tester) async {
    await _pumpPortfolio(tester, _EmptyPortfolioRepository(cash: 500));
    expect(find.text('No holdings yet'), findsNothing);
    final rows = _tableRows(tester);
    expect(rows.keys, ['Cash', 'KRW']);
    expect(rows['KRW']!.sublist(4, 6), ['₩500', '100.0%']);
  });

  testWidgets('portfolio warns about stale FX values without metadata', (
    tester,
  ) async {
    final repository = _StaleFxPortfolioRepository();

    await _pumpPortfolio(tester, repository);

    expect(find.textContaining('FX USD/KRW'), findsNothing);
    expect(find.textContaining('local-cache'), findsNothing);
    expect(
      find.textContaining('The FX rate is stale, missing, or a fallback value'),
      findsNothing,
    );
  });
}

Future<void> _pumpPortfolio(
  WidgetTester tester,
  MockInvestmentRepository repository, {
  Size size = const Size(1280, 900),
}) async {
  await pumpScreen(tester, PortfolioScreen(repository: repository), size: size);
  await tester.pumpAndSettle();
}

class _EmptyPortfolioRepository extends MockInvestmentRepository {
  _EmptyPortfolioRepository({this.cash = 0}) : super.seeded();

  final double cash;

  @override
  Future<List<TransactionRecord>> getTransactions() async => const [];

  @override
  Future<PortfolioSnapshot> getSnapshot() async {
    return PortfolioSnapshot(
      holdings: const [],
      cashBalances: {'KRW': cash},
      refreshedAt: DateTime(2026, 6, 1),
    );
  }
}

class _StaleFxPortfolioRepository extends MockInvestmentRepository {
  _StaleFxPortfolioRepository() : super.seeded();

  @override
  Future<PortfolioSnapshot> getSnapshot() async {
    final snapshot = await super.getSnapshot();
    return snapshot.copyWith(
      fxFreshness: const DataFreshness(
        source: 'local-cache',
        status: DataFreshnessStatus.stale,
        message: 'USD/KRW refresh unavailable; using previous rate.',
      ),
    );
  }
}

Map<String, List<String>> _tableRows(WidgetTester tester) {
  final table = tester.widget<DataTable>(find.byType(DataTable));
  final columns = table.columns.map((column) => (column.label as Text).data);
  expect(columns, [
    'Asset',
    'Qty',
    'Avg cost',
    'Price',
    'Value',
    'Weight',
    'Day %',
    'Unrealized P&L',
    'Realized P&L',
  ]);
  return {
    for (final row in table.rows)
      ((row.cells.first.child is SizedBox
                  ? (row.cells.first.child as SizedBox).child
                  : row.cells.first.child)
              as Text)
          .data!: [
        for (final cell in row.cells)
          switch (cell.child) {
            Text(:final data) => data!,
            SizedBox(child: Text(:final data)) => data!,
            _ => '',
          },
      ],
  };
}

class _KnownPortfolioRepository extends MockInvestmentRepository {
  _KnownPortfolioRepository({this.fundSectorOverride}) : super.seeded();

  final String? fundSectorOverride;

  static const apple = Asset(
    ticker: 'AAPL',
    name: 'Apple Inc.',
    type: AssetType.stock,
    market: 'US',
    sector: 'Technology',
  );
  static const fund = Asset(
    ticker: 'FUND',
    name: 'Fund',
    type: AssetType.etf,
    market: 'US',
    sector: 'Funds',
  );
  static const koreanStock = Asset(
    ticker: '123456.KS',
    name: 'Korean Stock',
    type: AssetType.stock,
    market: 'KR',
    sector: '',
    currency: 'KRW',
  );
  static const bitcoin = Asset(
    ticker: 'KRW-BTC',
    name: 'Bitcoin',
    type: AssetType.crypto,
    market: 'UPBIT',
    sector: 'Digital assets',
    currency: 'KRW',
  );

  @override
  Future<PortfolioSnapshot> getSnapshot() async => PortfolioSnapshot(
    holdings: const [
      Holding(
        asset: apple,
        quantity: 1,
        averagePrice: 10,
        latestPrice: 40,
        dayChangePercent: .02,
      ),
      Holding(asset: fund, quantity: 1, averagePrice: 25, latestPrice: 20),
      Holding(
        asset: koreanStock,
        quantity: 1,
        averagePrice: 1200,
        latestPrice: 1500,
      ),
      Holding(asset: bitcoin, quantity: 1, averagePrice: 100, latestPrice: 100),
    ],
    cashBalances: const {'KRW': 1400, 'USD': 10},
    exchangeRates: const {'KRW': 1, 'USD': 100},
    refreshedAt: DateTime.utc(2026, 8, 4),
  );

  @override
  Future<AssetProfile?> getAssetProfile(String assetTicker) async {
    final sectorOverride = switch (assetTicker) {
      'AAPL' => 'Custom sector',
      'FUND' => fundSectorOverride,
      _ => null,
    };
    return sectorOverride == null
        ? null
        : AssetProfile.create(
            assetTicker: assetTicker,
            nameOverride: null,
            sectorOverride: sectorOverride,
            memo: '',
          );
  }

  @override
  Future<List<TransactionRecord>> getTransactions() async => [
    _trade(apple, TransactionType.buy, 1, 3, 10),
    _trade(apple, TransactionType.sell, 2, 1, 20, fees: 1),
    _trade(apple, TransactionType.sell, 3, 1, 15),
    _trade(fund, TransactionType.buy, 4, 2, 25),
    _trade(fund, TransactionType.sell, 5, 1, 21),
  ];

  TransactionRecord _trade(
    Asset asset,
    TransactionType type,
    int day,
    double quantity,
    double price, {
    double fees = 0,
  }) => TransactionRecord(
    id: 'trade-$day',
    asset: asset,
    type: type,
    date: DateTime.utc(2026, 8, day),
    quantity: quantity,
    price: price,
    fees: fees,
    tax: 0,
    memo: '',
  );
}
