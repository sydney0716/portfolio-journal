import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/charts/indicators/bollinger_bands.dart';
import 'package:portfolio_journal/charts/indicators/macd.dart';
import 'package:portfolio_journal/charts/indicators/moving_average.dart';
import 'package:portfolio_journal/charts/indicators/rsi.dart';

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
}
