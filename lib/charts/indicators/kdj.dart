import '../../models/asset_price_history.dart';
import 'price_extrema.dart';

({List<double?> k, List<double?> d, List<double?> j}) kdj(
  List<AssetPriceCandle> candles,
  int period,
  int kPeriod,
  int dPeriod,
) {
  final k = List<double?>.filled(candles.length, null);
  final d = List<double?>.filled(candles.length, null);
  final j = List<double?>.filled(candles.length, null);
  var smoothedK = 0.0;
  var smoothedD = 0.0;
  for (var i = period - 1; i < candles.length; i++) {
    final (high, low) = priceExtrema(candles, i - period + 1, i);
    final raw = high == low
        ? 50
        : (candles[i].close - low) / (high - low) * 100;
    smoothedK += (raw - smoothedK) / kPeriod;
    smoothedD += (smoothedK - smoothedD) / dPeriod;
    k[i] = smoothedK;
    d[i] = smoothedD;
    j[i] = 3 * smoothedK - 2 * smoothedD;
  }
  return (k: k, d: d, j: j);
}
