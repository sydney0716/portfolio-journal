import '../models/models.dart';
import 'formatters.dart';

class TransactionPnL {
  const TransactionPnL({
    required this.asset,
    required this.amount,
    required this.costBasis,
  });

  factory TransactionPnL.fromEvent(RealizedPnLEvent event) {
    return TransactionPnL(
      asset: event.asset,
      amount: event.realizedGainLoss,
      costBasis: event.costBasis,
    );
  }

  final Asset asset;
  final double amount;
  final double costBasis;

  double get percent => costBasis == 0 ? 0 : amount / costBasis;

  TransactionPnL add(RealizedPnLEvent event) {
    return TransactionPnL(
      asset: asset,
      amount: amount + event.realizedGainLoss,
      costBasis: costBasis + event.costBasis,
    );
  }

  String get formatted {
    final signedAmount = formatSignedCurrency(amount, currency: asset.currency);
    return '$signedAmount (${formatSignedPercent(percent)})';
  }

  static Map<String, TransactionPnL> byTransactionId(
    List<TransactionRecord> transactions,
    Map<String, double> exchangeRates,
  ) {
    try {
      final result = PortfolioAccounting.project(
        openingHoldings: const [],
        openingCashBalances: const {},
        transactions: transactions,
        exchangeRates: exchangeRates,
      );
      final grouped = <String, TransactionPnL>{};
      for (final event in result.realizedEvents) {
        grouped.update(
          event.transactionId,
          (current) => current.add(event),
          ifAbsent: () => TransactionPnL.fromEvent(event),
        );
      }
      return grouped;
    } on PortfolioAccountingException {
      return const {};
    }
  }
}
