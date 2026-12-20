import '../../models/asset_price_history.dart';

List<double?> onBalanceVolume(List<AssetPriceCandle> candles) {
  final values = List<double?>.filled(candles.length, null);
  var total = 0.0;
  for (var i = 0; i < candles.length; i++) {
    if (candles[i].volume case final volume?) {
      if (i > 0) {
        total += candles[i].close.compareTo(candles[i - 1].close) * volume;
      }
      values[i] = total;
    }
  }
  return values;
}
