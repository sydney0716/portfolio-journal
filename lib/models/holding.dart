import 'asset.dart';
import 'exchange_rates.dart';

class Holding {
  const Holding({
    required this.asset,
    required this.quantity,
    required this.averagePrice,
    required this.latestPrice,
    this.dayChangePercent,
  });

  final Asset asset;
  final double quantity;
  final double averagePrice;
  final double latestPrice;
  final double? dayChangePercent;

  factory Holding.fromJson(Map<String, dynamic> json) {
    final asset = Asset.fromJson(json['asset'] as Map<String, dynamic>);
    return Holding(
      asset: asset,
      quantity: (json['quantity'] as num).toDouble(),
      averagePrice: asset.normalizeListedPrice(
        (json['averagePrice'] as num).toDouble(),
      ),
      latestPrice: asset.normalizeListedPrice(
        (json['latestPrice'] as num).toDouble(),
      ),
      dayChangePercent: (json['dayChangePercent'] as num?)?.toDouble(),
    );
  }

  double get costBasis => quantity * averagePrice;
  double get marketValue => quantity * latestPrice;
  double get gainLoss => marketValue - costBasis;

  double get gainLossPercent {
    if (costBasis == 0) return 0;
    return gainLoss / costBasis;
  }

  double costBasisInBase(Map<String, double> exchangeRates) {
    return costBasis *
        ExchangeRateHelper.rateFor(asset.currency, exchangeRates);
  }

  double marketValueInBase(Map<String, double> exchangeRates) {
    return marketValue *
        ExchangeRateHelper.rateFor(asset.currency, exchangeRates);
  }

  double gainLossInBase(Map<String, double> exchangeRates) {
    return gainLoss * ExchangeRateHelper.rateFor(asset.currency, exchangeRates);
  }

  Holding copyWith({
    Asset? asset,
    double? quantity,
    double? averagePrice,
    double? latestPrice,
    double? dayChangePercent,
    bool clearDayChangePercent = false,
  }) {
    return Holding(
      asset: asset ?? this.asset,
      quantity: quantity ?? this.quantity,
      averagePrice: averagePrice ?? this.averagePrice,
      latestPrice: latestPrice ?? this.latestPrice,
      dayChangePercent: clearDayChangePercent
          ? null
          : dayChangePercent ?? this.dayChangePercent,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'asset': asset.toJson(),
      'quantity': quantity,
      'averagePrice': averagePrice,
      'latestPrice': latestPrice,
      'dayChangePercent': dayChangePercent,
    };
  }
}
