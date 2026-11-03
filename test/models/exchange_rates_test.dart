import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/exchange_rates.dart';

void main() {
  test('base rate remains one even when a supplied rate conflicts', () {
    expect(
      ExchangeRateHelper.normalize(
        baseCurrency: 'KRW',
        exchangeRates: {'KRW': 2, 'USD': 1400},
      ).rates,
      {'KRW': 1.0, 'USD': 1400.0},
    );
  });
  test('invalid and missing conversion rates never imply parity', () {
    for (final value in [0.0, -1.0, double.nan, double.infinity]) {
      expect(
        () => ExchangeRateHelper.normalize(
          baseCurrency: 'KRW',
          exchangeRates: {'USD': value},
        ),
        throwsFormatException,
      );
    }
    expect(
      () => ExchangeRateHelper.rateFor('EUR', {'KRW': 1}),
      throwsStateError,
    );
  });
}
