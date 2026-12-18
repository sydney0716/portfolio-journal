({List<double?> line, List<double?> signal, List<double?> histogram})
movingAverageConvergenceDivergence(
  List<double> closes,
  int fastPeriod,
  int slowPeriod,
  int signalPeriod,
) {
  final fast = _ema(closes, fastPeriod);
  final slow = _ema(closes, slowPeriod);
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
  final smoothed = _ema(macd, signalPeriod);
  for (var i = 0; i < smoothed.length; i++) {
    if (smoothed[i] case final value?) {
      signal[first + i] = value;
      histogram[first + i] = macd[i] - value;
    }
  }
  return (line: line, signal: signal, histogram: histogram);
}

List<double?> _ema(List<double> values, int period) {
  final result = List<double?>.filled(values.length, null);
  if (values.length < period) return result;
  final alpha = 2 / (period + 1);
  var ema = values.take(period).reduce((a, b) => a + b) / period;
  result[period - 1] = ema;
  for (var i = period; i < values.length; i++) {
    ema += alpha * (values[i] - ema);
    result[i] = ema;
  }
  return result;
}
