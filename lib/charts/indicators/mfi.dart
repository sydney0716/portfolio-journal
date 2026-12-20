import '../../models/asset_price_history.dart';

List<double?> moneyFlowIndex(List<AssetPriceCandle> candles, int period) {
  final typicalPrices = [
    for (final candle in candles) (candle.high + candle.low + candle.close) / 3,
  ];
  final flow = List<double?>.filled(candles.length, null);
  for (var i = 1; i < candles.length; i++) {
    if (candles[i].volume case final volume?) {
      final change = typicalPrices[i].compareTo(typicalPrices[i - 1]);
      flow[i] = change * typicalPrices[i] * volume;
    }
  }

  final values = List<double?>.filled(candles.length, null);
  for (var i = period; i < candles.length; i++) {
    var inflow = 0.0;
    var outflow = 0.0;
    var complete = true;
    for (var j = i - period + 1; j <= i; j++) {
      final value = flow[j];
      if (value == null) {
        complete = false;
        break;
      }
      if (value > 0) {
        inflow += value;
      } else {
        outflow -= value;
      }
    }
    final total = inflow + outflow;
    if (complete) values[i] = total == 0 ? 50 : inflow / total * 100;
  }
  return values;
}
