import 'dart:math' as math;

import '../../models/asset_price_history.dart';

(double high, double low) priceExtrema(
  List<AssetPriceCandle> candles,
  int start,
  int end,
) {
  var high = candles[start].high;
  var low = candles[start].low;
  for (var i = start + 1; i <= end; i++) {
    high = math.max(high, candles[i].high);
    low = math.min(low, candles[i].low);
  }
  return (high, low);
}
