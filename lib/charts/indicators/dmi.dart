import '../../models/asset_price_history.dart';
import 'atr.dart' show trueRange;
import 'seeded_average.dart';

({List<double?> adx, List<double?> plus, List<double?> minus}) dmi(
  List<AssetPriceCandle> candles,
  int period,
  int adxSmoothing,
) {
  final ranges = <double>[];
  final increases = <double>[];
  final decreases = <double>[];
  for (var i = 1; i < candles.length; i++) {
    final candle = candles[i];
    final previous = candles[i - 1];
    final up = candle.high - previous.high;
    final down = previous.low - candle.low;
    increases.add(up > down && up > 0 ? up : 0);
    decreases.add(down > up && down > 0 ? down : 0);
    ranges.add(trueRange(candle, previous.close));
  }

  final smoothedRanges = wilderAverage(ranges, period);
  final smoothedPlus = wilderAverage(increases, period);
  final smoothedMinus = wilderAverage(decreases, period);
  final dx = <double>[];
  final plus = List<double?>.filled(candles.length, null);
  final minus = List<double?>.filled(candles.length, null);
  final adx = List<double?>.filled(candles.length, null);
  for (var i = period; i < candles.length; i++) {
    final range = smoothedRanges[i - 1]!;
    final positive = range == 0 ? 0.0 : smoothedPlus[i - 1]! / range * 100;
    final negative = range == 0 ? 0.0 : smoothedMinus[i - 1]! / range * 100;
    plus[i] = positive;
    minus[i] = negative;
    final sum = positive + negative;
    dx.add(sum == 0 ? 0 : (positive - negative).abs() / sum * 100);
  }
  for (final (i, value) in wilderAverage(dx, adxSmoothing).indexed) {
    adx[period + i] = value;
  }
  return (adx: adx, plus: plus, minus: minus);
}
