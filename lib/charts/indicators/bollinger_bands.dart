import 'dart:math' as math;

import 'moving_average.dart';

({List<double?> upper, List<double?> middle, List<double?> lower})
bollingerBands(List<double> closes, int period, double width) {
  final upper = List<double?>.filled(closes.length, null);
  final middle = movingAverage(closes, period);
  final lower = List<double?>.filled(closes.length, null);
  for (var i = period - 1; i < closes.length; i++) {
    final mean = middle[i]!;
    var squared = 0.0;
    for (var j = i - period + 1; j <= i; j++) {
      final deviation = closes[j] - mean;
      squared += deviation * deviation;
    }
    final offset = width * math.sqrt(squared / period);
    upper[i] = mean + offset;
    lower[i] = mean - offset;
  }
  return (upper: upper, middle: middle, lower: lower);
}
