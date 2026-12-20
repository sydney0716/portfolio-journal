import 'dart:math' as math;

import '../../models/asset_price_history.dart';
import 'seeded_average.dart';

double trueRange(AssetPriceCandle candle, double previousClose) =>
    math.max(candle.high, previousClose) - math.min(candle.low, previousClose);

List<double?> averageTrueRange(List<AssetPriceCandle> candles, int period) =>
    wilderAverage([
      if (candles.isNotEmpty) candles.first.high - candles.first.low,
      for (var i = 1; i < candles.length; i++)
        trueRange(candles[i], candles[i - 1].close),
    ], period);
