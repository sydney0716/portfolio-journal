class NormalizedExchangeRates {
  const NormalizedExchangeRates({
    required this.rates,
    required this.didBackfill,
  });

  final Map<String, double> rates;
  final bool didBackfill;
}

class ExchangeRateHelper {
  const ExchangeRateHelper._();

  static NormalizedExchangeRates normalize({
    required String baseCurrency,
    Map<String, double> exchangeRates = const {},
    Iterable<String> requiredCurrencies = const [],
    Map<String, double> fallbackRates = const {},
  }) {
    final rates = <String, double>{
      ...exchangeRates.map(
        (currency, rate) => MapEntry(currency.toUpperCase(), rate),
      ),
      baseCurrency.toUpperCase(): 1.0,
    };
    final normalizedFallbackRates = fallbackRates.map(
      (currency, rate) => MapEntry(currency.toUpperCase(), rate),
    );
    for (final entry in exchangeRates.entries) {
      if (!entry.value.isFinite || entry.value <= 0) {
        throw FormatException('Invalid exchange rate for ${entry.key}.');
      }
    }
    var didBackfill = false;

    for (final currency in requiredCurrencies) {
      final normalized = currency.toUpperCase();
      if (normalized.isEmpty || rates.containsKey(normalized)) continue;
      final fallback = normalizedFallbackRates[normalized];
      if (fallback == null) continue;
      if (!fallback.isFinite || fallback <= 0) {
        throw FormatException('Invalid fallback rate for $normalized.');
      }
      rates[normalized] = fallback;
      didBackfill = true;
    }

    return NormalizedExchangeRates(
      rates: Map.unmodifiable(rates),
      didBackfill: didBackfill,
    );
  }

  static double rateFor(String currency, Map<String, double> exchangeRates) {
    final rate = exchangeRates[currency.toUpperCase()];
    if (rate == null || !rate.isFinite || rate <= 0) {
      throw StateError('No valid exchange rate for ${currency.toUpperCase()}.');
    }
    return rate;
  }

  static double baseCashBalance({
    required Map<String, double> cashBalances,
    required Map<String, double> exchangeRates,
  }) {
    return cashBalances.entries.fold<double>(
      0,
      (sum, entry) => sum + entry.value * rateFor(entry.key, exchangeRates),
    );
  }
}
