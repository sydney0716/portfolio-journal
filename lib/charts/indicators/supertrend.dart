import '../../models/asset_price_history.dart';
import 'atr.dart';

({List<double?> uptrend, List<double?> downtrend}) superTrend(
  List<AssetPriceCandle> candles,
  int atrPeriod,
  double multiplier,
) {
  final atr = averageTrueRange(candles, atrPeriod);
  final uptrend = List<double?>.filled(candles.length, null);
  final downtrend = List<double?>.filled(candles.length, null);
  var upper = 0.0;
  var lower = 0.0;
  var rising = false;

  for (var i = atrPeriod - 1; i < candles.length; i++) {
    final candle = candles[i];
    final midpoint = (candle.high + candle.low) / 2;
    final distance = atr[i]! * multiplier;
    final nextUpper = midpoint + distance;
    final nextLower = midpoint - distance;
    if (i == atrPeriod - 1) {
      upper = nextUpper;
      lower = nextLower;
    } else {
      final previousClose = candles[i - 1].close;
      final previousWasUpper = !rising || lower == upper;
      if (nextUpper < upper || previousClose > upper) upper = nextUpper;
      if (nextLower > lower || previousClose < lower) lower = nextLower;
      rising = previousWasUpper ? candle.close > upper : candle.close >= lower;
    }
    if (i == 0) continue;
    if (rising) {
      uptrend[i] = lower;
    } else {
      downtrend[i] = upper;
    }
  }
  return (uptrend: uptrend, downtrend: downtrend);
}
