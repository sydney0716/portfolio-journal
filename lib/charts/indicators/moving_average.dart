List<double?> movingAverage(List<double> closes, int period) {
  final values = List<double?>.filled(closes.length, null);
  var sum = 0.0;
  for (var i = 0; i < closes.length; i++) {
    sum += closes[i];
    if (i >= period) sum -= closes[i - period];
    if (i >= period - 1) values[i] = sum / period;
  }
  return values;
}
