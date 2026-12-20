import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/accounting/performance_history.dart';
import 'package:portfolio_journal/charts/allocation_pie.dart';
import 'package:portfolio_journal/charts/asset_trend_chart.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/models/performance_market_history.dart';
import 'package:portfolio_journal/screens/dashboard_screen.dart';
import 'package:portfolio_journal/screens/portfolio_screen.dart';
import 'package:portfolio_journal/services/portfolio_server_client.dart';
import 'package:portfolio_journal/theme/app_theme.dart';

import 'support/mock_investment_repository.dart';
import 'support/pump_screen.dart';

const _asset = Asset(
  ticker: 'ACME',
  name: 'Acme Corp',
  type: AssetType.stock,
  market: 'US',
  sector: 'Industrials',
);

final _refreshedAt = DateTime(2026, 6, 1, 9, 30);

void main() {
  testWidgets(
    'trend failure preserves the dashboard and retry enables chart controls',
    (tester) async {
      final pending = Completer<PerformanceHistory?>();
      final repository = _DashboardRepository(
        () async => _snapshot(cash: 120),
        historyLoader: (live, retry) {
          if (!retry) return pending.future;
          return Future.value(_history(live));
        },
      );
      await _pumpDashboard(tester, repository);
      await tester.pump();
      expect(find.text('₩120'), findsWidgets);
      expect(find.text('Asset trend'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(
        find.textContaining('This month', findRichText: true),
        findsNothing,
      );
      pending.completeError(const PortfolioServerException('Unavailable'));
      await tester.pumpAndSettle();
      expect(find.text('History unavailable'), findsOneWidget);
      expect(find.byType(AllocationPie), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('History unavailable'), findsNothing);
      expect(
        find.text('This month  +₩20 (+20.0%)', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.text('Total return  ₩0 (+20.0%)', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('NASDAQ  0.0%'), findsOneWidget);
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.text('NASDAQ  +20.0%'), findsOneWidget);
      final nasdaq = find.ancestor(
        of: find.text('NASDAQ  +20.0%'),
        matching: find.byType(FilterChip),
      );
      await tester.tap(nasdaq);
      await tester.pumpAndSettle();
      expect(tester.widget<FilterChip>(nasdaq).selected, isFalse);
      final plot = find.byKey(const Key('asset-trend-plot'));
      await tester.tapAt(tester.getTopRight(plot) + const Offset(-4, 10));
      await tester.pumpAndSettle();
      expect(find.text('2026-07-01  ₩120'), findsOneWidget);
      expect(find.text('NASDAQ  +20.0%'), findsOneWidget); // Legend only.
    },
  );

  for (final succeeds in [true, false]) {
    testWidgets(
      'trend refresh keeps history until it ${succeeds ? 'updates' : 'fails'}',
      (tester) async {
        final original = _snapshot(cash: 120);
        final refreshed = _snapshot(cash: 150);
        final pending = Completer<PerformanceHistory?>();
        final oldHistory = _history(original);
        final newHistory = _history(refreshed);
        final repository = _DashboardRepository(
          () async => original,
          refreshLoader: () async => refreshed,
          historyLoader: (live, retry) => identical(live, original)
              ? Future.value(oldHistory)
              : pending.future,
        );
        final dashboard = await _pumpDashboard(tester, repository);
        await tester.pumpAndSettle();
        final chart = find.byType(AssetTrendChart);
        Finder summary(String label) => find.text(label, findRichText: true);

        await dashboard.refreshPrices();
        await tester.pump();
        await tester.pump();
        expect(find.text('₩150'), findsWidgets);
        expect(tester.widget<AssetTrendChart>(chart).history, same(oldHistory));
        expect(summary('This month  +₩20 (+20.0%)'), findsOneWidget);
        expect(summary('Total return  ₩0 (+20.0%)'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);

        if (succeeds) {
          pending.complete(newHistory);
          await tester.pumpAndSettle();
          expect(
            tester.widget<AssetTrendChart>(chart).history,
            same(newHistory),
          );
          expect(summary('This month  +₩50 (+50.0%)'), findsOneWidget);
          expect(summary('Total return  ₩0 (+50.0%)'), findsOneWidget);
        } else {
          pending.completeError(const PortfolioServerException('Unavailable'));
          await tester.pumpAndSettle();
          expect(chart, findsNothing);
          expect(find.text('History unavailable'), findsOneWidget);
          expect(find.text('Retry'), findsOneWidget);
          expect(
            find.textContaining('This month', findRichText: true),
            findsNothing,
          );
          expect(summary('Total return  ₩0'), findsOneWidget);
        }
      },
    );
  }

  testWidgets('switching repositories clears trend history immediately', (
    tester,
  ) async {
    final original = _snapshot(cash: 120);
    final pending = Completer<PerformanceHistory?>();
    final first = _DashboardRepository(
      () async => original,
      historyLoader: (live, _) async => _history(live),
    );
    final second = _DashboardRepository(
      () async => _snapshot(cash: 150),
      historyLoader: (_, _) => pending.future,
    );
    final dashboard = await _pumpDashboard(tester, first);
    await tester.pumpAndSettle();
    expect(find.byType(AssetTrendChart), findsOneWidget);

    expect(await _pumpDashboard(tester, second), same(dashboard));
    expect(find.byType(AssetTrendChart), findsNothing);
    await tester.pump();
    await tester.pump();
    expect(find.byType(AssetTrendChart), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    pending.complete(_history(_snapshot(cash: 150)));
    await tester.pumpAndSettle();
    expect(find.byType(AssetTrendChart), findsOneWidget);
    expect(
      find.text('Total return  ₩0 (+50.0%)', findRichText: true),
      findsOneWidget,
    );
  });

  for (final status in [DataFreshnessStatus.stale, DataFreshnessStatus.fresh]) {
    testWidgets('dashboard total marker with ${status.label} prices', (
      tester,
    ) async {
      final repository = _DashboardRepository(
        () async => _snapshot(
          holdings: const [
            Holding(
              asset: _asset,
              quantity: 10,
              averagePrice: 8,
              latestPrice: 12,
            ),
          ],
          cash: 50,
          priceFreshness: DataFreshness(status: status),
        ),
      );

      await _pumpDashboard(tester, repository);
      await tester.pumpAndSettle();

      final marker = find.byKey(const Key('valuation-stale-marker'));
      final total = find.text('₩170');
      expect(total, findsOneWidget);
      if (status == DataFreshnessStatus.fresh) {
        expect(marker, findsNothing);
      } else {
        final label = find.descendant(of: marker, matching: find.text('Stale'));
        expect(label, findsOneWidget);
        expect(tester.widget<Text>(label).semanticsLabel, 'Stale data');
        expect(tester.widget<Text>(label).style?.color, AppTheme.amber);
        expect(
          tester.getTopLeft(marker).dx - tester.getTopRight(total).dx,
          AppTheme.space8,
        );
        final totalRow = find.ancestor(
          of: marker,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Row &&
                widget.crossAxisAlignment == CrossAxisAlignment.baseline,
          ),
        );
        expect(find.descendant(of: totalRow, matching: total), findsOneWidget);
      }
    });
  }

  for (final age in [Duration.zero, const Duration(days: 85)]) {
    testWidgets('indicator freshness is concise for age $age', (tester) async {
      final repository = _DashboardRepository(
        () async => _snapshot(),
        marketIndicatorsLoader: () async => [
          MarketIndicator(
            id: 'USD_KRW',
            label: 'USD/KRW',
            value: 1400,
            dayChangePercent: 0,
            type: MarketIndicatorType.exchangeRate,
            asOf: DateTime.now().toUtc().subtract(age),
            status: DataFreshnessStatus.fresh,
          ),
        ],
      );
      await _pumpDashboard(tester, repository);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('indicator-freshness-USD_KRW')),
        age == Duration.zero ? findsNothing : findsOneWidget,
      );
      expect(find.text('fresh'), findsNothing);
      expect(find.textContaining(RegExp(r'\bold\b')), findsNothing);
      expect(
        find.text('Stale'),
        age == Duration.zero ? findsNothing : findsOneWidget,
      );
    });
  }
  for (final age in [Duration.zero, const Duration(days: 4)]) {
    testWidgets(
      'Toss fetch age controls indicator and valuation markers ($age)',
      (tester) async {
        final fetchedAt = DateTime.now().toUtc().subtract(age);
        await _pumpDashboard(
          tester,
          _DashboardRepository(
            () async => PortfolioSnapshot(
              holdings: const [],
              cashBalances: const {'USD': 5},
              exchangeRates: const {'USD': 1400},
              refreshedAt: _refreshedAt,
              fxFreshness: DataFreshness(source: 'toss', fetchedAt: fetchedAt),
            ),
            marketIndicatorsLoader: () async => [
              for (final (id, label) in [
                ('KOSPI', 'KOSPI'),
                ('KOSDAQ', 'KOSDAQ'),
                ('USD_KRW', 'USD/KRW'),
              ])
                MarketIndicator(
                  id: id,
                  label: label,
                  value: 1400,
                  dayChangePercent: 0,
                  source: 'toss',
                  fetchedAt: fetchedAt,
                ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Stale'),
          age == Duration.zero ? findsNothing : findsNWidgets(4),
        );
      },
    );
  }

  testWidgets('dashboard shows compact portfolio summary', (tester) async {
    final holding = Holding(
      asset: _asset,
      quantity: 10,
      averagePrice: 8,
      latestPrice: 12,
    );
    final transaction = TransactionRecord(
      id: 'txn-test',
      asset: _asset,
      side: TransactionSide.buy,
      date: DateTime(2026, 5, 3),
      quantity: 2,
      price: 12.5,
      fees: 0,
      tax: 0,
      memo: '',
    );
    final repository = _DashboardRepository(
      () async => _snapshot(holdings: [holding], cash: 50),
      transactionsLoader: () async => [transaction],
    );

    await _pumpDashboard(tester, repository);
    await tester.pumpAndSettle();

    expect(find.text('Refresh'), findsNothing);
    expect(find.textContaining('Last local refresh'), findsNothing);
    expect(find.text('Portfolio overview'), findsNothing);
    expect(find.text('₩170'), findsOneWidget);
    expect(find.textContaining('Total portfolio value'), findsNothing);
    expect(find.textContaining('Cash:'), findsNothing);
    expect(find.text('₩50 KRW cash'), findsNothing);
    expect(find.text('Holdings'), findsOneWidget);
    expect(find.text('Invested'), findsNothing);
    expect(find.text('Cash (KRW)'), findsWidgets);
    expect(find.text('Cash KRW'), findsNothing);
    expect(find.text('Total'), findsNothing);
    expect(find.text('₩120'), findsWidgets);
    expect(find.text('₩50'), findsWidgets);
    expect(find.text('Unrealized P&L'), findsOneWidget);
    expect(find.text('Realized P&L'), findsNothing);
    expect(find.text('Total return  +₩40', findRichText: true), findsOneWidget);
    expect(find.text('Recent activity'), findsNothing);
    expect(find.text('Buy ACME'), findsNothing);
    expect(find.text(r'2026-05-03 - 2 units at $12.50'), findsNothing);
    expect(find.text('KOSPI'), findsNothing);
    expect(find.text('S&P 500'), findsNothing);
    expect(find.text('NASDAQ'), findsNothing);
    expect(find.text('USD/KRW'), findsNothing);
    expect(find.text('Portfolio concentration'), findsNothing);
  });

  testWidgets('dashboard shows a useful empty portfolio state', (tester) async {
    final repository = _DashboardRepository(() async => _snapshot());

    await _pumpDashboard(tester, repository);
    await tester.pumpAndSettle();

    expect(find.text('No portfolio data yet'), findsOneWidget);
    expect(find.text('No allocation yet'), findsNothing);
    expect(find.byType(AllocationPie), findsNothing);
    expect(find.text('Cash KRW'), findsNothing);
    expect(find.text('No transactions recorded yet'), findsNothing);
    expect(find.text('₩0'), findsWidgets);
  });

  testWidgets('dashboard shows a cash-only pie and table', (tester) async {
    final repository = _DashboardRepository(
      () async => PortfolioSnapshot(
        holdings: const [],
        cashBalances: const {'KRW': 0, 'USD': 5},
        exchangeRates: const {'USD': 1400},
        refreshedAt: _refreshedAt,
      ),
    );

    await _pumpDashboard(tester, repository);
    await tester.pumpAndSettle();

    expect(find.text('No portfolio data yet'), findsNothing);
    expect(find.text('Cash (USD) 100.0%'), findsOneWidget);
    expect(find.text('₩7,000'), findsWidgets);
    expect(find.text('Cash (USD)'), findsNWidgets(2)); // Summary and table.
    expect(find.text(r'$5.00'), findsNWidgets(2));
    expect(find.textContaining('Cash (KRW)'), findsNothing);
    expect(find.text('P/L'), findsNothing);
  });

  testWidgets('dashboard keeps allocation grouping control off the page', (
    tester,
  ) async {
    final holding = Holding(
      asset: _asset,
      quantity: 10,
      averagePrice: 8,
      latestPrice: 12,
    );
    final repository = _DashboardRepository(
      () async => _snapshot(holdings: [holding], cash: 50),
    );

    await _pumpDashboard(tester, repository);
    await tester.pumpAndSettle();

    expect(find.text('Type'), findsNothing);
    expect(find.text('Currency'), findsNothing);
    expect(find.text('Assets'), findsNothing);
    expect(find.text('Stock'), findsNothing);
  });

  testWidgets('dashboard wraps returns and stacks the pie above the table', (
    tester,
  ) async {
    const holding = Holding(
      asset: _asset,
      quantity: 10000,
      averagePrice: 8000,
      latestPrice: 12000,
      dayChangePercent: .05,
    );
    final repository = _DashboardRepository(
      () async =>
          _snapshot(holdings: [holding]).copyWith(realizedGainLoss: -50000000),
    );
    await pumpScreen(
      tester,
      DashboardScreen(repository: repository),
      size: const Size(320, 800),
    );
    await tester.pumpAndSettle();

    final today = find.text('Today  +₩5,714,286 (+5.0%)', findRichText: true);
    final totalReturn = find.text(
      'Total return  -₩10,000,000',
      findRichText: true,
    );
    final pie = find.byType(AllocationPie);
    final table = find.byType(DataTable);
    expect(
      tester
          .widget<RichText>(today)
          .text
          .getSpanForPosition(const TextPosition(offset: 8))
          ?.style
          ?.color,
      AppTheme.positive,
    );
    expect(
      tester
          .widget<RichText>(totalReturn)
          .text
          .getSpanForPosition(const TextPosition(offset: 15))
          ?.style
          ?.color,
      AppTheme.negative,
    );
    expect(
      tester.getTopLeft(totalReturn).dy,
      greaterThan(tester.getTopLeft(today).dy),
    );
    expect(tester.getBottomLeft(pie).dy, lessThan(tester.getTopLeft(table).dy));
    expect(tester.takeException(), isNull);

    await tester.binding.setSurfaceSize(const Size(1280, 800));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(totalReturn).dy, tester.getTopLeft(today).dy);
    expect(tester.getTopRight(pie).dx, lessThan(tester.getTopLeft(table).dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets('dashboard sorts holdings across markets and keeps cash last', (
    tester,
  ) async {
    const krwAsset = Asset(
      ticker: 'KR',
      name: 'KR Stock',
      market: 'KR',
      type: AssetType.stock,
      sector: '',
      currency: 'KRW',
    );
    const usdAsset = Asset(
      ticker: 'US',
      name: 'US Stock',
      market: 'US',
      type: AssetType.stock,
      sector: '',
      currency: 'USD',
    );
    final repository = _DashboardRepository(
      () async => PortfolioSnapshot(
        holdings: const [
          Holding(
            asset: krwAsset,
            quantity: 10,
            averagePrice: 8,
            latestPrice: 12,
          ),
          Holding(
            asset: usdAsset,
            quantity: 1,
            averagePrice: 1,
            latestPrice: 2,
          ),
        ],
        refreshedAt: _refreshedAt,
        cashBalances: const {'KRW': -50},
        exchangeRates: const {'USD': 1400},
      ),
    );
    final currencyMode = ValueNotifier(HoldingsCurrencyMode.native);
    addTearDown(currencyMode.dispose);
    await pumpScreen(
      tester,
      ValueListenableBuilder(
        valueListenable: currencyMode,
        builder: (context, mode, child) =>
            DashboardScreen(repository: repository, holdingsCurrencyMode: mode),
      ),
      size: const Size(1280, 800),
    );
    await tester.pumpAndSettle();

    DataTable table() => tester.widget<DataTable>(find.byType(DataTable));
    expect(table().columns.map((column) => (column.label as Text).data), [
      'Asset',
      'Qty',
      'Avg cost',
      'Value',
      'Unrealized P&L',
    ]);
    expect(table().rows.map((row) => row.key), [
      const ValueKey('US'),
      const ValueKey('KR'),
      null,
    ]);
    expect(table().rows.last.cells[1], DataCell.empty);
    expect(table().rows.last.cells[2], DataCell.empty);
    expect((table().rows.last.cells[3].child as Text).data, '-₩50');
    expect(table().rows.last.cells[4], DataCell.empty);
    expect(find.text(r'+$1.00 (+100.0%)'), findsOneWidget);

    await tester.tap(find.text('Value'));
    await tester.pumpAndSettle();
    expect(table().rows.map((row) => row.key), [
      const ValueKey('KR'),
      const ValueKey('US'),
      null,
    ]);
    currencyMode.value = HoldingsCurrencyMode.krw;
    await tester.pumpAndSettle();
    expect(find.text('+₩1,400 (+100.0%)'), findsOneWidget);
    expect(table().sortAscending, isTrue);
  });

  testWidgets('dashboard holding row opens asset details', (tester) async {
    final holding = Holding(
      asset: _asset,
      quantity: 10,
      averagePrice: 8,
      latestPrice: 12,
      dayChangePercent: 0.05,
    );
    final transaction = TransactionRecord(
      id: 'acme-buy',
      asset: _asset,
      type: TransactionType.buy,
      date: DateTime(2026, 5, 3),
      quantity: 10,
      price: 8,
      fees: 0,
      tax: 0,
      memo: 'Opened the position.',
    );
    final repository = _DashboardRepository(
      () async => _snapshot(holdings: [holding]),
      transactionsLoader: () async => [transaction],
    );

    await _pumpDashboard(tester, repository);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Acme Corp'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('asset-detail-top-row')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('asset-detail-header-name')))
          .data,
      'ACME',
    );
    expect(find.byKey(const Key('asset-transaction-acme-buy')), findsOneWidget);
  });

  testWidgets('dashboard market indicators show percent moves and decimals', (
    tester,
  ) async {
    final repository = _DashboardRepository(
      () async => _snapshot(),
      marketIndicatorsLoader: () async => [
        const MarketIndicator(
          id: 'KOSPI',
          label: 'KOSPI',
          value: 3005.10,
          dayChangePercent: 0.051,
        ),
        const MarketIndicator(
          id: 'SP500',
          label: 'S&P 500',
          value: 5500,
          dayChangePercent: 0.019,
        ),
        const MarketIndicator(
          id: 'IXIC',
          label: 'NASDAQ',
          value: 17850.40,
          dayChangePercent: 0.01234,
        ),
        const MarketIndicator(
          id: 'KOSDAQ',
          label: 'KOSDAQ',
          value: 905.40,
          dayChangePercent: -0.0034,
        ),
        const MarketIndicator(
          id: 'USD_KRW',
          label: 'USD/KRW',
          value: 1388.50,
          dayChangePercent: 0.00234,
          type: MarketIndicatorType.exchangeRate,
        ),
      ],
    );

    await _pumpDashboard(tester, repository);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('market-indicator-strip')), findsOneWidget);
    expect(find.text('3,005.10'), findsOneWidget);
    expect(find.text('+5.10%'), findsOneWidget);
    expect(find.text('5,500.0'), findsOneWidget);
    expect(find.text('+1.9%'), findsOneWidget);
    expect(find.text('17,850.40'), findsOneWidget);
    expect(find.text('+1.23%'), findsOneWidget);
    expect(find.text('905.40'), findsOneWidget);
    expect(find.text('-0.34%'), findsOneWidget);
    expect(find.text('₩1,388.50'), findsOneWidget);
    expect(find.text('+0.23%'), findsOneWidget);

    final rowTop = tester.getTopLeft(find.text('USD/KRW')).dy;
    expect(tester.getTopLeft(find.text('S&P 500')).dy, closeTo(rowTop, 1));
    expect(tester.getTopLeft(find.text('NASDAQ')).dy, closeTo(rowTop, 1));
    expect(tester.getTopLeft(find.text('KOSPI')).dy, closeTo(rowTop, 1));
    expect(tester.getTopLeft(find.text('KOSDAQ')).dy, closeTo(rowTop, 1));
  });

  testWidgets('dashboard shows loading state while local data is pending', (
    tester,
  ) async {
    final completer = Completer<PortfolioSnapshot>();
    final repository = _DashboardRepository(() => completer.future);

    await _pumpDashboard(tester, repository);
    await tester.pump();

    expect(find.text('Loading portfolio'), findsOneWidget);
    expect(find.text('Reading local portfolio records.'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    completer.complete(_snapshot());
    await tester.pumpAndSettle();
  });

  testWidgets('dashboard keeps holdings in place during refresh', (
    tester,
  ) async {
    final completer = Completer<PortfolioSnapshot>();
    const holding = Holding(
      asset: _asset,
      quantity: 10,
      averagePrice: 8,
      latestPrice: 12,
    );
    final repository = _DashboardRepository(
      () async => _snapshot(holdings: [holding], cash: 50),
      refreshLoader: () => completer.future,
    );

    final dashboard = await _pumpDashboard(tester, repository);
    await tester.pumpAndSettle();
    final holdingRow = find.text(_asset.name);
    final initialHoldingRow = tester.getRect(holdingRow);

    unawaited(dashboard.refreshPrices());
    await tester.pump();

    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.getRect(holdingRow), initialHoldingRow);

    completer.complete(_snapshot(holdings: [holding], cash: 60));
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('₩60'), findsWidgets);
  });

  testWidgets('dashboard shows retryable error state', (tester) async {
    final repository = _DashboardRepository(
      () async => throw StateError('local data unavailable'),
    );

    await _pumpDashboard(tester, repository);
    await tester.pumpAndSettle();

    expect(find.text('Dashboard data could not be loaded'), findsOneWidget);
    expect(find.text('Technical details'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);
  });

  testWidgets('dashboard falls back when market indicators are unavailable', (
    tester,
  ) async {
    final repository = _DashboardRepository(
      () async => _snapshot(),
      marketIndicatorsLoader: () async {
        throw const PortfolioServerException('Offline', statusCode: 503);
      },
    );

    await _pumpDashboard(tester, repository);
    await tester.pumpAndSettle();

    expect(find.text('Dashboard data could not be loaded'), findsNothing);
    expect(find.text('KOSPI'), findsNothing);
    expect(find.text('S&P 500'), findsNothing);
    expect(find.text('NASDAQ'), findsNothing);
    expect(find.text('USD/KRW'), findsNothing);
  });

  testWidgets('dashboard hides market indicator source status', (tester) async {
    final repository = _DashboardRepository(
      () async => _snapshot(),
      marketIndicatorsLoader: () async => [
        const MarketIndicator(
          id: 'KOSPI',
          label: 'KOSPI',
          value: 3005.10,
          dayChangePercent: 0.005,
          source: 'server-cache',
          status: DataFreshnessStatus.stale,
        ),
      ],
    );

    await _pumpDashboard(tester, repository);
    await tester.pumpAndSettle();

    expect(find.text('KOSPI'), findsOneWidget);
    expect(find.textContaining('server-cache'), findsNothing);
    expect(find.text('server-cache · stale'), findsNothing);
  });

  testWidgets('dashboard keeps data without a message when refresh fails', (
    tester,
  ) async {
    final holding = Holding(
      asset: _asset,
      quantity: 10,
      averagePrice: 8,
      latestPrice: 12,
    );
    final repository = _DashboardRepository(
      () async => _snapshot(holdings: [holding], cash: 50),
      refreshLoader: () async => throw StateError('bad app token'),
    );

    final dashboard = await _pumpDashboard(tester, repository);
    await tester.pumpAndSettle();

    await dashboard.refreshPrices();
    await tester.pumpAndSettle();

    expect(find.text('₩170'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('dashboard omits stale quote banners', (tester) async {
    final holding = Holding(
      asset: _asset,
      quantity: 10,
      averagePrice: 8,
      latestPrice: 12,
    );
    final repository = _DashboardRepository(
      () async => _snapshot(
        holdings: [holding],
        priceFreshness: const DataFreshness(
          source: 'server-cache',
          status: DataFreshnessStatus.stale,
          message: 'Server quote cache is stale.',
        ),
      ),
    );

    await _pumpDashboard(tester, repository);
    await tester.pumpAndSettle();

    expect(find.textContaining('Portfolio prices'), findsNothing);
    expect(find.textContaining('server-cache'), findsNothing);
    expect(
      find.textContaining('Some asset prices are stale or missing'),
      findsNothing,
    );
  });

  testWidgets('dashboard omits repeated FX banners', (tester) async {
    final holding = Holding(
      asset: _asset,
      quantity: 10,
      averagePrice: 8,
      latestPrice: 12,
    );
    final repository = _DashboardRepository(
      () async => _snapshot(
        holdings: [holding],
        fxFreshness: const DataFreshness(
          source: 'local-cache',
          status: DataFreshnessStatus.stale,
          message: 'USD/KRW refresh unavailable; using previous rate.',
        ),
      ),
    );

    await _pumpDashboard(tester, repository);
    await tester.pumpAndSettle();

    expect(find.textContaining('FX USD/KRW'), findsNothing);
    expect(find.textContaining('local-cache'), findsNothing);
    expect(
      find.textContaining('The FX rate is stale, missing, or a fallback value'),
      findsNothing,
    );
  });

  testWidgets('dashboard shows no message on a failed outcome', (tester) async {
    final holding = Holding(
      asset: _asset,
      quantity: 10,
      averagePrice: 8,
      latestPrice: 12,
    );
    final failed = RefreshOutcome.failed(
      attemptedAt: DateTime.utc(2026, 6, 1, 9, 45),
      source: 'server-cache',
      message: 'Server quote refresh failed.',
    );
    final repository = _DashboardRepository(
      () async => _snapshot(holdings: [holding], cash: 50),
      refreshLoader: () async => _snapshot(
        holdings: [holding],
        cash: 50,
        refreshOutcome: failed,
        priceFreshness: failed.toPriceFreshness(asOf: _refreshedAt),
      ),
    );

    final dashboard = await _pumpDashboard(tester, repository);
    await tester.pumpAndSettle();

    await dashboard.refreshPrices();
    await tester.pumpAndSettle();

    expect(find.text('₩170'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.textContaining('Server quote refresh failed'), findsNothing);
    expect(find.textContaining('cached data'), findsNothing);
    expect(find.textContaining('Latest prices refreshed'), findsNothing);
  });
}

Future<DashboardScreenState> _pumpDashboard(
  WidgetTester tester,
  MockInvestmentRepository repository,
) async {
  await pumpScreen(tester, DashboardScreen(repository: repository));
  return tester.state<DashboardScreenState>(find.byType(DashboardScreen));
}

PortfolioSnapshot _snapshot({
  List<Holding> holdings = const [],
  double cash = 0,
  DataFreshness? priceFreshness,
  DataFreshness? fxFreshness,
  RefreshOutcome? refreshOutcome,
}) {
  return PortfolioSnapshot(
    holdings: holdings,
    cashBalance: cash,
    exchangeRates: const {'KRW': 1, 'USD': 1},
    refreshedAt: _refreshedAt,
    priceFreshness: priceFreshness,
    fxFreshness: fxFreshness,
    refreshOutcome: refreshOutcome,
  );
}

PerformanceHistory _history(PortfolioSnapshot live) {
  final today = DateTime.utc(2026, 7, 1);
  final start = DateTime.utc(2026, 1, 1);
  return PerformanceHistory.calculate(
    transactions: [
      TransactionRecord(
        id: 'deposit',
        asset: const Asset(
          ticker: 'KRW',
          name: 'KRW',
          type: AssetType.cash,
          market: 'CASH',
          sector: '',
          currency: 'KRW',
        ),
        type: TransactionType.deposit,
        date: start,
        quantity: 1,
        price: 100,
        fees: 0,
        tax: 0,
        memo: '',
      ),
    ],
    openingCash: const {},
    live: live,
    market: PerformanceMarketHistory(
      closes: const {},
      usdKrw: [(date: start, close: 1000)],
      benchmarks: {
        for (final benchmark in PerformanceBenchmark.values)
          benchmark: [
            (date: start.subtract(const Duration(days: 1)), close: 100),
            (date: DateTime.utc(2026, 2, 1), close: 120),
          ],
      },
    ),
    today: today,
  );
}

class _DashboardRepository extends MockInvestmentRepository {
  _DashboardRepository(
    this._snapshotLoader, {
    this._refreshLoader,
    this.historyLoader,
    Future<List<TransactionRecord>> Function()? transactionsLoader,
    Future<List<MarketIndicator>> Function()? marketIndicatorsLoader,
  }) : _transactionsLoader =
           transactionsLoader ?? (() async => const <TransactionRecord>[]),
       _marketIndicatorsLoader =
           marketIndicatorsLoader ?? (() async => const <MarketIndicator>[]),
       super.seeded();

  final Future<PortfolioSnapshot> Function() _snapshotLoader;
  final Future<PortfolioSnapshot> Function()? _refreshLoader;
  final Future<List<TransactionRecord>> Function() _transactionsLoader;
  final Future<List<MarketIndicator>> Function() _marketIndicatorsLoader;

  final Future<PerformanceHistory?> Function(PortfolioSnapshot, bool)?
  historyLoader;

  @override
  Future<PerformanceHistory?> getPerformanceHistory(
    PortfolioSnapshot live, {
    required DateTime now,
    bool retry = false,
  }) async => historyLoader?.call(live, retry);

  @override
  Future<PortfolioSnapshot> getSnapshot() {
    return _snapshotLoader();
  }

  @override
  Future<List<TransactionRecord>> getTransactions() {
    return _transactionsLoader();
  }

  @override
  Future<List<MarketIndicator>> getMarketIndicators() {
    return _marketIndicatorsLoader();
  }

  @override
  Future<PortfolioSnapshot> refresh() {
    return (_refreshLoader ?? _snapshotLoader)();
  }
}
