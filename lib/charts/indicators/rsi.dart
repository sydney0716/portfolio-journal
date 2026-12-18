List<double?> relativeStrengthIndex(List<double> closes, int period) {
  final values = List<double?>.filled(closes.length, null);
  var averageGain = 0.0;
  var averageLoss = 0.0;
  for (var i = 1; i < closes.length; i++) {
    final change = closes[i] - closes[i - 1];
    final gain = change > 0 ? change : 0.0;
    final loss = change < 0 ? -change : 0.0;
    if (i <= period) {
      averageGain += gain / period;
      averageLoss += loss / period;
    } else {
      averageGain = (averageGain * (period - 1) + gain) / period;
      averageLoss = (averageLoss * (period - 1) + loss) / period;
    }
    if (i >= period) {
      final total = averageGain + averageLoss;
      values[i] = total == 0 ? 50 : 100 * averageGain / total;
    }
  }
  return values;
}
