import 'ema.dart';

({List<double?> line, List<double?> signal, List<double?> histogram})
movingAverageConvergenceDivergence(
  List<double> closes,
  int fastPeriod,
  int slowPeriod,
  int signalPeriod,
) {
  final fast = exponentialMovingAverage(closes, fastPeriod);
  final slow = exponentialMovingAverage(closes, slowPeriod);
  final line = List<double?>.filled(closes.length, null);
  final signal = List<double?>.filled(closes.length, null);
  final histogram = List<double?>.filled(closes.length, null);
  final first = slowPeriod - 1;
  final macd = <double>[];
  for (var i = first; i < closes.length; i++) {
    final value = fast[i]! - slow[i]!;
    line[i] = value;
    macd.add(value);
  }
  final smoothed = exponentialMovingAverage(macd, signalPeriod);
  for (var i = 0; i < smoothed.length; i++) {
    if (smoothed[i] case final value?) {
      signal[first + i] = value;
      histogram[first + i] = macd[i] - value;
    }
  }
  return (line: line, signal: signal, histogram: histogram);
}
