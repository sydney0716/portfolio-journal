import '../models/models.dart';

class PortfolioAccounting {
  const PortfolioAccounting._();

  static const policyVersion = 'financial-calculation-policy-v3';

  static PortfolioAccountingResult project({
    required List<Holding> openingHoldings,
    double openingCashBalance = 0,
    Map<String, double>? openingCashBalances,
    required List<TransactionRecord> transactions,
    Map<String, double> latestPrices = const {},
    Map<String, double> latestDayChanges = const {},
    String baseCurrency = 'KRW',
    Map<String, double> exchangeRates = const {'KRW': 1},
  }) {
    final openLots = <_MutableLot>[];
    final realizedEvents = <RealizedPnLEvent>[];
    final netIncomeByCurrency = <String, _Decimal>{};
    final latestByTicker = Map<String, double>.of(latestPrices);
    final latestDayChangeByTicker = Map<String, double>.of(latestDayChanges);
    final protectedLatestTickers = latestByTicker.keys.toSet();
    final normalizedBaseCurrency = baseCurrency.toUpperCase();
    final rates = ExchangeRateHelper.normalize(
      baseCurrency: normalizedBaseCurrency,
      exchangeRates: exchangeRates,
    ).rates;
    final cashByCurrency = <String, _Decimal>{
      for (final entry
          in (openingCashBalances ??
                  {normalizedBaseCurrency: openingCashBalance})
              .entries)
        entry.key.toUpperCase(): _Decimal.fromDouble(entry.value),
    };

    for (final holding in openingHoldings) {
      final ticker = holding.asset.ticker;
      _requireAmount(
        holding.quantity,
        'Opening quantity is invalid for $ticker.',
      );
      _requireAmount(
        holding.averagePrice,
        'Opening average price is invalid for $ticker.',
        allowZero: true,
      );
      _requireAmount(
        holding.latestPrice,
        'Opening latest price is invalid for $ticker.',
        allowZero: true,
      );
      latestByTicker[holding.asset.ticker] = holding.latestPrice;
      final dayChangePercent = holding.dayChangePercent;
      if (dayChangePercent != null) {
        latestDayChangeByTicker.putIfAbsent(
          holding.asset.ticker,
          () => dayChangePercent,
        );
      }
      protectedLatestTickers.add(holding.asset.ticker);
      openLots.add(
        _MutableLot(
          lotId: 'opening:${holding.asset.ticker}',
          asset: holding.asset,
          acquiredAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          quantityRemaining: _Decimal.fromDouble(holding.quantity),
          costBasisRemaining: _Decimal.fromDouble(
            holding.quantity,
          ).times(_Decimal.fromDouble(holding.averagePrice)),
        ),
      );
    }

    for (final (index, transaction) in _indexedReplayOrder(transactions)) {
      try {
        _validateTransaction(transaction);
        final transactionCurrency = transaction.asset.currency.toUpperCase();
        switch (transaction.type) {
          case TransactionType.buy:
            _addCash(
              cashByCurrency,
              transactionCurrency,
              _Decimal.fromDouble(transaction.cashImpact),
            );
            if (transaction.price > 0 &&
                !protectedLatestTickers.contains(transaction.asset.ticker)) {
              latestByTicker[transaction.asset.ticker] = transaction.price;
            }
            final quantity = _Decimal.fromDouble(transaction.quantity);
            final grossCost = quantity.times(
              _Decimal.fromDouble(transaction.price),
            );
            openLots.add(
              _MutableLot(
                lotId: 'lot:${transaction.id}',
                asset: transaction.asset,
                acquiredAt: transaction.date,
                brokerOrder: transaction.broker == null ? null : index,
                quantityRemaining: quantity,
                costBasisRemaining:
                    grossCost +
                    _Decimal.fromDouble(transaction.fees) +
                    _Decimal.fromDouble(transaction.tax),
              ),
            );
          case TransactionType.sell:
            final quantitySold = _Decimal.fromDouble(transaction.quantity);
            final lots =
                openLots
                    .where(
                      (lot) =>
                          lot.asset.ticker == transaction.asset.ticker &&
                          lot.quantityRemaining > _Decimal.zero,
                    )
                    .toList()
                  ..sort((a, b) {
                    final acquiredComparison = a.acquiredAt.compareTo(
                      b.acquiredAt,
                    );
                    if (acquiredComparison != 0) return acquiredComparison;
                    final aOrder = a.brokerOrder;
                    final bOrder = b.brokerOrder;
                    if (aOrder != null && bOrder != null) {
                      return aOrder.compareTo(bOrder);
                    }
                    if (aOrder != null) return -1;
                    if (bOrder != null) return 1;
                    return a.lotId.compareTo(b.lotId);
                  });

            final available = lots.fold<_Decimal>(
              _Decimal.zero,
              (sum, lot) => sum + lot.quantityRemaining,
            );
            if (available < quantitySold) {
              throw PortfolioAccountingException(
                'Transaction ${transaction.id} sells more '
                '${transaction.asset.ticker} than the available long quantity.',
              );
            }

            _addCash(
              cashByCurrency,
              transactionCurrency,
              _Decimal.fromDouble(transaction.cashImpact),
            );
            if (!protectedLatestTickers.contains(transaction.asset.ticker)) {
              latestByTicker[transaction.asset.ticker] = transaction.price;
            }

            final netProceeds =
                quantitySold.times(_Decimal.fromDouble(transaction.price)) -
                _Decimal.fromDouble(transaction.fees) -
                _Decimal.fromDouble(transaction.tax);
            var remainingToSell = quantitySold;
            for (final lot in lots) {
              if (remainingToSell <= _Decimal.zero) break;
              final matchedQuantity = lot.quantityRemaining < remainingToSell
                  ? lot.quantityRemaining
                  : remainingToSell;
              final matchedBasis = lot.consume(matchedQuantity);
              final matchedProceeds = netProceeds.proportional(
                numerator: matchedQuantity,
                denominator: quantitySold,
              );
              realizedEvents.add(
                RealizedPnLEvent(
                  transactionId: transaction.id,
                  lotId: lot.lotId,
                  asset: transaction.asset,
                  soldAt: transaction.date,
                  quantity: matchedQuantity.toDouble(),
                  proceeds: matchedProceeds.toDouble(),
                  costBasis: matchedBasis.toDouble(),
                  realizedGainLoss: (matchedProceeds - matchedBasis).toDouble(),
                ),
              );
              remainingToSell -= matchedQuantity;
            }
          case TransactionType.dividend:
          case TransactionType.interest:
          case TransactionType.fee:
          case TransactionType.tax:
            final impact = _Decimal.fromDouble(transaction.cashImpact);
            _addCash(cashByCurrency, transactionCurrency, impact);
            _addCash(netIncomeByCurrency, transactionCurrency, impact);
          case TransactionType.deposit:
          case TransactionType.withdrawal:
            _addCash(
              cashByCurrency,
              transactionCurrency,
              _Decimal.fromDouble(transaction.cashImpact),
            );
          case TransactionType.exchange:
            // Deposit the target currency
            _addCash(
              cashByCurrency,
              transactionCurrency,
              _Decimal.fromDouble(transaction.quantity),
            );
            // Withdraw the source currency + fees
            if (transaction.linkedAsset != null) {
              final sourceCurrency = transaction.linkedAsset!.currency
                  .toUpperCase();
              final charges =
                  _Decimal.fromDouble(transaction.fees) +
                  _Decimal.fromDouble(transaction.tax);
              final sourceDeduction =
                  _Decimal.fromDouble(
                    transaction.quantity,
                  ).times(_Decimal.fromDouble(transaction.price)) +
                  charges;
              _addCash(
                cashByCurrency,
                sourceCurrency,
                _Decimal.zero - sourceDeduction,
              );
              if (charges > _Decimal.zero) {
                _addCash(
                  netIncomeByCurrency,
                  sourceCurrency,
                  _Decimal.zero - charges,
                );
              }
            }
        }
      } on PortfolioAccountingException catch (error) {
        throw PortfolioAccountingException(
          error.message,
          transactionId: transaction.id,
        );
      }
    }

    final grouped = <String, _HoldingAccumulator>{};
    for (final lot in openLots) {
      if (lot.quantityRemaining <= _Decimal.zero) continue;
      grouped
          .putIfAbsent(lot.asset.ticker, () => _HoldingAccumulator(lot.asset))
          .add(lot);
    }

    final holdings = grouped.values.map((accumulator) {
      final quantity = accumulator.quantity.toDouble();
      final averagePrice = accumulator.costBasis
          .divide(accumulator.quantity)
          .toDouble();
      return Holding(
        asset: accumulator.asset,
        quantity: quantity,
        averagePrice: averagePrice,
        latestPrice: latestByTicker[accumulator.asset.ticker] ?? averagePrice,
        dayChangePercent: latestDayChangeByTicker[accumulator.asset.ticker],
      );
    }).toList()..sort((a, b) => a.asset.ticker.compareTo(b.asset.ticker));

    final realizedGainLoss = realizedEvents.fold<double>(
      0,
      (sum, event) =>
          sum +
          event.realizedGainLoss *
              ExchangeRateHelper.rateFor(event.asset.currency, rates),
    );

    return PortfolioAccountingResult(
      holdings: List.unmodifiable(holdings),
      cashBalances: Map.unmodifiable({
        for (final entry in cashByCurrency.entries)
          entry.key: entry.value.toDouble(),
      }),
      baseCurrency: normalizedBaseCurrency,
      exchangeRates: Map.unmodifiable(rates),
      realizedGainLoss: realizedGainLoss,
      netIncomeByCurrency: Map.unmodifiable({
        for (final entry in netIncomeByCurrency.entries)
          if (entry.value != _Decimal.zero) entry.key: entry.value.toDouble(),
      }),
      realizedEvents: List.unmodifiable(realizedEvents),
    );
  }

  static Iterable<TransactionRecord> inReplayOrder(
    List<TransactionRecord> transactions,
  ) => _indexedReplayOrder(transactions).map((entry) => entry.$2);

  static List<(int, TransactionRecord)> _indexedReplayOrder(
    List<TransactionRecord> transactions,
  ) {
    // Imported buys may be clamped to a same-day sell timestamp. Preserve
    // their ledger order there, including when the broker gave them one time.
    return transactions.indexed.toList()..sort((a, b) {
      final dateComparison = a.$2.date.compareTo(b.$2.date);
      if (dateComparison != 0) return dateComparison;
      final aBuy = _isBrokerBuy(a.$2);
      final bBuy = _isBrokerBuy(b.$2);
      if (aBuy != bBuy) return aBuy ? -1 : 1;
      return aBuy ? a.$1.compareTo(b.$1) : a.$2.id.compareTo(b.$2.id);
    });
  }

  static void _validateTransaction(TransactionRecord transaction) {
    if (transaction.asset.ticker.trim().isEmpty) {
      throw PortfolioAccountingException(
        'Transaction ${transaction.id} is missing an asset identity.',
      );
    }
    final id = transaction.id;
    _requireAmount(
      transaction.quantity,
      'Transaction $id has invalid quantity.',
    );
    _requireTransactionPrecision(transaction.quantity, 'quantity', id);
    _requireAmount(
      transaction.price,
      'Transaction $id has invalid price or amount.',
      allowZero: true,
    );
    _requireAmount(
      transaction.fees,
      'Transaction $id has invalid fees.',
      allowZero: true,
    );
    _requireAmount(
      transaction.tax,
      'Transaction $id has invalid tax.',
      allowZero: true,
    );
    _requireTransactionPrecision(
      transaction.price,
      'price or amount',
      id,
      zeroMessage: transaction.type == TransactionType.buy
          ? null
          : 'Transaction $id requires a positive price or amount.',
    );
    _requireTransactionPrecision(transaction.fees, 'fees', id);
    _requireTransactionPrecision(transaction.tax, 'tax', id);
    if (!_allowsLinkedFeesAndTax(transaction.type) &&
        (transaction.fees != 0 || transaction.tax != 0)) {
      throw PortfolioAccountingException(
        'Transaction ${transaction.id} cannot include linked fees or tax.',
      );
    }
    if (transaction.type == TransactionType.exchange) {
      final linkedAsset = transaction.linkedAsset;
      if (transaction.asset.type != AssetType.cash ||
          linkedAsset?.type != AssetType.cash) {
        throw PortfolioAccountingException(
          'Transaction ${transaction.id} requires both exchange currencies.',
        );
      }
      if (transaction.asset.currency.toUpperCase() ==
          linkedAsset!.currency.toUpperCase()) {
        throw PortfolioAccountingException(
          'Transaction ${transaction.id} must exchange different currencies.',
        );
      }
    }
  }

  static bool _isBrokerBuy(TransactionRecord transaction) =>
      transaction.type == TransactionType.buy && transaction.broker != null;

  static bool _allowsLinkedFeesAndTax(TransactionType type) {
    return switch (type) {
      TransactionType.buy ||
      TransactionType.sell ||
      TransactionType.dividend ||
      TransactionType.exchange => true,
      TransactionType.deposit ||
      TransactionType.withdrawal ||
      TransactionType.fee ||
      TransactionType.tax ||
      TransactionType.interest => false,
    };
  }

  static void _requireTransactionPrecision(
    double value,
    String label,
    String transactionId, {
    String? zeroMessage,
  }) {
    if (value == 0) {
      if (zeroMessage != null) throw PortfolioAccountingException(zeroMessage);
      return;
    }
    if (_Decimal.fromDouble(value) <= _Decimal.zero) {
      throw PortfolioAccountingException(
        'Transaction $transactionId has $label below supported precision.',
      );
    }
  }

  static void _requireAmount(
    double value,
    String message, {
    bool allowZero = false,
  }) {
    if (!value.isFinite || (allowZero ? value < 0 : value <= 0)) {
      throw PortfolioAccountingException(message);
    }
  }

  static void _addCash(
    Map<String, _Decimal> balances,
    String currency,
    _Decimal amount,
  ) {
    balances.update(
      currency.toUpperCase(),
      (value) => value + amount,
      ifAbsent: () => amount,
    );
  }
}

class PortfolioAccountingResult {
  PortfolioAccountingResult({
    required this.holdings,
    Map<String, double>? cashBalances,
    double? cashBalance,
    this.baseCurrency = 'KRW',
    Map<String, double> exchangeRates = const {'KRW': 1},
    required this.realizedGainLoss,
    this.netIncomeByCurrency = const {},
    required this.realizedEvents,
  }) : cashBalances = Map.unmodifiable(
         cashBalances ?? {baseCurrency.toUpperCase(): cashBalance ?? 0},
       ),
       exchangeRates = ExchangeRateHelper.normalize(
         baseCurrency: baseCurrency,
         exchangeRates: exchangeRates,
       ).rates;

  final List<Holding> holdings;
  final Map<String, double> cashBalances;
  final String baseCurrency;
  final Map<String, double> exchangeRates;
  final double realizedGainLoss;
  final Map<String, double> netIncomeByCurrency;
  final List<RealizedPnLEvent> realizedEvents;

  double get cashBalance {
    return ExchangeRateHelper.baseCashBalance(
      cashBalances: cashBalances,
      exchangeRates: exchangeRates,
    );
  }
}

class RealizedPnLEvent {
  const RealizedPnLEvent({
    required this.transactionId,
    required this.lotId,
    required this.asset,
    required this.soldAt,
    required this.quantity,
    required this.proceeds,
    required this.costBasis,
    required this.realizedGainLoss,
  });

  final String transactionId;
  final String lotId;
  final Asset asset;
  final DateTime soldAt;
  final double quantity;
  final double proceeds;
  final double costBasis;
  final double realizedGainLoss;
}

class PortfolioAccountingException implements Exception {
  const PortfolioAccountingException(this.message, {this.transactionId});

  final String message;
  final String? transactionId;

  @override
  String toString() => message;
}

class _MutableLot {
  _MutableLot({
    required this.lotId,
    required this.asset,
    required this.acquiredAt,
    this.brokerOrder,
    required this.quantityRemaining,
    required this.costBasisRemaining,
  });

  final String lotId;
  final Asset asset;
  final DateTime acquiredAt;
  final int? brokerOrder;
  _Decimal quantityRemaining;
  _Decimal costBasisRemaining;

  _Decimal consume(_Decimal quantity) {
    final matchedBasis = quantity == quantityRemaining
        ? costBasisRemaining
        : quantity.times(costBasisRemaining.divide(quantityRemaining));
    quantityRemaining -= quantity;
    costBasisRemaining -= matchedBasis;
    return matchedBasis;
  }
}

class _HoldingAccumulator {
  _HoldingAccumulator(this.asset);

  final Asset asset;
  var quantity = _Decimal.zero;
  var costBasis = _Decimal.zero;

  void add(_MutableLot lot) {
    quantity += lot.quantityRemaining;
    costBasis += lot.costBasisRemaining;
  }
}

class _Decimal implements Comparable<_Decimal> {
  const _Decimal._(this._value);

  static const scaleDigits = 12;
  static const scale = 1000000000000;
  static final _scale = BigInt.from(scale);
  static final _halfScale = BigInt.from(scale ~/ 2);
  static final _two = BigInt.from(2);
  static final zero = _Decimal._(BigInt.zero);

  final BigInt _value;

  factory _Decimal.fromDouble(double value) {
    if (!value.isFinite) {
      throw const PortfolioAccountingException('Value must be finite.');
    }
    final magnitude = value.abs();
    // At this magnitude toStringAsFixed switches to exponential notation.
    if (magnitude >= 1e21) {
      throw const PortfolioAccountingException(
        'Value exceeds the supported decimal range.',
      );
    }
    final negative = value < 0;
    final text = magnitude.toStringAsFixed(scaleDigits);
    final parts = text.split('.');
    final whole = BigInt.parse(parts.first);
    final fraction = BigInt.parse(parts.last);
    final scaled = whole * _scale + fraction;
    return _Decimal._(negative ? -scaled : scaled);
  }

  double toDouble() => _value.toDouble() / scale;

  _Decimal times(_Decimal other) {
    final negative = _value.isNegative ^ other._value.isNegative;
    final absoluteProduct = _value.abs() * other._value.abs();
    final scaled = (absoluteProduct + _halfScale) ~/ _scale;
    return _Decimal._(negative ? -scaled : scaled);
  }

  _Decimal divide(_Decimal other) {
    if (other._value == BigInt.zero) {
      throw const PortfolioAccountingException('Cannot divide by zero.');
    }
    final negative = _value.isNegative ^ other._value.isNegative;
    final absoluteDividend = _value.abs() * _scale;
    final scaled =
        (absoluteDividend + other._value.abs() ~/ _two) ~/ other._value.abs();
    return _Decimal._(negative ? -scaled : scaled);
  }

  _Decimal proportional({
    required _Decimal numerator,
    required _Decimal denominator,
  }) {
    if (denominator._value == BigInt.zero) {
      throw const PortfolioAccountingException('Cannot allocate by zero.');
    }
    final negative =
        _value.isNegative ^
        numerator._value.isNegative ^
        denominator._value.isNegative;
    final absoluteDividend = _value.abs() * numerator._value.abs();
    final scaled =
        (absoluteDividend + denominator._value.abs() ~/ _two) ~/
        denominator._value.abs();
    return _Decimal._(negative ? -scaled : scaled);
  }

  _Decimal operator +(_Decimal other) => _Decimal._(_value + other._value);
  _Decimal operator -(_Decimal other) => _Decimal._(_value - other._value);
  bool operator <(_Decimal other) => _value < other._value;
  bool operator <=(_Decimal other) => _value <= other._value;
  bool operator >(_Decimal other) => _value > other._value;
  bool operator >=(_Decimal other) => _value >= other._value;

  @override
  int compareTo(_Decimal other) => _value.compareTo(other._value);

  @override
  bool operator ==(Object other) {
    return other is _Decimal && other._value == _value;
  }

  @override
  int get hashCode => _value.hashCode;
}
