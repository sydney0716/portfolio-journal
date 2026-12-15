import 'package:portfolio_journal/charts/portfolio_heatmap.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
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
  const tiger = Asset(
    ticker: 'TIGER',
    name: 'TIGER 차이나AI소프트웨어',
    type: AssetType.etf,
    market: 'KR',
    sector: 'Technology',
    currency: 'KRW',
  );
  const kodex = Asset(
    ticker: 'KODEX',
    name: 'KODEX 미국나스닥100',
    type: AssetType.etf,
    market: 'KR',
    sector: 'Growth',
    currency: 'KRW',
  );

  testWidgets('ETFs with different saved sectors share one group', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PortfolioHeatmap(
            holdings: [
              Holding(
                asset: tiger,
                quantity: 2,
                averagePrice: 9000,
                latestPrice: 10000,
              ),
              Holding(
                asset: kodex,
                quantity: 1,
                averagePrice: 12000,
                latestPrice: 13000,
              ),
            ],
            exchangeRates: {'KRW': 1},
          ),
        ),
      ),
    );

    expect(find.text('ETF'), findsOneWidget);
    expect(find.text('Technology'), findsNothing);
    expect(find.text('Growth'), findsNothing);
    expect(find.text(tiger.name), findsOneWidget);
    expect(find.text(kodex.name), findsOneWidget);
  });

  testWidgets('Korean tile names wrap, shrink and finally truncate', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    Holding? selected;
    for (final (width, detailCount, truncated) in [
      (360.0, 3, false),
      (360.0, 2, false),
      (96.0, 1, false),
      (40.0, 0, true),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: SizedBox(
              width: width,
              child: PortfolioHeatmap(
                holdings: [
                  const Holding(
                    asset: tiger,
                    quantity: 2,
                    averagePrice: 9000,
                    latestPrice: 9900,
                    dayChangePercent: 0.025,
                  ),
                  if (detailCount == 2)
                    const Holding(
                      asset: kodex,
                      quantity: 10,
                      averagePrice: 12000,
                      latestPrice: 13000,
                    ),
                ],
                exchangeRates: const {'KRW': 1},
                onHoldingSelected: (holding) => selected = holding,
              ),
            ),
          ),
        ),
      );

      final name = find.text(tiger.name);
      final percent = find.text('+2.5%');
      final price = find.text('₩9,900');
      final value = find.text('₩19,800');
      final paragraph = tester.renderObject<RenderParagraph>(name);
      expect(paragraph.didExceedMaxLines, truncated);
      final nameText = tester.widget<Text>(name);
      expect(nameText.maxLines, 2);
      expect(nameText.style!.fontSize, inInclusiveRange(9, 15));
      if (width == 96) {
        expect(nameText.style!.fontSize, lessThan(15));
        expect(tester.getSize(name).height, greaterThan(20));
      }
      if (truncated) expect(nameText.style!.fontSize, 9);
      expect(percent, detailCount >= 1 ? findsOneWidget : findsNothing);
      expect(price, detailCount >= 2 ? findsOneWidget : findsNothing);
      expect(value, detailCount >= 3 ? findsOneWidget : findsNothing);
      if (detailCount == 3) {
        expect(tester.getTopLeft(name).dx, tester.getTopLeft(percent).dx);
        expect(tester.getTopLeft(name).dx, tester.getTopLeft(value).dx);
        expect(
          tester.getBottomLeft(name).dy,
          lessThan(tester.getTopLeft(percent).dy),
        );
        expect(
          tester.getTopLeft(price).dx,
          greaterThan(tester.getTopRight(percent).dx),
        );
        expect(tester.getBottomLeft(value).dy, 412);
      }
      expect(tester.takeException(), isNull);
      final label =
          '${tiger.name}, holding value ₩19,800, current price ₩9,900, day change +2.5%';
      final tileSemantics = tester.getSemantics(name).getSemanticsData();
      expect(tileSemantics.label, contains(label));
      expect(tileSemantics.hasAction(SemanticsAction.tap), isTrue);
      await tester.tap(name);
      expect(selected?.asset, tiger);
    }
    semantics.dispose();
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
