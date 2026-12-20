import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/charts/indicators/atr.dart';
import 'package:portfolio_journal/charts/indicators/bollinger_bands.dart';
import 'package:portfolio_journal/charts/indicators/dmi.dart';
import 'package:portfolio_journal/charts/indicators/donchian_channels.dart';
import 'package:portfolio_journal/charts/indicators/ema.dart';
import 'package:portfolio_journal/charts/indicators/kdj.dart';
import 'package:portfolio_journal/charts/indicators/keltner_channels.dart';
import 'package:portfolio_journal/charts/indicators/macd.dart';
import 'package:portfolio_journal/charts/indicators/mfi.dart';
import 'package:portfolio_journal/charts/indicators/moving_average.dart';
import 'package:portfolio_journal/charts/indicators/obv.dart';
import 'package:portfolio_journal/charts/indicators/rsi.dart';
import 'package:portfolio_journal/charts/indicators/supertrend.dart';
import 'package:portfolio_journal/models/asset_price_history.dart';

void main() {
  test('SMA uses only complete windows', () {
    expect(movingAverage([1, 2, 4, 8], 2), [null, 1.5, 3, 6]);
    expect(movingAverage([1], 2), [null]);
  });

  test('Bollinger Bands use the population deviation', () {
    final bands = bollingerBands([2, 4, 6], 2, 2);
    expect(bands.middle, [null, 3, 5]);
    expect(bands.upper, [null, 5, 7]);
    expect(bands.lower, [null, 1, 3]);
    expect(bollingerBands([2, 4], 3, 2).upper, [null, null]);
  });

  test(
    'RSI seeds with two changes and smooths later changes with Wilder weights',
    () {
      final values = relativeStrengthIndex([10, 12, 11, 14, 13], 2);
      expect(values.take(2), [null, null]);
      expect(values[2], closeTo(200 / 3, 1e-10));
      expect(values[3], closeTo(800 / 9, 1e-10));
      expect(values[4], closeTo(800 / 13, 1e-10));
      expect(relativeStrengthIndex([12, 12, 12], 2).last, 50);
      expect(relativeStrengthIndex([10, 11, 12], 2).last, 100);
      expect(relativeStrengthIndex([12, 11, 10], 2).last, 0);
      expect(relativeStrengthIndex([12, 11], 2), [null, null]);
    },
  );

  test('MACD seeds each EMA with an SMA, including the signal', () {
    final values = movingAverageConvergenceDivergence([1, 3, 2, 6, 3], 2, 3, 2);
    // Fast and slow EMAs are 2 and 2 on the third candle.
    // On the fourth they are 14/3 and 4; signal averages 0 and 2/3.
    expect(values.line.take(3), [null, null, 0]);
    expect(values.line[3], closeTo(2 / 3, 1e-10));
    expect(values.line[4], closeTo(1 / 18, 1e-10));
    expect(values.signal.take(3), [null, null, null]);
    expect(values.signal[3], closeTo(1 / 3, 1e-10));
    expect(values.signal[4], closeTo(4 / 27, 1e-10));
    expect(values.histogram[3], closeTo(1 / 3, 1e-10));
    expect(values.histogram[4], closeTo(-5 / 54, 1e-10));
    final short = movingAverageConvergenceDivergence([1, 3], 2, 3, 2);
    expect(short.line, [null, null]);
    expect(short.signal, [null, null]);
    expect(short.histogram, [null, null]);
  });

  test('EMA seeds with the simple average and works at period one', () {
    expect(exponentialMovingAverage([1, 3, 8, 10], 3), [null, null, 4, 7]);
    expect(exponentialMovingAverage([2, 4], 1), [2, 4]);
    expect(exponentialMovingAverage([2, 4], 3), [null, null]);
  });

  test('ATR includes gaps and uses a simple seed then Wilder weights', () {
    final candles = [
      _candle(10, high: 11, low: 9),
      _candle(14, high: 15, low: 13),
      _candle(13, high: 14, low: 12),
    ];
    expect(averageTrueRange(candles, 2), [null, 3.5, 2.75]);
    expect(averageTrueRange(candles, 4), [null, null, null]);
    expect(averageTrueRange([_candle(10), _candle(10)], 2), [null, 0]);
  });

  test('Keltner uses an EMA center with independent ATR warm-up', () {
    final candles = [_candle(10), _candle(12), _candle(16)];
    final bands = keltnerChannels(candles, [10, 12, 16], 2, 2, 3);
    final middle = 11 + 10 / 3;
    expect(bands.middle, [null, 11, closeTo(middle, 1e-10)]);
    expect(bands.upper, [null, null, closeTo(middle + 4, 1e-10)]);
    expect(bands.lower, [null, null, closeTo(middle - 4, 1e-10)]);
    final flat = keltnerChannels([_candle(12)], [12], 1, 2, 1);
    expect(flat.upper, [12]);
    expect(flat.lower, [12]);
  });

  test('Donchian uses highs and lows and drops expired extrema', () {
    final bands = donchianChannels([
      _candle(10, high: 20, low: 5),
      _candle(12, high: 14, low: 11),
      _candle(13, high: 16, low: 9),
    ], 2);
    expect(bands.upper, [null, 20, 16]);
    expect(bands.middle, [null, 12.5, 12.5]);
    expect(bands.lower, [null, 5, 9]);
    final flat = donchianChannels([_candle(4), _candle(4)], 2);
    expect(flat.upper, [null, 4]);
    expect(flat.lower, [null, 4]);
  });

  test('SuperTrend trails its bands and flips in both directions', () {
    final candles = [
      for (final close in [10.0, 10.0, 14.0, 16.0, 9.0])
        _candle(close, high: close + 1, low: close - 1),
    ];
    final trend = superTrend(candles, 2, 1);
    expect(trend.downtrend, [null, 12, null, null, 14.625]);
    expect(trend.uptrend, [null, null, 10.5, 12.75, null]);
    final flat = superTrend([_candle(10), _candle(10)], 1, 3);
    expect(flat.uptrend, [null, null]);
    expect(flat.downtrend, [null, 10]);
    expect(superTrend(candles, 6, 1).downtrend, List.filled(5, null));
  });

  test('KDJ starts its smoothers at zero and allows J to exceed 100', () {
    final values = kdj([_candle(10), _candle(12), _candle(14)], 2, 2, 2);
    expect(values.k, [null, 50, 75]);
    expect(values.d, [null, 25, 50]);
    expect(values.j, [null, 100, 125]);
    final flat = kdj([_candle(10), _candle(10)], 2, 2, 2);
    expect(flat.k, [null, 25]);
    expect(flat.d, [null, 12.5]);
    expect(flat.j, [null, 50]);
  });

  test('DMI smooths directional movement and seeds ADX after DI', () {
    final values = dmi(
      [
        _candle(9, high: 10, low: 8),
        _candle(11, high: 12, low: 10),
        _candle(10, high: 11, low: 9),
        _candle(12, high: 13, low: 10),
      ],
      2,
      2,
    );
    expect(values.plus, [null, null, 40, closeTo(600 / 11, 1e-10)]);
    expect(values.minus, [null, null, 20, closeTo(100 / 11, 1e-10)]);
    expect(values.adx, [null, null, null, closeTo(1100 / 21, 1e-10)]);
    final flat = dmi(List.filled(4, _candle(10)), 2, 2);
    expect(flat.plus, [null, null, 0, 0]);
    expect(flat.minus, [null, null, 0, 0]);
    expect(flat.adx, [null, null, null, 0]);
  });

  test('MFI uses typical prices and recovers after volume gaps', () {
    final candles = [
      _candle(10, volume: 2),
      _candle(10, high: 16, low: 10, volume: 2), // Typical price 12.
      _candle(11, high: 11, low: 8, volume: 1), // Typical price 10.
      _candle(14),
      _candle(15, volume: 2),
      _candle(16, volume: 2),
    ];
    expect(moneyFlowIndex(candles, 2), [
      null,
      null,
      closeTo(1200 / 17, 1e-10),
      null,
      null,
      100,
    ]);
    expect(moneyFlowIndex(List.filled(3, _candle(10, volume: 2)), 2), [
      null,
      null,
      50,
    ]);
    expect(
      moneyFlowIndex(List.filled(3, _candle(10)), 2),
      List.filled(3, null),
    );
  });

  test('OBV starts at zero and skips missing volume without resetting', () {
    expect(
      onBalanceVolume([
        _candle(10, volume: 9),
        _candle(12, volume: 20),
        _candle(15),
        _candle(14, volume: 6),
        _candle(14, volume: 8),
      ]),
      [0, 20, null, 14, 14],
    );
    expect(onBalanceVolume([_candle(10), _candle(11)]), [null, null]);
    expect(onBalanceVolume([]), isEmpty);
  });
}

AssetPriceCandle _candle(
  double close, {
  double? high,
  double? low,
  double? volume,
}) => AssetPriceCandle(
  time: DateTime.utc(2026),
  open: close,
  high: high ?? close,
  low: low ?? close,
  close: close,
  volume: volume,
);
