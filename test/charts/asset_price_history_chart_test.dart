import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/charts/asset_price_history_chart.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/models/chart_indicator.dart';
import 'package:portfolio_journal/charts/asset_trend_chart.dart'
    show trendDateLabels;
import 'package:portfolio_journal/theme/app_theme.dart';

void main() {
  testWidgets('SuperTrend legend and tag use the active trend color', (
    tester,
  ) async {
    final indicator = ChartIndicator.tryCreate(ChartIndicatorKind.superTrend, {
      'atrPeriod': 2,
      'multiplier': 1,
    }, enabled: true)!;
    for (final (lastClose, trend, level) in [
      (110.0, AppTheme.positive, '104.50'),
      (102.0, AppTheme.negative, '104.00'),
    ]) {
      await _showChart(
        tester,
        _testHistory(close: (i) => i == 59 ? lastClose : 102),
        indicators: [indicator],
      );
      final legend = tester.widget<Text>(find.text('ST 2 1  $level'));
      expect(legend.style!.color, trend);
      final tag = find.ancestor(
        of: find.text('\$$level'),
        matching: find.byWidgetPredicate(
          (widget) => widget is ColoredBox && widget.color == trend,
        ),
      );
      expect(tag, findsOneWidget);
    }
  });

  testWidgets('volume panes show gaps and compact OBV legend and axis', (
    tester,
  ) async {
    final indicators = [
      ChartIndicator.initial(ChartIndicatorKind.mfi),
      ChartIndicator.initial(ChartIndicatorKind.obv),
    ];
    await _showChart(
      tester,
      _testHistory(close: (i) => 80 + i.toDouble()),
      indicators: indicators,
    );
    expect(find.text('MFI 14  –'), findsOneWidget);
    expect(find.text('OBV  –'), findsOneWidget);
    expect(find.text('20'), findsOneWidget);
    expect(find.text('80'), findsOneWidget);

    await _showChart(
      tester,
      _testHistory(close: (i) => 80 + i.toDouble(), volume: 208474.6),
      indicators: indicators,
    );
    expect(find.text('OBV  12.3M'), findsOneWidget);
    final axisValue = find.ancestor(
      of: find.text('12.3M'),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is ColoredBox && widget.color == AppTheme.chartPalette[1],
      ),
    );
    expect(axisValue, findsOneWidget);
  });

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

  for (final (price, spread, currency, labels) in [
    (.5, .035, 'USD', [r'$0.475', r'$0.525']),
    (220.0, 13.0, 'USD', [r'$210.00', r'$230.00']),
    (85000.0, 1800.0, 'KRW', ['₩83,000', '₩87,000']),
  ]) {
    testWidgets('price ticks around $price use round currency steps', (
      tester,
    ) async {
      final history = _testHistory(
        currency: currency,
        close: (_) => price,
        spread: spread,
      );
      await _showChart(tester, history);
      for (final label in labels) {
        expect(find.text(label), findsOneWidget);
      }
    });
  }

  testWidgets(
    'close and overlapping indicator tags use distinct filled labels',
    (tester) async {
      final history = _testHistory(close: (i) => i == 59 ? 219.99 : 220.0);
      final latest = find.byKey(const Key('asset-chart-latest-close'));
      final rsi = ChartIndicator.initial(ChartIndicatorKind.rsi);
      final unavailableAverage = ChartIndicator.tryCreate(
        ChartIndicatorKind.movingAverage,
        {'period': 100},
        enabled: true,
      )!;
      await _showChart(
        tester,
        history,
        indicators: [unavailableAverage, unavailableAverage, rsi],
      );
      final unshifted = tester.getCenter(latest);
      await _showChart(
        tester,
        history,
        indicators: [...ChartIndicator.defaults, rsi],
        averageCost: 219.99,
      );
      final closeFill = find.descendant(
        of: latest,
        matching: find.byType(ColoredBox),
      );
      expect(tester.widget<ColoredBox>(closeFill).color, AppTheme.negative);
      final closeText = find.descendant(
        of: latest,
        matching: find.byType(Text),
      );
      expect(tester.widget<Text>(closeText).style!.color, AppTheme.background);
      expect(tester.getCenter(latest), unshifted);

      Rect boundsFor(Color color) => tester.getRect(
        find.byWidgetPredicate(
          (widget) => widget is ColoredBox && widget.color == color,
        ),
      );
      final tags = [
        AppTheme.negative,
        AppTheme.text,
        ...AppTheme.chartPalette.take(3),
      ].map(boundsFor).toList();
      for (var i = 0; i < tags.length; i++) {
        for (final other in tags.skip(i + 1)) {
          expect(tags[i].overlaps(other), isFalse);
        }
      }
      // The close occupies the nearby round tick, which has no independent text.
      expect(find.text(r'$220.00'), findsNWidgets(2));

      final axis = tester.getRect(
        find.byKey(const Key('asset-chart-price-axis')),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: axis.centerLeft - const Offset(200, 0));
      await mouse.moveTo(Offset(axis.left - 200, tags.first.center.dy));
      await tester.pump();
      final hover = find.byKey(const Key('asset-chart-crosshair-value'));
      expect(tester.getRect(hover).overlaps(tags.first), isTrue);
      final hoverFill = find.descendant(
        of: hover,
        matching: find.byType(ColoredBox),
      );
      expect(tester.widget<ColoredBox>(hoverFill).color, AppTheme.surfaceHover);
      // The crosshair is painted later in the same stack.
      final stack = find
          .ancestor(of: latest, matching: find.byType(Stack))
          .first;
      final fills = tester
          .widgetList<ColoredBox>(
            find.descendant(of: stack, matching: find.byType(ColoredBox)),
          )
          .toList();
      expect(
        fills.indexOf(tester.widget<ColoredBox>(hoverFill)),
        greaterThan(fills.indexOf(tester.widget<ColoredBox>(closeFill))),
      );
    },
  );

  testWidgets(
    'average cost uses the existing scale and tags its nearest edge',
    (tester) async {
      final history = _testHistory(close: (i) => 100.0 + i);
      final chart = find.byKey(const Key('asset-candle-chart'));
      final painter = find
          .descendant(of: chart, matching: find.byType(CustomPaint))
          .first;
      final tag = find.byKey(const Key('asset-chart-average-cost'));
      final latest = find.byKey(const Key('asset-chart-latest-close'));
      final axis = find.byKey(const Key('asset-chart-price-axis'));
      final lineColor = AppTheme.text.withValues(alpha: .42);
      bool isAverageLine(Symbol method, List<dynamic> args) =>
          method == #drawLine &&
          isSameColorAs(lineColor).matches((args[2] as Paint).color, {});

      await _showChart(tester, history);
      final lastClose = tester.getRect(latest);
      final plot = tester.getRect(axis);
      final tickLabel = find.text(r'$150.00');
      final tick = tester.getRect(tickLabel);
      expect(tag, findsNothing);
      expect(painter, isNot(paints..something(isAverageLine)));

      await _showChart(tester, history, averageCost: 130);
      // Candle extremes are 99 and 160, padded by 15% of their span.
      final y = plot.bottom - (130 - 89.85) / (169.15 - 89.85) * plot.height;
      expect(tester.getCenter(tag).dy, closeTo(y, .001));
      expect(
        painter,
        paints
          ..something((method, args) {
            if (!isAverageLine(method, args)) return false;
            final (start, end) = (args[0] as Offset, args[1] as Offset);
            expect(start.dx, tester.getRect(chart).left + 12);
            expect(end.dx, plot.left);
            expect(start.dy, closeTo(y, .001));
            expect(end.dy, closeTo(y, .001));
            return true;
          })
          ..rect(),
      );
      final label = find.descendant(of: tag, matching: find.byType(Text));
      final text = tester.widget<Text>(label);
      expect(text.data, r'$130.00');
      expect(text.style!.color, AppTheme.background);
      expect(tester.getRect(latest), lastClose);
      expect(tester.getRect(tickLabel), tick);

      for (final (cost, caption, above) in [
        (500.0, r'↑ $500.00', true),
        (10.0, r'↓ $10.00', false),
      ]) {
        await _showChart(tester, history, averageCost: cost);
        expect(tester.widget<Text>(label).data, caption);
        final bounds = tester.getRect(tag);
        expect(
          above ? bounds.top : bounds.bottom,
          above ? plot.top : plot.bottom,
        );
        expect(tester.getRect(latest), lastClose);
        expect(tester.getRect(tickLabel), tick);
        expect(painter, isNot(paints..something(isAverageLine)));
      }
    },
  );

  testWidgets('right margin keeps the latest readout and omits the date', (
    tester,
  ) async {
    final history = _testHistory(close: (i) => 100.0 + i);
    await _showChart(tester, history);
    final plotRight = tester
        .getRect(find.byKey(const Key('asset-chart-price-axis')))
        .left;
    final plotLeft =
        tester.getTopLeft(find.byKey(const Key('asset-candle-chart'))).dx + 12;
    Offset point(double fraction) =>
        Offset(plotLeft + (plotRight - plotLeft) * fraction, 145);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: point(.94));
    await mouse.moveTo(point(.94));
    await tester.pump();
    expect(find.text('Mon 2026-05-18'), findsOneWidget);
    final date = find.byKey(const Key('asset-chart-crosshair-date'));
    await mouse.moveTo(point(.98));
    await tester.pump();
    expect(date, findsNothing);
    expect(find.text(r'C $159.00'), findsOneWidget);
    expect(
      find.byKey(const Key('asset-chart-crosshair-value')),
      findsOneWidget,
    );

    final drag = await tester.startGesture(point(.7));
    await drag.moveBy(const Offset(-30, 0));
    await drag.moveBy(const Offset(-30, 0));
    await drag.moveBy(const Offset(-1000, 0));
    await drag.up();
    await mouse.moveTo(point(.49));
    await tester.pump();
    expect(date, findsOneWidget);
    await mouse.moveTo(point(.51));
    await tester.pump();
    expect(date, findsNothing);
    expect(find.text(r'C $159.00'), findsOneWidget);
  });

  testWidgets(
    'axis drag is independent of time and double-tap resets the scale',
    (tester) async {
      final history = _testHistory(close: (i) => 100.0 + i);
      final marker = (
        date: history.candles[29].time,
        kind: PriceHistoryMarkerKind.buy,
        text: 'Buy at the midpoint',
      );
      List<PriceHistoryMarker>? tapped;
      await _showChart(
        tester,
        history,
        markers: [marker],
        onMarkerTap: (items) => tapped = items,
        averageCost: 131,
      );
      final axis = find.byKey(const Key('asset-chart-price-axis'));
      final hover = tester.getCenter(axis) - const Offset(400, 65);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: hover);
      final priceTag = find.byKey(const Key('asset-chart-crosshair-value'));
      final dateTag = find.byKey(const Key('asset-chart-crosshair-date'));
      String label(Finder tag) => tester
          .widget<Text>(find.descendant(of: tag, matching: find.byType(Text)))
          .data!;
      Future<void> moveToPlot() async {
        await mouse.moveTo(hover);
        await tester.pump();
      }

      await moveToPlot();
      final autoPrice = label(priceTag);
      final date = label(dateTag);
      final count = _chartLabel('XYZ daily candle chart, 60 candles.');
      await mouse.moveTo(tester.getCenter(axis));
      await tester.pump();
      expect(
        RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.resizeUpDown,
      );
      await tester.drag(axis, const Offset(0, 70));
      await tester.pump();
      await moveToPlot();
      final manualPrice = label(priceTag);
      expect(manualPrice, isNot(autoPrice));
      expect(label(dateTag), date);
      expect(count, findsOneWidget);

      final badge = find.byKey(
        const ValueKey((29, PriceHistoryMarkerKind.buy)),
      );
      await tester.tapAt(tester.getCenter(badge));
      expect(tapped, [marker]);

      await tester.tap(axis);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(axis);
      await tester.pumpAndSettle();
      await moveToPlot();
      expect(label(priceTag), autoPrice);

      await tester.drag(axis, const Offset(0, 70));
      await tester.pump();
      await tester.sendEventToBinding(
        PointerScrollEvent(position: hover, scrollDelta: const Offset(0, -150)),
      );
      await tester.pump();
      expect(count, findsNothing);
      expect(label(priceTag), manualPrice);
      await tester.dragFrom(hover, const Offset(150, 0));
      await mouse.moveTo(hover + const Offset(1, 0));
      await tester.pump();
      expect(label(priceTag), manualPrice);
      final pannedDate = label(dateTag);
      final readout = tester.widget<Wrap>(
        find.byKey(const Key('asset-chart-readout')),
      );
      await _showChart(tester, history, averageCost: 132);
      expect(
        label(find.byKey(const Key('asset-chart-average-cost'))),
        r'$132.00',
      );
      expect(label(dateTag), pannedDate);
      expect(label(priceTag), manualPrice);
      expect(
        tester
            .widget<Wrap>(find.byKey(const Key('asset-chart-readout')))
            .children
            .cast<Text>()
            .map((text) => text.data),
        readout.children.cast<Text>().map((text) => text.data),
      );
      expect(count, findsNothing);

      await _showChart(tester, history, range: MarketHistoryRange.sixMonths);
      await mouse.moveTo(hover);
      await tester.pump(const Duration(milliseconds: 40));
      expect(label(priceTag), autoPrice);
    },
  );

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

    final point = tester.getTopLeft(chart) + const Offset(355, 380);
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
    final middle = tester.getTopLeft(chart) + const Offset(355, 140);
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
    await mouse.moveTo(middle + const Offset(20, 0));
    await tester.pump();
    expect(find.text(r'C $105.00'), findsOneWidget);

    await pan(-1);
    await mouse.moveTo(middle - const Offset(165, 0));
    await tester.pump();
    expect(find.text(r'C $157.00'), findsOneWidget);
    await pan(1);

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

AssetPriceHistory _testHistory({
  required double Function(int) close,
  String currency = 'USD',
  double spread = 1,
  double? volume,
}) {
  final asset = Asset(
    ticker: 'XYZ',
    name: 'Example',
    type: AssetType.stock,
    market: 'US',
    sector: 'Example',
    currency: currency,
  );
  return AssetPriceHistory(
    asset: asset,
    currency: currency,
    range: MarketHistoryRange.all,
    interval: MarketHistoryInterval.oneDay,
    freshness: const DataFreshness(),
    candles: [
      for (var i = 0; i < 60; i++)
        AssetPriceCandle(
          time: DateTime.utc(2026, 5, 18 - 59 + i),
          open: close(i) - spread / 2,
          high: close(i) + spread,
          low: close(i) - spread,
          close: close(i),
          volume: volume,
        ),
    ],
  );
}

Future<void> _showChart(
  WidgetTester tester,
  AssetPriceHistory history, {
  MarketHistoryRange range = MarketHistoryRange.all,
  List<ChartIndicator> indicators = const [],
  List<PriceHistoryMarker> markers = const [],
  ValueChanged<List<PriceHistoryMarker>>? onMarkerTap,
  double? averageCost,
}) => tester.pumpWidget(
  MaterialApp(
    theme: AppTheme.dark(),
    home: Scaffold(
      body: AssetPriceHistoryChart(
        history: history,
        height: 320,
        averageCost: averageCost,
        range: range,
        indicators: indicators,
        markers: markers,
        onMarkerTap: onMarkerTap,
      ),
    ),
  ),
);
