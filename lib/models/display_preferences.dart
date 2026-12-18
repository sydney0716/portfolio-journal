import 'asset_price_history.dart';

/// Replaceable presentation preferences, separate from the canonical ledger.
class DisplayPreferences {
  const DisplayPreferences({
    this.showStatusChip = true,
    this.twoLineCompactHoldings = true,
    this.historyRange = MarketHistoryRange.sixMonths,
  });

  final bool showStatusChip;
  final bool twoLineCompactHoldings;
  final MarketHistoryRange historyRange;

  factory DisplayPreferences.fromJson(Map<String, dynamic> json) =>
      DisplayPreferences(
        historyRange: MarketHistoryRange.values.firstWhere(
          (range) => range.label == json['historyRange'],
          orElse: () => MarketHistoryRange.sixMonths,
        ),
        showStatusChip: json['showStatusChip'] is bool
            ? json['showStatusChip'] as bool
            : true,
        twoLineCompactHoldings: json['twoLineCompactHoldings'] is bool
            ? json['twoLineCompactHoldings'] as bool
            : true,
      );

  Map<String, dynamic> toJson() => {
    'historyRange': historyRange.label,
    'showStatusChip': showStatusChip,
    'twoLineCompactHoldings': twoLineCompactHoldings,
  };
}
