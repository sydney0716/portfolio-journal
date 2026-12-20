import '../../models/asset_price_history.dart';
import 'atr.dart';
import 'ema.dart';

({List<double?> upper, List<double?> middle, List<double?> lower})
keltnerChannels(
  List<AssetPriceCandle> candles,
  List<double> closes,
  int period,
  double width,
  int atrPeriod,
) {
  final middle = exponentialMovingAverage(closes, period);
  final atr = averageTrueRange(candles, atrPeriod);
  final upper = List<double?>.filled(candles.length, null);
  final lower = List<double?>.filled(candles.length, null);
  for (var i = 0; i < candles.length; i++) {
    if ((middle[i], atr[i]) case (final center?, final range?)) {
      upper[i] = center + range * width;
      lower[i] = center - range * width;
    }
  }
  return (upper: upper, middle: middle, lower: lower);
}
