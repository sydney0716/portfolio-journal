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
      baseCurrency.toUpperCase(): 1.0,
      ...exchangeRates.map(
        (currency, rate) => MapEntry(currency.toUpperCase(), rate),
      ),
    };
    final normalizedFallbackRates = fallbackRates.map(
      (currency, rate) => MapEntry(currency.toUpperCase(), rate),
    );
    var didBackfill = false;

    for (final currency in requiredCurrencies) {
      final normalized = currency.toUpperCase();
      if (normalized.isEmpty || rates.containsKey(normalized)) continue;
      final fallback = normalizedFallbackRates[normalized];
      if (fallback == null) continue;
      rates[normalized] = fallback;
      didBackfill = true;
    }

    return NormalizedExchangeRates(
      rates: Map.unmodifiable(rates),
      didBackfill: didBackfill,
    );
  }

  static double rateFor(String currency, Map<String, double> exchangeRates) {
    return exchangeRates[currency.toUpperCase()] ?? 1;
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
