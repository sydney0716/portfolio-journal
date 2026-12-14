import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/screens/portfolio_screen.dart';
import 'package:portfolio_journal/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/mock_investment_repository.dart';

const _duplicateLabelAssetOne = Asset(
  ticker: '000001.KS',
  name: 'Shared Company',
  type: AssetType.stock,
  market: 'KR',
  sector: 'Testing',
  currency: 'KRW',
);

const _duplicateLabelAssetTwo = Asset(
  ticker: '000002.KS',
  name: 'Shared Company',
  type: AssetType.stock,
  market: 'KR',
  sector: 'Testing',
  currency: 'KRW',
);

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
    expect(find.text('Cash'), findsOneWidget);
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
        .getTopLeft(find.byKey(const ValueKey('allocation-pie-chart-canvas')))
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

  testWidgets('portfolio holdings use mobile cards on compact widths', (
    tester,
  ) async {
    final repository = MockInvestmentRepository.seeded();

    await _pumpPortfolio(tester, repository, size: const Size(390, 900));

    final appleCard = find.byKey(const ValueKey('compact-holding-AAPL'));
    final samsungCard = find.byKey(const ValueKey('compact-holding-005930.KS'));

    expect(find.byType(DataTable), findsNothing);
    expect(appleCard, findsOneWidget);
    expect(samsungCard, findsOneWidget);
    expect(
      find.descendant(of: appleCard, matching: find.text('AAPL')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: appleCard, matching: find.text('Apple Inc.')),
      findsNothing,
    );
    expect(
      find.descendant(
        of: samsungCard,
        matching: find.text('Samsung Electronics'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: samsungCard, matching: find.text('005930.KS')),
      findsNothing,
    );
    expect(find.text('Qty'), findsWidgets);
    expect(find.text('Value'), findsWidgets);
    expect(find.text('Avg value'), findsWidgets);
    expect(find.text('P & L'), findsWidgets);
    expect(find.text('Current price'), findsWidgets);
    expect(
      find.descendant(of: appleCard, matching: find.text('42')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: appleCard, matching: find.text(r'$8,250.90')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: appleCard, matching: find.text(r'$174.20')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: appleCard, matching: find.text(r'+$934.50 (+12.8%)')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: appleCard, matching: find.text(r'$196.45')),
      findsOneWidget,
    );
  });

  testWidgets('compact holding cards open asset details', (tester) async {
    final repository = MockInvestmentRepository.seeded();

    await _pumpPortfolio(tester, repository, size: const Size(390, 900));

    await tester.tap(find.byKey(const ValueKey('compact-holding-AAPL')));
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

  testWidgets('portfolio allocation toggle switches round graph grouping', (
    tester,
  ) async {
    final repository = MockInvestmentRepository.seeded();

    await _pumpPortfolio(tester, repository);

    expect(find.text('Type'), findsWidgets);
    expect(find.text('Currency'), findsOneWidget);
    expect(find.text('Assets'), findsOneWidget);
    expect(find.text('Stock'), findsWidgets);

    await tester.tap(find.text('Currency'));
    await tester.pumpAndSettle();

    expect(find.text('USD'), findsOneWidget);
    expect(find.text('KRW'), findsOneWidget);

    await tester.tap(find.text('Assets'));
    await tester.pumpAndSettle();

    expect(find.text('AAPL'), findsWidgets);
  });

  testWidgets('asset allocation legend opens asset details', (tester) async {
    final repository = MockInvestmentRepository.seeded();

    await _pumpPortfolio(tester, repository);

    await tester.tap(find.text('Assets'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('allocation-legend-AAPL')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('asset-detail-top-row')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('asset-detail-header-name')))
          .data,
      'Apple Inc.',
    );
  });

  testWidgets('duplicate allocation labels open the exact selected ticker', (
    tester,
  ) async {
    final repository = _DuplicateLabelPortfolioRepository();

    await _pumpPortfolio(tester, repository);

    await tester.tap(find.text('Assets'));
    await tester.pumpAndSettle();
    expect(find.text('Shared Company'), findsAtLeastNWidgets(2));

    await tester.tap(find.byKey(const Key('allocation-legend-000002.KS')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('asset-detail-top-row')), findsOneWidget);
    expect(find.text('000002.KS'), findsOneWidget);
    expect(find.text('000001.KS'), findsNothing);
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
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: Scaffold(body: PortfolioScreen(repository: repository)),
    ),
  );
  await tester.pumpAndSettle();
}

class _EmptyPortfolioRepository extends MockInvestmentRepository {
  _EmptyPortfolioRepository() : super.seeded();

  @override
  Future<PortfolioSnapshot> getSnapshot() async {
    return PortfolioSnapshot(
      holdings: const [],
      cashBalances: const {'KRW': 0},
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

class _DuplicateLabelPortfolioRepository extends MockInvestmentRepository {
  _DuplicateLabelPortfolioRepository() : super.seeded();

  @override
  List<Asset> get allAssets => const [
    _duplicateLabelAssetOne,
    _duplicateLabelAssetTwo,
  ];

  @override
  Future<PortfolioSnapshot> getSnapshot() async {
    return PortfolioSnapshot(
      holdings: const [
        Holding(
          asset: _duplicateLabelAssetOne,
          quantity: 1,
          averagePrice: 100,
          latestPrice: 100,
        ),
        Holding(
          asset: _duplicateLabelAssetTwo,
          quantity: 1,
          averagePrice: 200,
          latestPrice: 200,
        ),
      ],
      cashBalances: const {'KRW': 0},
      exchangeRates: const {'KRW': 1},
      refreshedAt: DateTime(2026, 8, 4),
    );
  }

  @override
  Future<List<TransactionRecord>> getTransactions() async => const [];
}
