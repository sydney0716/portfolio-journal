import 'asset_price_history.dart';
import 'chart_indicator.dart';

/// Replaceable presentation preferences, separate from the canonical ledger.
class DisplayPreferences {
  const DisplayPreferences({
    this.showStatusChip = true,
    this.twoLineCompactHoldings = true,
    this.expandedAssetChart = false,
    this.historyRange = MarketHistoryRange.sixMonths,
    this.indicators = ChartIndicator.defaults,
  });

  final bool showStatusChip;
  final bool twoLineCompactHoldings;
  final bool expandedAssetChart;
  final MarketHistoryRange historyRange;
  final List<ChartIndicator> indicators;

  factory DisplayPreferences.fromJson(Map<String, dynamic> json) =>
      DisplayPreferences(
        expandedAssetChart: json['expandedAssetChart'] == true,
        indicators: switch (json['indicators']) {
          final List<Object?> entries => List.unmodifiable(
            entries
                .map(ChartIndicator.fromJson)
                .whereType<ChartIndicator>()
                .take(ChartIndicator.maxCount),
          ),
          _ => ChartIndicator.defaults,
        },
        historyRange: MarketHistoryRange.chartPresets.firstWhere(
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
    'indicators': [for (final indicator in indicators) indicator.toJson()],
    'expandedAssetChart': expandedAssetChart,
    'historyRange': historyRange.label,
    'showStatusChip': showStatusChip,
    'twoLineCompactHoldings': twoLineCompactHoldings,
  };
}
