import 'dart:math' as math;

/// The arithmetic mean of the most recent [period] closes.
double? simpleMovingAverage(List<double> closes, int period) {
  if (period <= 0 || closes.length < period) return null;
  var sum = 0.0;
  for (var i = closes.length - period; i < closes.length; i++) {
    sum += closes[i];
  }
  final mean = sum / period;
  return mean.isFinite ? mean : null;
}

/// Bands based on the population standard deviation of the trailing window.
({double upper, double middle, double lower})? bollingerBands(
  List<double> closes,
  int period,
  double deviations,
) {
  if (!deviations.isFinite || deviations <= 0) return null;
  final mean = simpleMovingAverage(closes, period);
  if (mean == null) return null;
  var squaredDifferences = 0.0;
  for (var i = closes.length - period; i < closes.length; i++) {
    final difference = closes[i] - mean;
    squaredDifferences += difference * difference;
  }
  final width = deviations * math.sqrt(squaredDifferences / period);
  final upper = mean + width;
  final lower = mean - width;
  return upper.isFinite && lower.isFinite
      ? (upper: upper, middle: mean, lower: lower)
      : null;
}

/// RSI seeded with the first [period] changes and updated with Wilder smoothing.
double? relativeStrengthIndex(List<double> closes, int period) {
  if (period <= 0 || closes.length <= period) return null;
  var gain = 0.0;
  var loss = 0.0;
  for (var i = 1; i <= period; i++) {
    final change = closes[i] - closes[i - 1];
    gain += math.max(change, 0);
    loss += math.max(-change, 0);
  }
  gain /= period;
  loss /= period;
  for (var i = period + 1; i < closes.length; i++) {
    final change = closes[i] - closes[i - 1];
    gain += (math.max(change, 0) - gain) / period;
    loss += (math.max(-change, 0) - loss) / period;
  }
  if (!gain.isFinite || !loss.isFinite) return null;
  if (loss == 0) return gain == 0 ? 50 : 100;
  return 100 - 100 / (1 + gain / loss);
}
