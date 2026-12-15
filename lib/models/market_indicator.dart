import 'asset.dart';
import 'portfolio_snapshot.dart';

enum MarketIndicatorType { equityIndex, exchangeRate }

class MarketIndicator {
  const MarketIndicator({
    required this.id,
    required this.label,
    required this.value,
    required this.dayChangePercent,
    this.type = MarketIndicatorType.equityIndex,
    this.source,
    this.asOf,
    this.fetchedAt,
    this.status = DataFreshnessStatus.fresh,
    this.message,
  });

  final String id;
  final String label;
  final double value;
  final double dayChangePercent;
  final MarketIndicatorType type;
  final String? source;
  final DateTime? asOf;
  final DateTime? fetchedAt;
  final DataFreshnessStatus status;
  final String? message;

  bool isFreshAt(DateTime now) => DataFreshness(
    asOf: asOf,
    fetchedAt: fetchedAt,
    source: source,
    status: status,
  ).isFreshAt(now);

  /// Display metadata for the shared price history model.
  Asset get historyAsset => Asset(
    ticker: id,
    name: label,
    type: AssetType.other,
    market: 'INDICATOR',
    sector: '',
    currency: switch (id.toUpperCase()) {
      'SP500' || 'NASDAQ' => 'USD',
      _ => 'KRW',
    },
  );

  factory MarketIndicator.fromJson(Map<String, dynamic> json) {
    final typeName = json['type'] as String?;
    final statusName = json['status'] as String?;
    return MarketIndicator(
      id: json['id'] as String? ?? '',
      label: json['label'] as String? ?? '',
      value: (json['value'] as num?)?.toDouble() ?? 0,
      dayChangePercent: (json['dayChangePercent'] as num?)?.toDouble() ?? 0,
      type: typeName == null
          ? MarketIndicatorType.equityIndex
          : MarketIndicatorType.values.firstWhere(
              (type) => type.name == typeName,
              orElse: () => MarketIndicatorType.equityIndex,
            ),
      source: json['source'] as String?,
      asOf: _dateTime(json['asOf']),
      fetchedAt: _dateTime(json['fetchedAt']),
      status: statusName == null
          ? DataFreshnessStatus.fresh
          : DataFreshnessStatus.values.firstWhere(
              (status) =>
                  status.label == statusName || status.name == statusName,
              orElse: () => DataFreshnessStatus.fresh,
            ),
      message: json['message'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'label': label,
      'value': value,
      'dayChangePercent': dayChangePercent,
      'type': type.name,
      if (source != null) 'source': source,
      if (asOf != null) 'asOf': asOf!.toIso8601String(),
      if (fetchedAt != null) 'fetchedAt': fetchedAt!.toIso8601String(),
      'status': status.label,
      if (message != null) 'message': message,
    };
  }
}

DateTime? _dateTime(Object? value) {
  if (value is! String || value.trim().isEmpty) return null;
  return DateTime.tryParse(value);
}
