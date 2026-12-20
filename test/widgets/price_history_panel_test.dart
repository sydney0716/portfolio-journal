import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/models/chart_indicator.dart';
import 'package:portfolio_journal/services/price_history_session.dart';
import 'package:portfolio_journal/widgets/chart_detail_app_bar.dart';
import 'package:portfolio_journal/widgets/price_history_panel.dart';

void main() {
  test('long history ranges use the server range labels', () {
    expect(MarketHistoryRange.fromLabel('3y'), MarketHistoryRange.threeYears);
    expect(MarketHistoryRange.fromLabel('5Y'), MarketHistoryRange.fiveYears);
    expect(MarketHistoryRange.fromLabel('All'), MarketHistoryRange.all);
    expect(MarketHistoryRange.all.label, 'ALL');
    expect(MarketHistoryRange.all.buttonLabel, 'All');
  });

  testWidgets('wide chart and message states reserve the same pane height', (
    tester,
  ) async {
    final session = PriceHistorySession()
      ..setIndicators([
        ChartIndicator.initial(ChartIndicatorKind.rsi),
        ChartIndicator.initial(ChartIndicatorKind.macd),
      ]);
    var pending = Completer<AssetPriceHistory>();
    await tester.pumpWidget(
      MaterialApp(
        home: PriceHistoryPanel(
          ticker: _asset.ticker,
          session: session,
          loadHistory: (_) => pending.future,
          builder: (buildChart, _, _, _) => Scaffold(
            body: SingleChildScrollView(
              child: buildChart(pricePaneHeight: 300),
            ),
          ),
        ),
      ),
    );

    void expectHeight(String key) =>
        expect(tester.getSize(find.byKey(Key(key))).height, 600);

    expectHeight('asset-price-history-loading');
    pending.completeError(StateError('History is unavailable'));
    await tester.pumpAndSettle();
    expectHeight('asset-price-history-error');

    pending = Completer<AssetPriceHistory>();
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expectHeight('asset-price-history-loading');
    pending.complete(
      const AssetPriceHistory(
        asset: _asset,
        range: MarketHistoryRange.oneYear,
        interval: MarketHistoryInterval.oneDay,
        currency: 'USD',
        freshness: DataFreshness(),
        candles: [],
      ),
    );
    await tester.pumpAndSettle();
    expectHeight('asset-price-history-placeholder');

    pending = Completer<AssetPriceHistory>();
    session.revision.value++;
    await tester.pump();
    pending.complete(
      AssetPriceHistory(
        asset: _asset,
        range: MarketHistoryRange.oneYear,
        interval: MarketHistoryInterval.oneDay,
        currency: 'USD',
        freshness: const DataFreshness(),
        candles: [
          AssetPriceCandle(
            time: DateTime.utc(2026, 1, 1),
            open: 100,
            high: 105,
            low: 95,
            close: 101,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expectHeight('asset-candle-chart');
  });

  testWidgets(
    'preset sets the window and the session remembers it across assets',
    (tester) async {
      final session = PriceHistorySession();
      final requests = <(String, MarketHistoryRange)>[];
      Future<void> open(String ticker) async {
        final asset = Asset(
          ticker: ticker,
          name: ticker,
          type: AssetType.stock,
          market: 'US',
          sector: 'Example',
          currency: 'USD',
        );
        await tester.pumpWidget(
          MaterialApp(
            home: PriceHistoryPanel(
              builder: _historyPage(session),
              key: ValueKey(ticker),
              ticker: ticker,
              session: session,
              loadHistory: (range) async {
                requests.add((ticker, range));
                return AssetPriceHistory(
                  asset: asset,
                  range: range,
                  interval: MarketHistoryInterval.oneDay,
                  currency: 'USD',
                  freshness: const DataFreshness(),
                  candles: [
                    for (var i = 0; i < 400; i++)
                      AssetPriceCandle(
                        time: DateTime.utc(2025, 1, i + 1),
                        open: 100,
                        high: 105,
                        low: 95,
                        close: 100,
                      ),
                  ],
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open('AAA');
      expect(
        _chartLabel('AAA daily candle chart, 185 candles.'),
        findsOneWidget,
      );
      await tester.tap(find.text('1Y'));
      await tester.pumpAndSettle();
      expect(
        _chartLabel('AAA daily candle chart, 366 candles.'),
        findsOneWidget,
      );

      await open('BBB');
      expect(
        _chartLabel('BBB daily candle chart, 366 candles.'),
        findsOneWidget,
      );
      await open('AAA');
      expect(
        _chartLabel('AAA daily candle chart, 366 candles.'),
        findsOneWidget,
      );
      await tester.tap(find.text('5Y'));
      await tester.pumpAndSettle();
      await open('BBB');
      expect(
        _chartLabel('BBB daily candle chart, 400 candles.'),
        findsOneWidget,
      );
      expect(requests, [
        ('AAA', MarketHistoryRange.oneYear),
        ('AAA', MarketHistoryRange.all),
        ('BBB', MarketHistoryRange.oneYear),
        ('BBB', MarketHistoryRange.all),
      ]);
    },
  );

  testWidgets(
    'the recent chart arrives first and keeps its window after prepend',
    (tester) async {
      final session = PriceHistorySession();
      final initial = Completer<AssetPriceHistory>();
      final all = Completer<AssetPriceHistory>();
      final calls = <MarketHistoryRange>[];
      await _mount(tester, session, (range) {
        calls.add(range);
        return range == MarketHistoryRange.all ? all.future : initial.future;
      });
      expect(calls, [MarketHistoryRange.oneYear]);
      initial.complete(_history(MarketHistoryRange.oneYear, days: 30));
      await tester.pumpAndSettle();
      final chart = find.byKey(const Key('asset-candle-chart'));
      expect(chart, findsOneWidget);
      expect(calls, [MarketHistoryRange.oneYear, MarketHistoryRange.all]);
      expect(find.text('MA 60  –'), findsOneWidget);
      await tester.tap(find.text('6M'));
      await tester.pumpAndSettle();
      final before = tester
          .widget<Text>(find.byKey(const Key('viewport-dates')))
          .data;

      all.complete(_history(MarketHistoryRange.all, days: 500));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('viewport-dates'))).data,
        before,
      );
      expect(find.text('MA 60  100.00'), findsOneWidget);
      expect(find.text('Loading price history'), findsNothing);
    },
  );

  testWidgets('a wider preset waits for ALL and falls back when it fails', (
    tester,
  ) async {
    final session = PriceHistorySession()
      ..select(MarketHistoryRange.threeYears);
    final all = Completer<AssetPriceHistory>();
    final calls = <MarketHistoryRange>[];
    await _mount(tester, session, (range) async {
      calls.add(range);
      return range == MarketHistoryRange.all ? all.future : _history(range);
    });
    await tester.pumpAndSettle();
    expect(calls, [MarketHistoryRange.threeYears, MarketHistoryRange.all]);
    await tester.tap(find.text('5Y'));
    await tester.pump();
    expect(find.text('Loading price history'), findsOneWidget);
    all.completeError(StateError('Full history timed out'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(find.text('Loading price history'), findsNothing);
    expect(find.byKey(const Key('asset-history-retry')), findsNothing);
  });

  testWidgets('panning before recent history waits for the older candles', (
    tester,
  ) async {
    final all = Completer<AssetPriceHistory>();
    await _mount(
      tester,
      PriceHistorySession(),
      (range) async =>
          range == MarketHistoryRange.all ? all.future : _history(range),
    );
    await tester.pumpAndSettle();
    final chart = find.byKey(const Key('asset-candle-chart'));
    final drag = await tester.startGesture(tester.getCenter(chart));
    await drag.moveBy(const Offset(35, 0));
    await drag.moveBy(const Offset(850, 0));
    await drag.up();
    await tester.pump();
    expect(find.text('Loading price history'), findsOneWidget);
    all.complete(_history(MarketHistoryRange.all, days: 500));
    await tester.pumpAndSettle();
    expect(chart, findsOneWidget);
    expect(find.text('Loading price history'), findsNothing);
  });

  testWidgets(
    'refresh and KST midnight reload without hiding visible candles',
    (tester) async {
      var now = DateTime.utc(2026, 5, 18, 14, 59, 59);
      final session = PriceHistorySession(now: () => now);
      final pending = <Completer<AssetPriceHistory>>[];
      final ranges = <MarketHistoryRange>[];
      await _mount(tester, session, (range) {
        ranges.add(range);
        final result = Completer<AssetPriceHistory>();
        pending.add(result);
        return result.future;
      });
      Future<void> completeLoad(int index) async {
        pending[index].complete(_history(MarketHistoryRange.oneYear));
        await tester.pump();
        pending[index + 1].complete(
          _history(MarketHistoryRange.all, days: 500),
        );
        await tester.pumpAndSettle();
      }

      await completeLoad(0);
      await tester.tap(find.text('1Y'));
      await tester.pumpAndSettle();
      session.marketDataRefreshed(
        PortfolioSnapshot(
          holdings: const [],
          refreshedAt: now,
          refreshOutcome: RefreshOutcome.failed(attemptedAt: now),
        ),
      );
      await tester.pump();
      expect(ranges.length, 2);
      session.marketDataRefreshed(
        PortfolioSnapshot(holdings: const [], refreshedAt: now),
      );
      await tester.pump();
      expect(ranges.length, 3);
      expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
      await completeLoad(2);

      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(ranges.length, 5);
      expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
      await completeLoad(4);
      expect(ranges, [
        for (var i = 0; i < 3; i++) ...[
          MarketHistoryRange.oneYear,
          MarketHistoryRange.all,
        ],
      ]);
      expect(
        find.descendant(
          of: find.byKey(const Key('asset-history-range-selected')),
          matching: find.text('1Y'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('an invalidated full request cannot replace a refreshed chart', (
    tester,
  ) async {
    final session = PriceHistorySession();
    final oldFull = Completer<AssetPriceHistory>();
    final newFull = Completer<AssetPriceHistory>();
    var fullRequests = 0;
    await _mount(tester, session, (range) async {
      if (range != MarketHistoryRange.all) return _history(range);
      return ++fullRequests == 1 ? oldFull.future : newFull.future;
    });
    await tester.pumpAndSettle();
    session.marketDataRefreshed(
      PortfolioSnapshot(
        holdings: const [],
        refreshedAt: DateTime.utc(2026, 5, 18),
      ),
    );
    await tester.pumpAndSettle();
    newFull.complete(_history(MarketHistoryRange.all, days: 500));
    await tester.pumpAndSettle();
    oldFull.complete(_history(MarketHistoryRange.all, days: 700));
    await tester.pumpAndSettle();

    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(_chartLabel('AAA daily candle chart, 500 candles.'), findsOneWidget);
    expect(session.fullHistory('AAA', false)?.candles.length, 500);
  });

  testWidgets(
    'indicator settings validate periods, MACD order, and band width',
    (tester) async {
      final session = PriceHistorySession();
      await _mount(tester, session, (range) async => _history(range));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('asset-history-indicators')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '1.5');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Whole number 1–500'), findsOneWidget);
      expect(session.indicators.value.first.integer('period'), 20);
      await tester.enterText(find.byType(TextFormField), '10');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(session.indicators.value.first.integer('period'), 10);

      await _addFromSearch(tester, 'macd');
      await tester.tap(find.text('Settings').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '30');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Must be less than slow'), findsOneWidget);
      expect(session.indicators.value.last.integer('fast'), 12);
      await tester.enterText(find.byType(TextFormField).first, '4');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(session.indicators.value.last.label, 'MACD 4 26 9');

      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      expect(session.indicators.value.first.enabled, isFalse);
      await tester.tap(find.byTooltip('Remove MA 10'));
      await tester.pumpAndSettle();
      expect(session.indicators.value.map((item) => item.kind), [
        ChartIndicatorKind.movingAverage,
        ChartIndicatorKind.macd,
      ]);

      await _addFromSearch(tester, 'boll');
      await tester.tap(find.text('Settings').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).last, '1.25');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('0.1–5, up to one decimal'), findsOneWidget);
      expect(session.indicators.value.last['width'], 2);
      await tester.enterText(find.byType(TextFormField).last, '1.5');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(session.indicators.value.last['width'], 1.5);

      await tester.tap(find.text('Settings').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset'));
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).last)
            .controller!
            .text,
        '2.0',
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(session.indicators.value.last['width'], 1.5);

      await tester.tap(find.text('Settings').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).last, 'bad');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      expect(find.text('0.1–5, up to one decimal'), findsNothing);
      expect(session.indicators.value.last['width'], 1.5);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(session.indicators.value.last['width'], 2);
    },
  );

  testWidgets('catalogue stays open and counts duplicates', (tester) async {
    final session = PriceHistorySession()..setIndicators([]);
    await _openIndicatorCatalogue(tester, session);
    expect(find.text('On chart'), findsNothing);
    expect(find.text('Done'), findsNothing);

    final movingAverage = find.text('Moving Average');
    await tester.tap(movingAverage);
    await tester.pumpAndSettle();
    await tester.tap(movingAverage);
    await tester.pumpAndSettle();
    expect(find.text('On chart'), findsOneWidget);
    expect(
      find.descendant(
        of: find.ancestor(of: movingAverage, matching: find.byType(InkWell)),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );

    await _addFromSearch(tester, 'obv');
    expect(session.indicators.value.last.kind, ChartIndicatorKind.obv);
    expect(find.text('Settings'), findsNWidgets(2));
    expect(find.byTooltip('Remove OBV'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'unknown');
    await tester.pumpAndSettle();
    expect(find.text('On chart'), findsNothing);
    expect(find.text('No matches'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(session.indicators.value, hasLength(3));

    await tester.enterText(find.byType(TextField), 'ema');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(session.indicators.value.last.kind, ChartIndicatorKind.ema);
  });

  testWidgets('catalogue disables click and Enter at ten indicators', (
    tester,
  ) async {
    final session = PriceHistorySession()
      ..setIndicators(
        List.filled(ChartIndicator.maxCount - 1, ChartIndicator.defaults.first),
      );
    await _openIndicatorCatalogue(tester, session);
    await tester.enterText(find.byType(TextField), ' BoLL ');
    await tester.pumpAndSettle();
    expect(find.text('On chart'), findsNothing);
    final bollinger = find.text('Bollinger Bands');
    expect(bollinger, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(session.indicators.value.last.label, 'BB 20 2');

    final row = find.ancestor(of: bollinger, matching: find.byType(InkWell));
    expect(tester.widget<InkWell>(row).onTap, isNull);
    await tester.tap(bollinger);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(session.indicators.value, hasLength(10));
  });

  testWidgets('indicator dialogs fit at 390 px and keep search fixed', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final session = PriceHistorySession();
    await _openIndicatorCatalogue(tester, session);
    for (final label in [
      'Moving averages',
      'Channels',
      'Trend',
      'Oscillators',
      'Volatility',
      'Volume',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    final search = find.byType(TextField);
    final searchPosition = tester.getTopLeft(search);
    final closePosition = tester.getTopLeft(find.byTooltip('Close'));
    await tester.drag(find.text('Channels'), const Offset(0, -450));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(search), searchPosition);
    expect(tester.getTopLeft(find.byTooltip('Close')), closePosition);
    expect(tester.takeException(), isNull);

    await _addFromSearch(tester, 'boll');
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    expect(find.text('Bollinger Bands').hitTestable(), findsOneWidget);
    final period = find.byType(TextFormField).first;
    final width = find.byType(TextFormField).last;
    expect(tester.getTopLeft(period).dx, tester.getTopLeft(width).dx);
    expect(tester.getSize(period).width, tester.getSize(width).width);
    await tester.enterText(width, 'bad');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final error = find.text('0.1–5, up to one decimal');
    expect(error, findsOneWidget);
    expect(
      tester.getTopLeft(error).dy,
      greaterThan(tester.getTopLeft(width).dy),
    );
    expect(tester.takeException(), isNull);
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
      final session = PriceHistorySession();
      await tester.pumpWidget(
        MaterialApp(
          home: PriceHistoryPanel(
            builder: _historyPage(session),
            ticker: asset.ticker,
            session: session,
            loadHistory: (range) async {
              requested.add(range);
              return AssetPriceHistory.unavailable(asset: asset, range: range);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(requested, [MarketHistoryRange.oneYear]);
      for (final label in ['6M', '1Y', '3Y', '5Y', 'All']) {
        expect(find.text(label), findsOneWidget);
      }
      for (final label in ['1M', '3M', 'YTD']) {
        expect(find.text(label), findsNothing);
      }
      for (final label in ['3Y', '5Y', 'All']) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      expect(requested, [MarketHistoryRange.oneYear]);
      expect(
        find.descendant(
          of: find.byKey(const Key('asset-history-range-selected')),
          matching: find.text('All'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}

Widget Function(
  Widget Function({double? pricePaneHeight, bool? expanded}),
  AssetPriceHistory?,
  MarketHistoryRange,
  ValueChanged<MarketHistoryRange>?,
)
_historyPage(PriceHistorySession session) =>
    (buildChart, _, range, select) => Builder(
      builder: (context) => Scaffold(
        appBar: ChartDetailAppBar(
          context: context,
          title: const Text('History'),
          session: session,
          range: range,
          onRangeChanged: select,
        ),
        body: SingleChildScrollView(child: buildChart()),
      ),
    );

Finder _chartLabel(String label) => find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.label == label,
);

const _asset = Asset(
  ticker: 'AAA',
  name: 'Example',
  type: AssetType.stock,
  market: 'US',
  sector: 'Example',
  currency: 'USD',
);

AssetPriceHistory _history(MarketHistoryRange range, {int days = 120}) =>
    AssetPriceHistory(
      asset: _asset,
      range: range,
      interval: MarketHistoryInterval.oneDay,
      currency: _asset.currency,
      freshness: const DataFreshness(),
      candles: [
        for (var i = days - 1; i >= 0; i--)
          AssetPriceCandle(
            time: DateTime.utc(2026, 5, 18 - i),
            open: 100,
            high: 105,
            low: 95,
            close: 100,
          ),
      ],
    );

Future<void> _mount(
  WidgetTester tester,
  PriceHistorySession session,
  Future<AssetPriceHistory> Function(MarketHistoryRange) load,
) => tester.pumpWidget(
  MaterialApp(
    home: PriceHistoryPanel(
      builder: _historyPage(session),
      ticker: _asset.ticker,
      session: session,
      loadHistory: load,
      buildSummary: (candles) => Text(
        '${candles.first.time} – ${candles.last.time}',
        key: const Key('viewport-dates'),
      ),
    ),
  ),
);

Future<void> _openIndicatorCatalogue(
  WidgetTester tester,
  PriceHistorySession session,
) async {
  await _mount(tester, session, (range) async => _history(range));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('asset-history-indicators')));
  await tester.pumpAndSettle();
}

Future<void> _addFromSearch(WidgetTester tester, String query) async {
  final search = find.byType(TextField);
  await tester.enterText(search, query);
  await tester.pumpAndSettle();
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pumpAndSettle();
  await tester.enterText(search, '');
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
}
