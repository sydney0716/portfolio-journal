import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/widgets/price_history_panel.dart';

void main() {
  test('long history ranges use the server range labels', () {
    expect(MarketHistoryRange.fromLabel('3y'), MarketHistoryRange.threeYears);
    expect(MarketHistoryRange.fromLabel('5Y'), MarketHistoryRange.fiveYears);
    expect(MarketHistoryRange.fromLabel('All'), MarketHistoryRange.all);
    expect(MarketHistoryRange.all.label, 'ALL');
    expect(MarketHistoryRange.all.buttonLabel, 'All');
  });

  for (final width in [320.0, 800.0]) {
    testWidgets('all history ranges are selectable at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 700);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      const asset = Asset(
        ticker: 'AAPL',
        name: 'Apple',
        type: AssetType.stock,
        market: 'US',
        sector: 'Technology',
        currency: 'USD',
      );
      final requested = <MarketHistoryRange>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PriceHistoryPanel(
              ticker: asset.ticker,
              loadHistory: (range) async {
                requested.add(range);
                return AssetPriceHistory.unavailable(
                  asset: asset,
                  range: range,
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(requested, [MarketHistoryRange.sixMonths]);
      for (final label in ['1M', '3M', '6M', '1Y', '3Y', '5Y', 'All']) {
        expect(find.text(label), findsOneWidget);
      }
      for (final label in ['3Y', '5Y', 'All']) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      expect(requested, [
        MarketHistoryRange.sixMonths,
        MarketHistoryRange.threeYears,
        MarketHistoryRange.fiveYears,
        MarketHistoryRange.all,
      ]);
      expect(tester.takeException(), isNull);
    });
  }
}
