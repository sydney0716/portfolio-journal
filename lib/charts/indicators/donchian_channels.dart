import '../../models/asset_price_history.dart';
import 'price_extrema.dart';

({List<double?> upper, List<double?> middle, List<double?> lower})
donchianChannels(List<AssetPriceCandle> candles, int period) {
  final upper = List<double?>.filled(candles.length, null);
  final middle = List<double?>.filled(candles.length, null);
  final lower = List<double?>.filled(candles.length, null);
  for (var i = period - 1; i < candles.length; i++) {
    final (high, low) = priceExtrema(candles, i - period + 1, i);
    upper[i] = high;
    middle[i] = (high + low) / 2;
    lower[i] = low;
  }
  return (upper: upper, middle: middle, lower: lower);
}
