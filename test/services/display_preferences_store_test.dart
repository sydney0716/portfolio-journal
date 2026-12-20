import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/display_preferences.dart';
import 'package:portfolio_journal/models/chart_indicator.dart';
import 'package:portfolio_journal/models/asset_price_history.dart';
import 'package:portfolio_journal/services/display_preferences_store.dart';

void main() {
  test(
    'display preferences persist separately and tolerate damaged settings',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'display-preferences-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/display.json');
      final store = JsonDisplayPreferencesStore(file);
      expect((await store.load()).showStatusChip, isTrue);
      await file.writeAsString(
        '{"navigationMode":"labels","showStatusChip":false,"twoLineCompactHoldings":false}',
      );
      final legacy = await store.load();
      expect(legacy.historyRange, MarketHistoryRange.sixMonths);
      expect(legacy.expandedAssetChart, isFalse);
      expect(legacy.showStatusChip, isFalse);
      expect(legacy.twoLineCompactHoldings, isFalse);
      await store.save(
        const DisplayPreferences(
          expandedAssetChart: true,
          historyRange: MarketHistoryRange.fiveYears,
          showStatusChip: false,
          twoLineCompactHoldings: false,
        ),
      );
      final restored = await JsonDisplayPreferencesStore(file).load();
      expect(restored.expandedAssetChart, isTrue);
      expect(
        DisplayPreferences.fromJson({
          'expandedAssetChart': 'true',
        }).expandedAssetChart,
        isFalse,
      );
      expect(restored.historyRange, MarketHistoryRange.fiveYears);
      for (final removed in ['1M', '3M', 'YTD']) {
        await file.writeAsString('{"historyRange":"$removed"}');
        expect((await store.load()).historyRange, MarketHistoryRange.sixMonths);
      }
      expect(restored.showStatusChip, isFalse);
      expect(restored.twoLineCompactHoldings, isFalse);
      expect(await file.readAsString(), isNot(contains('"navigationMode"')));
      await file.writeAsString('{damaged');
      expect((await store.load()).showStatusChip, isTrue);
    },
  );

  test(
    'preserves order, enabled state, duplicates and validated settings',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'chart-indicators-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/display.json');
      final store = JsonDisplayPreferencesStore(file);
      expect((await store.load()).indicators.map((item) => item.label), [
        'MA 20',
        'MA 60',
      ]);
      await file.writeAsString('''{
      "indicators": [
        {"kind":"bollingerBands","enabled":false,"period":10,"width":1.5},
        {"kind":"movingAverage","enabled":true,"period":501},
        {"kind":"macd","enabled":true,"fast":26,"slow":12,"signal":9},
        {"kind":"rsi","enabled":true,"period":7},
        {"kind":"bollingerBands","enabled":true,"period":30,"width":2},
        {"kind":"invalid","enabled":true},
        null
      ]
    }''');
      final indicators = (await store.load()).indicators;
      expect(indicators.map((item) => item.label), [
        'BB 10 1.5',
        'RSI 7',
        'BB 30 2',
      ]);
      expect(indicators.map((item) => item.enabled), [false, true, true]);
      await store.save(DisplayPreferences(indicators: indicators));
      final reopened = await JsonDisplayPreferencesStore(file).load();
      expect(
        reopened.indicators.map((item) => item.toJson()),
        indicators.map((item) => item.toJson()),
      );
      expect(
        DisplayPreferences.fromJson({'indicators': []}).indicators,
        isEmpty,
      );
      expect(
        DisplayPreferences.fromJson({
          'indicators': List.filled(20, ChartIndicator.defaults.first.toJson()),
        }).indicators,
        hasLength(ChartIndicator.maxCount),
      );
    },
  );

  test('reopening preferences restores all nine new indicator kinds', () async {
    final directory = await Directory.systemTemp.createTemp('new-indicators-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/display.json');
    final indicators = [
      ChartIndicator.defaults.first,
      for (final kind in [
        ChartIndicatorKind.ema,
        ChartIndicatorKind.donchianChannels,
        ChartIndicatorKind.superTrend,
        ChartIndicatorKind.kdj,
        ChartIndicatorKind.dmi,
        ChartIndicatorKind.atr,
        ChartIndicatorKind.mfi,
        ChartIndicatorKind.obv,
      ])
        ChartIndicator.initial(kind),
      ChartIndicator.tryCreate(ChartIndicatorKind.keltnerChannels, {
        'period': 33,
        'atrPeriod': 7,
        'width': 4.5,
      }, enabled: false)!,
    ];
    await JsonDisplayPreferencesStore(
      file,
    ).save(DisplayPreferences(indicators: indicators));
    final restored = await JsonDisplayPreferencesStore(file).load();
    expect(
      restored.indicators.map((item) => item.toJson()),
      indicators.map((item) => item.toJson()),
    );
    expect(restored.indicators[8].label, 'OBV');
    expect(restored.indicators.last.label, 'KC 33 4.5 7');
  });
}
