import 'exchange_rates.dart';
import 'holding.dart';

enum DataFreshnessStatus {
  fresh('fresh'),
  cached('cached'),
  stale('stale'),
  fallback('fallback'),
  partial('partial'),
  failed('failed'),
  skipped('skipped'),
  unavailable('unavailable');

  const DataFreshnessStatus(this.label);

  final String label;

  bool get isProblem {
    return switch (this) {
      DataFreshnessStatus.fresh || DataFreshnessStatus.cached => false,
      DataFreshnessStatus.stale ||
      DataFreshnessStatus.fallback ||
      DataFreshnessStatus.partial ||
      DataFreshnessStatus.failed ||
      DataFreshnessStatus.skipped ||
      DataFreshnessStatus.unavailable => true,
    };
  }
}

class DataFreshness {
  const DataFreshness({
    this.asOf,
    this.fetchedAt,
    this.source,
    this.status = DataFreshnessStatus.fresh,
    this.message,
    this.updatedCount = 0,
    this.failedCount = 0,
    this.skippedCount = 0,
  });

  final DateTime? asOf;
  final DateTime? fetchedAt;
  final String? source;
  final DataFreshnessStatus status;
  final String? message;
  final int updatedCount;
  final int failedCount;
  final int skippedCount;

  DateTime? get freshnessTime => asOf ?? (source == 'toss' ? fetchedAt : null);

  /// Daily data stays current across a normal market weekend. Toss values
  /// without an observation time can be aged by their server fetch time.
  bool isFreshAt(DateTime now, {Duration maxAge = const Duration(days: 3)}) {
    final time = freshnessTime;
    if (isProblem || time == null) return false;
    final age = now.toUtc().difference(time.toUtc());
    return age >= const Duration(minutes: -5) && age <= maxAge;
  }

  bool get isProblem {
    return status.isProblem || failedCount > 0 || skippedCount > 0;
  }
}

class RefreshOutcome {
  const RefreshOutcome({
    required this.status,
    required this.attemptedAt,
    this.source,
    this.message,
    this.updatedCount = 0,
    this.failedCount = 0,
    this.skippedCount = 0,
  });

  factory RefreshOutcome.failed({
    required DateTime attemptedAt,
    String? source,
    String? message,
    int failedCount = 1,
    int skippedCount = 0,
  }) {
    return RefreshOutcome(
      status: DataFreshnessStatus.failed,
      attemptedAt: attemptedAt,
      source: source,
      message: message,
      failedCount: failedCount,
      skippedCount: skippedCount,
    );
  }

  final DataFreshnessStatus status;
  final DateTime attemptedAt;
  final String? source;
  final String? message;
  final int updatedCount;
  final int failedCount;
  final int skippedCount;

  bool get isProblem {
    return status.isProblem || failedCount > 0 || skippedCount > 0;
  }

  DataFreshness toPriceFreshness({
    DateTime? asOf,
    String? fallbackSource,
    String? fallbackMessage,
  }) {
    return DataFreshness(
      asOf: asOf ?? attemptedAt,
      source: source ?? fallbackSource,
      status: status,
      message: message ?? fallbackMessage,
      updatedCount: updatedCount,
      failedCount: failedCount,
      skippedCount: skippedCount,
    );
  }
}

class PortfolioSnapshot {
  PortfolioSnapshot({
    required List<Holding> holdings,
    required this.refreshedAt,
    double? cashBalance,
    Map<String, double>? cashBalances,
    this.baseCurrency = 'KRW',
    Map<String, double> exchangeRates = const {'KRW': 1},
    this.realizedGainLoss = 0,
    this.calculationPolicyVersion,
    DataFreshness? priceFreshness,
    DataFreshness? fxFreshness,
    this.refreshOutcome,
  }) : holdings = List.unmodifiable(holdings),
       cashBalances = Map.unmodifiable(
         cashBalances ?? {baseCurrency.toUpperCase(): cashBalance ?? 0},
       ),
       exchangeRates = ExchangeRateHelper.normalize(
         baseCurrency: baseCurrency,
         exchangeRates: exchangeRates,
       ).rates,
       priceFreshness = priceFreshness ?? DataFreshness(asOf: refreshedAt),
       fxFreshness = fxFreshness ?? DataFreshness(asOf: refreshedAt);

  final List<Holding> holdings;
  final DateTime refreshedAt;
  final String baseCurrency;
  final Map<String, double> cashBalances;
  final Map<String, double> exchangeRates;
  final double realizedGainLoss;
  final String? calculationPolicyVersion;
  final DataFreshness priceFreshness;
  final DataFreshness fxFreshness;
  final RefreshOutcome? refreshOutcome;

  bool get hasStaleValuation => hasStaleValuationAt(DateTime.now());

  bool hasStaleValuationAt(DateTime now) {
    if (holdings.isNotEmpty && priceFreshness.isProblem) return true;
    final usesFetchTime =
        fxFreshness.asOf == null && fxFreshness.freshnessTime != null;
    if (!fxFreshness.isProblem &&
        !(usesFetchTime && !fxFreshness.isFreshAt(now))) {
      return false;
    }

    final base = baseCurrency.toUpperCase();
    return holdings.any(
          (holding) => holding.asset.currency.toUpperCase() != base,
        ) ||
        cashBalances.entries.any(
          (entry) => entry.value != 0 && entry.key.toUpperCase() != base,
        );
  }

  double get cashBalance {
    return ExchangeRateHelper.baseCashBalance(
      cashBalances: cashBalances,
      exchangeRates: exchangeRates,
    );
  }

  double get investedValue {
    return holdings.fold<double>(
      0,
      (sum, holding) => sum + holding.marketValueInBase(exchangeRates),
    );
  }

  double get totalValue => investedValue + cashBalance;

  double get costBasis {
    return holdings.fold<double>(
      0,
      (sum, holding) => sum + holding.costBasisInBase(exchangeRates),
    );
  }

  double get unrealizedGainLoss => investedValue - costBasis;

  double get dayChangeValue {
    return holdings.fold<double>(0, (sum, holding) {
      if (holding.dayChangePercent == null) return sum;
      final current = holding.marketValueInBase(exchangeRates);
      final previous = current / (1 + holding.dayChangePercent!);
      return sum + (current - previous);
    });
  }

  double get dayChangePercent {
    final previousTotal = holdings.fold<double>(0, (sum, holding) {
      final current = holding.marketValueInBase(exchangeRates);
      final previous = holding.dayChangePercent == null
          ? current
          : current / (1 + holding.dayChangePercent!);
      return sum + previous;
    });
    if (previousTotal == 0) return 0;
    return dayChangeValue / previousTotal;
  }

  double get unrealizedGainLossPercent {
    if (costBasis == 0) return 0;
    return unrealizedGainLoss / costBasis;
  }

  Map<String, double> allocationByAssetType() {
    final allocations = <String, double>{};
    for (final holding in holdings) {
      final value = holding.marketValueInBase(exchangeRates);
      allocations.update(
        holding.asset.displayType,
        (current) => current + value,
        ifAbsent: () => value,
      );
    }
    if (cashBalance > 0) {
      allocations['Cash'] = cashBalance;
    }
    return allocations;
  }

  Map<String, double> allocationByCurrency() {
    final allocations = <String, double>{};
    for (final holding in holdings) {
      final value = holding.marketValueInBase(exchangeRates);
      allocations.update(
        holding.asset.currency.toUpperCase(),
        (current) => current + value,
        ifAbsent: () => value,
      );
    }
    for (final entry in cashBalances.entries) {
      final value =
          entry.value * ExchangeRateHelper.rateFor(entry.key, exchangeRates);
      if (value <= 0) continue;
      allocations.update(
        entry.key.toUpperCase(),
        (current) => current + value,
        ifAbsent: () => value,
      );
    }
    return allocations;
  }

  Map<String, double> allocationByAsset() {
    final allocations = <String, double>{};
    for (final holding in holdings) {
      final value = holding.marketValueInBase(exchangeRates);
      allocations.update(
        holding.asset.chartLabel,
        (current) => current + value,
        ifAbsent: () => value,
      );
    }
    if (cashBalance > 0) {
      allocations['Cash'] = cashBalance;
    }
    return allocations;
  }

  PortfolioSnapshot copyWith({
    List<Holding>? holdings,
    DateTime? refreshedAt,
    Map<String, double>? cashBalances,
    String? baseCurrency,
    Map<String, double>? exchangeRates,
    double? realizedGainLoss,
    String? calculationPolicyVersion,
    DataFreshness? priceFreshness,
    DataFreshness? fxFreshness,
    RefreshOutcome? refreshOutcome,
  }) {
    return PortfolioSnapshot(
      holdings: holdings ?? this.holdings,
      refreshedAt: refreshedAt ?? this.refreshedAt,
      cashBalances: cashBalances ?? this.cashBalances,
      baseCurrency: baseCurrency ?? this.baseCurrency,
      exchangeRates: exchangeRates ?? this.exchangeRates,
      realizedGainLoss: realizedGainLoss ?? this.realizedGainLoss,
      calculationPolicyVersion:
          calculationPolicyVersion ?? this.calculationPolicyVersion,
      priceFreshness: priceFreshness ?? this.priceFreshness,
      fxFreshness: fxFreshness ?? this.fxFreshness,
      refreshOutcome: refreshOutcome ?? this.refreshOutcome,
    );
  }
}
