List<double?> seededAverage(List<double> values, int period, double weight) {
  final result = List<double?>.filled(values.length, null);
  if (values.length < period) return result;

  var average = values.take(period).reduce((a, b) => a + b) / period;
  result[period - 1] = average;
  for (var i = period; i < values.length; i++) {
    average += weight * (values[i] - average);
    result[i] = average;
  }
  return result;
}

List<double?> wilderAverage(List<double> values, int period) =>
    seededAverage(values, period, 1 / period);
