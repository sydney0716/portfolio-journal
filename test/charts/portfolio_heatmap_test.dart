import 'dart:ui' show SemanticsAction;

import 'package:portfolio_journal/charts/portfolio_heatmap.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _koreanAsset = Asset(
  ticker: '005930.KS',
  name: 'Samsung Electronics',
  type: AssetType.stock,
  market: 'KR',
  sector: 'Semiconductors',
  currency: 'KRW',
);

const _appleAsset = Asset(
  ticker: 'AAPL',
  name: 'Apple',
  type: AssetType.stock,
  market: 'US',
  sector: 'Technology',
  currency: 'USD',
);

const _microsoftAsset = Asset(
  ticker: 'MSFT',
  name: 'Microsoft',
  type: AssetType.stock,
  market: 'US',
  sector: 'Technology',
  currency: 'USD',
);

const _energyAsset = Asset(
  ticker: 'XOM',
  name: 'Exxon Mobil',
  type: AssetType.stock,
  market: 'US',
  sector: 'Energy',
  currency: 'USD',
);

void main() {
  for (final metric in PortfolioHeatmapMetric.values) {
    testWidgets(
      'cash tiles use base values and stay neutral for ${metric.label}',
      (tester) async {
        final semantics = tester.ensureSemantics();
        Holding? selected;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: SizedBox(
                width: 640,
                child: PortfolioHeatmap(
                  holdings: const [
                    Holding(
                      asset: _koreanAsset,
                      quantity: 1,
                      averagePrice: 90000,
                      latestPrice: 99000,
                      dayChangePercent: 0.025,
                    ),
                  ],
                  cashBalances: const {'KRW': 70000, 'USD': -100},
                  exchangeRates: const {'KRW': 1, 'USD': 1400},
                  metric: metric,
                  onHoldingSelected: (holding) => selected = holding,
                ),
              ),
            ),
          ),
        );

        final krw = find.text('Cash KRW');
        final usd = find.text('Cash USD');
        expect(find.text('Cash'), findsOneWidget);
        expect(
          find.text(
            metric == PortfolioHeatmapMetric.dayChange ? '+2.5%' : '+10.0%',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('%'), findsOneWidget);
        final tiles = find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              (widget.decoration as BoxDecoration?)?.color ==
                  AppTheme.surfaceHover,
        );
        final krwSize = tester.getSize(find.ancestor(of: krw, matching: tiles));
        final usdSize = tester.getSize(find.ancestor(of: usd, matching: tiles));
        expect(
          usdSize.width * usdSize.height,
          closeTo(2 * krwSize.width * krwSize.height, 0.01),
        );
        final usdSemantics = tester.getSemantics(usd).getSemanticsData();
        expect(usdSemantics.flagsCollection.isButton, isFalse);
        expect(usdSemantics.hasAction(SemanticsAction.tap), isFalse);
        await tester.tap(usd);
        expect(selected, isNull);
        await tester.tap(find.text('Samsung Electronics'));
        expect(selected?.asset, _koreanAsset);
        semantics.dispose();
      },
    );
  }

  testWidgets('zero cash balances do not create a group or need FX', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PortfolioHeatmap(
            holdings: [],
            cashBalances: {'KRW': 0, 'USD': 0},
            exchangeRates: {'KRW': 1},
          ),
        ),
      ),
    );

    expect(find.textContaining('Cash'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('heatmap reports the selected holding', (tester) async {
    Holding? selected;
    const holding = Holding(
      asset: _appleAsset,
      quantity: 10,
      averagePrice: 150,
      latestPrice: 200,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: SizedBox(
            width: 640,
            child: PortfolioHeatmap(
              holdings: const [holding],
              exchangeRates: const {'USD': 1.0},
              onHoldingSelected: (holding) => selected = holding,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Apple'));

    expect(selected?.asset.ticker, 'AAPL');
  });

  testWidgets('heatmap tile supports keyboard activation', (tester) async {
    Holding? selected;
    const holding = Holding(
      asset: _appleAsset,
      quantity: 10,
      averagePrice: 150,
      latestPrice: 200,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: SizedBox(
            width: 640,
            child: PortfolioHeatmap(
              holdings: const [holding],
              exchangeRates: const {'USD': 1},
              onHoldingSelected: (holding) => selected = holding,
            ),
          ),
        ),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(selected?.asset.ticker, 'AAPL');
  });

  testWidgets('heatmap uses taller chart heights', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: SizedBox(
            width: 640,
            child: PortfolioHeatmap(
              holdings: [
                Holding(
                  asset: _appleAsset,
                  quantity: 10,
                  averagePrice: 150,
                  latestPrice: 200,
                ),
              ],
              exchangeRates: {'USD': 1.0},
            ),
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byType(PortfolioHeatmap)).height, 380);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: SizedBox(
            width: 480,
            child: PortfolioHeatmap(
              holdings: [
                Holding(
                  asset: _appleAsset,
                  quantity: 10,
                  averagePrice: 150,
                  latestPrice: 200,
                ),
              ],
              exchangeRates: {'USD': 1.0},
            ),
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byType(PortfolioHeatmap)).height, 420);
  });

  testWidgets('heatmap without callback has no button or tap semantics', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: SizedBox(
            width: 640,
            child: PortfolioHeatmap(
              holdings: [
                Holding(
                  asset: _appleAsset,
                  quantity: 10,
                  averagePrice: 150,
                  latestPrice: 200,
                ),
              ],
              exchangeRates: {'USD': 1},
            ),
          ),
        ),
      ),
    );

    final tile = tester.widget<InkWell>(find.byType(InkWell));
    final semanticsData = tester
        .getSemantics(find.text('Apple'))
        .getSemanticsData();

    expect(tile.onTap, isNull);
    expect(semanticsData.flagsCollection.isButton, isFalse);
    expect(semanticsData.hasAction(SemanticsAction.tap), isFalse);
    semantics.dispose();
  });

  testWidgets('heatmap labels Korean listings by name and marks day change', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: SizedBox(
            width: 480,
            child: PortfolioHeatmap(
              holdings: [
                Holding(
                  asset: _koreanAsset,
                  quantity: 2,
                  averagePrice: 90000,
                  latestPrice: 99000,
                  dayChangePercent: 0.025,
                ),
              ],
              exchangeRates: {'KRW': 1.0},
            ),
          ),
        ),
      ),
    );

    expect(find.text('Samsung Electronics'), findsOneWidget);
    expect(find.text('005930.KS'), findsNothing);
    expect(find.text('₩99,000'), findsOneWidget);
    expect(find.text('₩198,000'), findsOneWidget);
    expect(find.textContaining('Last'), findsNothing);
    expect(find.text('+2.5%'), findsOneWidget);
    expect(find.text('Semiconductors'), findsOneWidget);
  });

  testWidgets('heatmap can show unrealized P/L instead of day change', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: SizedBox(
            width: 480,
            child: PortfolioHeatmap(
              holdings: [
                Holding(
                  asset: _koreanAsset,
                  quantity: 1,
                  averagePrice: 90000,
                  latestPrice: 99000,
                  dayChangePercent: 0.025,
                ),
              ],
              exchangeRates: {'KRW': 1.0},
              metric: PortfolioHeatmapMetric.gainLoss,
            ),
          ),
        ),
      ),
    );

    expect(find.text('+10.0%'), findsOneWidget);
    expect(find.text('+2.5%'), findsNothing);
  });

  testWidgets('heatmap shows unavailable marker for missing day change', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: SizedBox(
            width: 480,
            child: PortfolioHeatmap(
              holdings: [
                Holding(
                  asset: _koreanAsset,
                  quantity: 1,
                  averagePrice: 90000,
                  latestPrice: 99000,
                ),
              ],
              exchangeRates: {'KRW': 1.0},
            ),
          ),
        ),
      ),
    );

    expect(find.text('-'), findsOneWidget);
    expect(find.text('+10.0%'), findsNothing);
  });

  testWidgets('heatmap groups assets by sector', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: SizedBox(
            width: 640,
            child: PortfolioHeatmap(
              holdings: [
                Holding(
                  asset: _appleAsset,
                  quantity: 10,
                  averagePrice: 150,
                  latestPrice: 200,
                  dayChangePercent: 0.012,
                ),
                Holding(
                  asset: _microsoftAsset,
                  quantity: 6,
                  averagePrice: 300,
                  latestPrice: 350,
                  dayChangePercent: -0.006,
                ),
                Holding(
                  asset: _energyAsset,
                  quantity: 20,
                  averagePrice: 80,
                  latestPrice: 100,
                  dayChangePercent: 0.004,
                ),
              ],
              exchangeRates: {'USD': 1.0},
            ),
          ),
        ),
      ),
    );

    expect(find.text('Technology'), findsOneWidget);
    expect(find.text('Energy'), findsOneWidget);
    expect(find.text('Apple'), findsOneWidget);
    expect(find.text('Microsoft'), findsOneWidget);
    expect(find.text('Exxon Mobil'), findsOneWidget);
    expect(find.text('AAPL'), findsNothing);
  });

  testWidgets('heatmap shows USD assets in native currency', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: SizedBox(
            width: 480,
            child: PortfolioHeatmap(
              holdings: [
                Holding(
                  asset: _appleAsset,
                  quantity: 10,
                  averagePrice: 150,
                  latestPrice: 200,
                  dayChangePercent: 0.012,
                ),
              ],
              exchangeRates: {'KRW': 1.0, 'USD': 1400.0},
            ),
          ),
        ),
      ),
    );

    expect(find.text(r'$200.00'), findsOneWidget);
    expect(find.text(r'$2,000.00'), findsOneWidget);
  });
}
