import 'package:flutter/painting.dart';

import '../../models/chart_indicator.dart';
import '../../theme/app_theme.dart';
import 'bollinger_bands.dart';
import 'macd.dart';
import 'moving_average.dart';
import 'rsi.dart';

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
    List<double> closes,
  ) => [
    for (final (index, indicator) in indicators.indexed)
      if (indicator.enabled)
        _calculate(
          indicator,
          AppTheme.chartPalette[index % AppTheme.chartPalette.length],
          closes,
        ),
  ];

  static IndicatorSeries _calculate(
    ChartIndicator indicator,
    Color color,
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
