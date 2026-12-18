import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/charts/asset_price_history_chart.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/models/chart_indicator.dart';
import 'package:portfolio_journal/charts/asset_trend_chart.dart'
    show trendDateLabels;
import 'package:portfolio_journal/theme/app_theme.dart';

void main() {
  test('calendar labels cover one-month and five-year trading windows', () {
    final short = [
      for (var i = 1; i <= 31; i++)
        if (DateTime.utc(2026, 5, i).weekday <= DateTime.friday)
          DateTime.utc(2026, 5, i),
    ];
    expect(
      trendDateLabels(
        short,
        maxLabels: 6,
        tradingDays: true,
      ).map((tick) => tick.$2),
      ['5/4', '5/11', '5/18', '5/25'],
    );

    final long = [
      for (var i = 0; i <= 1826; i++)
        if (DateTime.utc(2021, 1, 1 + i).weekday <= DateTime.friday)
          DateTime.utc(2021, 1, 1 + i),
    ];
    expect(
      trendDateLabels(
        long,
        maxLabels: 6,
        tradingDays: true,
      ).map((tick) => tick.$2),
      ['2021', '2022', '2023', '2024', '2025', '2026'],
    );
  });

  testWidgets('panes share the hover candle and disabled panes take no space', (
    tester,
  ) async {
    const asset = Asset(
      ticker: 'XYZ',
      name: 'Example',
      type: AssetType.stock,
      market: 'US',
      sector: 'Example',
      currency: 'USD',
    );
    final rsi = ChartIndicator.initial(ChartIndicatorKind.rsi);
    final macd = ChartIndicator.initial(ChartIndicatorKind.macd);
    final history = AssetPriceHistory(
      asset: asset,
      range: MarketHistoryRange.all,
      interval: MarketHistoryInterval.oneDay,
      currency: 'USD',
      freshness: const DataFreshness(),
      candles: [
        for (var i = 0; i < 60; i++)
          AssetPriceCandle(
            time: DateTime.utc(2026, 1, i + 1),
            open: 100 + i.toDouble(),
            high: 101 + i.toDouble(),
            low: 99 + i.toDouble(),
            close: 100 + i.toDouble(),
          ),
      ],
    );

    Future<void> show({required bool enabled}) => tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: AssetPriceHistoryChart(
            history: history,
            height: 320,
            range: MarketHistoryRange.all,
            indicators: [
              ...ChartIndicator.defaults,
              rsi.withEnabled(enabled),
              macd,
            ],
          ),
        ),
      ),
    );

    await show(enabled: true);
    final chart = find.byKey(const Key('asset-candle-chart'));
    expect(tester.getSize(chart).height, 560);
    expect(find.text('MA 20  149.50'), findsOneWidget);
    expect(find.text('RSI 14  100.00'), findsOneWidget);

    final point = tester.getTopLeft(chart) + const Offset(370, 380);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: point);
    await mouse.moveTo(point);
    await tester.pump();
    expect(find.text(r'C $130.00'), findsOneWidget);
    expect(find.text('MA 20  120.50'), findsOneWidget);

    await show(enabled: false);
    expect(tester.getSize(chart).height, 440);
    expect(find.textContaining('RSI 14'), findsNothing);
    expect(find.textContaining('MACD 12 26 9'), findsOneWidget);
  });

  testWidgets('scroll anchors the readout and drag clamps at both ends', (
    tester,
  ) async {
    const asset = Asset(
      ticker: 'XYZ',
      name: 'Example',
      type: AssetType.stock,
      market: 'US',
      sector: 'Example',
      currency: 'USD',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: AssetPriceHistoryChart(
            height: 320,
            range: MarketHistoryRange.all,
            history: AssetPriceHistory(
              asset: asset,
              range: MarketHistoryRange.all,
              interval: MarketHistoryInterval.oneDay,
              currency: 'USD',
              freshness: const DataFreshness(),
              candles: [
                for (var i = 0; i < 60; i++)
                  AssetPriceCandle(
                    time: DateTime.utc(2026, 1, i + 1),
                    open: 99 + i.toDouble(),
                    high: 101 + i.toDouble(),
                    low: 98 + i.toDouble(),
                    close: 100 + i.toDouble(),
                    volume: 1000 + i.toDouble(),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    final chart = find.byKey(const Key('asset-candle-chart'));
    final middle = tester.getTopLeft(chart) + const Offset(370, 140);
    expect(find.text(r'C $159.00'), findsOneWidget);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: middle);
    await mouse.moveTo(middle);
    await tester.pump();
    for (final value in [
      r'O $129.00',
      r'H $131.00',
      r'L $128.00',
      r'C $130.00',
      '+0.78%',
      'Vol 1,030',
    ]) {
      expect(find.text(value), findsOneWidget);
    }

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: middle,
        scrollDelta: const Offset(0, -2000),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await tester.pump();
    expect(_chartLabel('XYZ daily candle chart, 10 candles.'), findsOneWidget);
    expect(find.text(r'C $130.00'), findsOneWidget);

    Future<void> pan(double direction) async {
      final drag = await tester.startGesture(middle);
      await drag.moveBy(Offset(25 * direction, 0));
      await drag.moveBy(Offset(4500 * direction, 0));
      await drag.up();
    }

    await pan(1);
    await mouse.moveTo(middle + const Offset(3, 0));
    await tester.pump();
    expect(find.text(r'C $105.00'), findsOneWidget);

    await pan(-1);
    await mouse.moveTo(middle + const Offset(4, 0));
    await tester.pump();
    expect(find.text(r'C $155.00'), findsOneWidget);

    // A trackpad pinch zooms out around the same focal candle.
    await tester.sendEventToBinding(PointerPanZoomStartEvent(position: middle));
    await tester.sendEventToBinding(
      PointerPanZoomUpdateEvent(position: middle, scale: .75),
    );
    await tester.sendEventToBinding(
      PointerPanZoomUpdateEvent(position: middle, scale: .5),
    );
    await tester.sendEventToBinding(PointerPanZoomEndEvent(position: middle));
    await tester.pump();
    expect(_chartLabel('XYZ daily candle chart, 20 candles.'), findsOneWidget);

    // Two touch pointers can pinch back into the chart.
    final left = await tester.startGesture(middle - const Offset(30, 0));
    final right = await tester.startGesture(middle + const Offset(30, 0));
    for (var i = 0; i < 3; i++) {
      await left.moveBy(const Offset(-35, 0));
      await right.moveBy(const Offset(35, 0));
    }
    await left.up();
    await right.up();
    await tester.pump();
    expect(_chartLabel('XYZ daily candle chart, 10 candles.'), findsOneWidget);
  });
}

Finder _chartLabel(String label) => find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.label == label,
);
