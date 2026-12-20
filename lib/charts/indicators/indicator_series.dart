import 'package:flutter/painting.dart';

import '../../models/asset_price_history.dart';
import '../../models/chart_indicator.dart';
import '../../theme/app_theme.dart';
import 'atr.dart';
import 'bollinger_bands.dart';
import 'dmi.dart';
import 'donchian_channels.dart';
import 'ema.dart';
import 'kdj.dart';
import 'keltner_channels.dart';
import 'macd.dart';
import 'mfi.dart';
import 'moving_average.dart';
import 'obv.dart';
import 'rsi.dart';
import 'supertrend.dart';

class IndicatorSeries {
  IndicatorSeries(this.indicator, this.color, this.lines, {this.histogram});

  final ChartIndicator indicator;
  final Color color;
  final List<List<double?>> lines;
  final List<double?>? histogram;

  Iterable<double?> valuesAt(int index) sync* {
    for (final line in lines) {
      yield line[index];
    }
    if (histogram case final bars?) yield bars[index];
  }

  static List<IndicatorSeries> calculate(
    List<ChartIndicator> indicators,
    List<AssetPriceCandle> candles,
  ) {
    final closes = [for (final candle in candles) candle.close];
    return [
      for (final (index, indicator) in indicators.indexed)
        if (indicator.enabled)
          _calculate(
            indicator,
            AppTheme.chartPalette[index % AppTheme.chartPalette.length],
            candles,
            closes,
          ),
    ];
  }

  static IndicatorSeries _calculate(
    ChartIndicator indicator,
    Color color,
    List<AssetPriceCandle> candles,
    List<double> closes,
  ) {
    switch (indicator.kind) {
      case ChartIndicatorKind.movingAverage:
        return IndicatorSeries(indicator, color, [
          movingAverage(closes, indicator.integer('period')),
        ]);
      case ChartIndicatorKind.bollingerBands:
        final bands = bollingerBands(
          closes,
          indicator.integer('period'),
          indicator['width'].toDouble(),
        );
        return IndicatorSeries(indicator, color, [
          bands.upper,
          bands.middle,
          bands.lower,
        ]);
      case ChartIndicatorKind.ema:
        return IndicatorSeries(indicator, color, [
          exponentialMovingAverage(closes, indicator.integer('period')),
        ]);
      case ChartIndicatorKind.keltnerChannels:
        final bands = keltnerChannels(
          candles,
          closes,
          indicator.integer('period'),
          indicator['width'].toDouble(),
          indicator.integer('atrPeriod'),
        );
        return IndicatorSeries(indicator, color, [
          bands.upper,
          bands.middle,
          bands.lower,
        ]);
      case ChartIndicatorKind.donchianChannels:
        final bands = donchianChannels(candles, indicator.integer('period'));
        return IndicatorSeries(indicator, color, [
          bands.upper,
          bands.middle,
          bands.lower,
        ]);
      case ChartIndicatorKind.superTrend:
        final trend = superTrend(
          candles,
          indicator.integer('atrPeriod'),
          indicator['multiplier'].toDouble(),
        );
        return IndicatorSeries(indicator, color, [
          trend.uptrend,
          trend.downtrend,
        ]);
      case ChartIndicatorKind.kdj:
        final values = kdj(
          candles,
          indicator.integer('period'),
          indicator.integer('k'),
          indicator.integer('d'),
        );
        return IndicatorSeries(indicator, color, [
          values.k,
          values.d,
          values.j,
        ]);
      case ChartIndicatorKind.dmi:
        final values = dmi(
          candles,
          indicator.integer('period'),
          indicator.integer('adxSmoothing'),
        );
        return IndicatorSeries(indicator, color, [
          values.adx,
          values.plus,
          values.minus,
        ]);
      case ChartIndicatorKind.atr:
        return IndicatorSeries(indicator, color, [
          averageTrueRange(candles, indicator.integer('period')),
        ]);
      case ChartIndicatorKind.mfi:
        return IndicatorSeries(indicator, color, [
          moneyFlowIndex(candles, indicator.integer('period')),
        ]);
      case ChartIndicatorKind.obv:
        return IndicatorSeries(indicator, color, [onBalanceVolume(candles)]);
      case ChartIndicatorKind.rsi:
        return IndicatorSeries(indicator, color, [
          relativeStrengthIndex(closes, indicator.integer('period')),
        ]);
      case ChartIndicatorKind.macd:
        final macd = movingAverageConvergenceDivergence(
          closes,
          indicator.integer('fast'),
          indicator.integer('slow'),
          indicator.integer('signal'),
        );
        return IndicatorSeries(indicator, color, [
          macd.line,
          macd.signal,
        ], histogram: macd.histogram);
    }
  }
}
