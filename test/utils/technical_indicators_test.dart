import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/utils/technical_indicators.dart';

void main() {
  test('moving average uses the last N closes', () {
    expect(simpleMovingAverage([99, 3, 6, 12], 3), 7);
    expect(simpleMovingAverage([9], 2), isNull);
    expect(simpleMovingAverage([9], 0), isNull);
  });

  test('Bollinger Bands use population variance over the trailing window', () {
    // 8 and 12 have a mean of 10 and population standard deviation of 2.
    expect(bollingerBands([99, 8, 12], 2, 2.5), (
      upper: 15,
      middle: 10,
      lower: 5,
    ));
    expect(bollingerBands([10, 10], 2, 2), (upper: 10, middle: 10, lower: 10));
    expect(bollingerBands([10], 2, 2), isNull);
    expect(bollingerBands([10], 1, double.infinity), isNull);
  });

  test('RSI uses an initial mean and Wilder smoothing on later changes', () {
    // With N=2, changes +2 and -1 seed averages (1, 0.5).
    // Then +3 and -2 produce (2, 0.25) and (1, 1.125).
    expect(relativeStrengthIndex([10, 12, 11], 2), closeTo(66.6666667, 1e-7));
    expect(
      relativeStrengthIndex([10, 12, 11, 14, 12], 2),
      closeTo(47.0588235, 1e-7),
    );
    expect(relativeStrengthIndex([10, 12], 2), isNull);
  });

  test('RSI is neutral when flat and reaches its bounds on one-way moves', () {
    expect(relativeStrengthIndex([10, 10, 10, 10], 2), 50);
    expect(relativeStrengthIndex([10, 11, 12], 2), 100);
    expect(relativeStrengthIndex([12, 11, 10], 2), 0);
    expect(relativeStrengthIndex([10, 12, double.nan], 2), isNull);
  });
}
