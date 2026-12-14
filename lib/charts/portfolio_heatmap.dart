import 'package:flutter/material.dart';

import 'heatmap_treemap.dart';
import '../models/models.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

class PortfolioHeatmap extends StatelessWidget {
  const PortfolioHeatmap({
    super.key,
    required this.holdings,
    required this.exchangeRates,
    this.cashBalances = const {},
    this.metric = PortfolioHeatmapMetric.dayChange,
    this.onHoldingSelected,
  });

  final List<Holding> holdings;
  final Map<String, double> exchangeRates;
  final Map<String, double> cashBalances;
  final PortfolioHeatmapMetric metric;
  final ValueChanged<Holding>? onHoldingSelected;

  @override
  Widget build(BuildContext context) {
    final holdingItems =
        [
            for (final holding in holdings)
              _TreemapItem.holding(
                holding,
                holding.marketValueInBase(exchangeRates),
              ),
          ].where((item) => item.value > 0).toList()
          ..sort((a, b) => b.value.compareTo(a.value));
    final holdingsBySector = <String, List<_TreemapItem>>{};
    for (final item in holdingItems) {
      final sector = item.holding!.asset.sector.trim();
      final label = sector.isEmpty ? 'Other' : sector;
      holdingsBySector.putIfAbsent(label, () => []).add(item);
    }
    final cashItems = [
      for (final entry in cashBalances.entries)
        if (entry.value != 0)
          _TreemapItem.cash(
            entry.key.toUpperCase(),
            entry.value.abs() *
                ExchangeRateHelper.rateFor(entry.key, exchangeRates),
          ),
    ]..sort((a, b) => b.value.compareTo(a.value));
    final groups = [
      for (final entry in holdingsBySector.entries)
        _HeatmapGroup(entry.key, entry.value),
      if (cashItems.isNotEmpty) _HeatmapGroup('Cash', cashItems, isCash: true),
    ]..sort((a, b) => b.value.compareTo(a.value));

    return TreemapChart<_HeatmapGroup>(
      items: groups,
      valueOf: (group) => group.value,
      heightForWidth: (width) => width < 520 ? 420.0 : 380.0,
      itemBuilder: (context, group) => _HeatmapGroupView(
        group: group,
        metric: metric,
        onHoldingSelected: onHoldingSelected,
      ),
    );
  }
}

enum PortfolioHeatmapMetric {
  dayChange('1D'),
  gainLoss('P/L');

  const PortfolioHeatmapMetric(this.label);

  final String label;

  double? valueFor(Holding holding) {
    return switch (this) {
      PortfolioHeatmapMetric.dayChange => holding.dayChangePercent,
      PortfolioHeatmapMetric.gainLoss => holding.gainLossPercent,
    };
  }

  String semanticLabelFor(String percentText) {
    return switch (this) {
      PortfolioHeatmapMetric.dayChange => 'day change $percentText',
      PortfolioHeatmapMetric.gainLoss => 'P and L $percentText',
    };
  }
}

class _TreemapItem {
  const _TreemapItem.holding(Holding this.holding, this.value)
    : cashCurrency = null;
  const _TreemapItem.cash(String this.cashCurrency, this.value)
    : holding = null;

  final Holding? holding;
  final String? cashCurrency;
  final double value;
}

class _HeatmapGroup {
  _HeatmapGroup(this.label, this.items, {this.isCash = false})
    : value = items.fold<double>(0, (sum, item) => sum + item.value);

  final String label;
  final bool isCash;
  final List<_TreemapItem> items;
  final double value;
}

class _HeatmapGroupView extends StatelessWidget {
  const _HeatmapGroupView({
    required this.group,
    required this.metric,
    required this.onHoldingSelected,
  });

  final _HeatmapGroup group;
  final PortfolioHeatmapMetric metric;
  final ValueChanged<Holding>? onHoldingSelected;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: group.isCash ? group.label : '${group.label} sector',
      child: Container(
        foregroundDecoration: BoxDecoration(
          border: Border.all(color: AppTheme.borderStrong),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final height = constraints.maxHeight;
            final showHeader = width >= 118 && height >= 84;
            final headerHeight = showHeader ? 22.0 : 0.0;
            final contentHeight = height - headerHeight;
            final cells = TreemapLayout.build<_TreemapItem>(
              group.items,
              Rect.fromLTWH(0, headerHeight, width, contentHeight),
              (item) => item.value,
            );

            return Stack(
              children: [
                if (showHeader)
                  Positioned(
                    left: 0,
                    top: 0,
                    right: 0,
                    height: headerHeight,
                    child: ColoredBox(
                      color: AppTheme.surface,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppTheme.space8,
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            group.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                        ),
                      ),
                    ),
                  ),
                for (final cell in cells)
                  Positioned.fromRect(
                    rect: cell.rect,
                    child: switch (cell.item.holding) {
                      final Holding holding => _HeatmapTile(
                        holding: holding,
                        metric: metric,
                        onSelected: onHoldingSelected,
                      ),
                      null => _CashHeatmapTile(
                        currency: cell.item.cashCurrency!,
                      ),
                    },
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CashHeatmapTile extends StatelessWidget {
  const _CashHeatmapTile({required this.currency});

  final String currency;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surfaceHover,
        border: Border.all(color: AppTheme.borderStrong),
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(AppTheme.space4),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          'Cash $currency',
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
    );
  }
}

class _HeatmapTile extends StatelessWidget {
  const _HeatmapTile({
    required this.holding,
    required this.metric,
    required this.onSelected,
  });

  final Holding holding;
  final PortfolioHeatmapMetric metric;
  final ValueChanged<Holding>? onSelected;

  @override
  Widget build(BuildContext context) {
    final metricValue = metric.valueFor(holding);
    final metricNumber = metricValue != null && metricValue.isFinite
        ? metricValue
        : null;
    final textTheme = Theme.of(context).textTheme;
    final tone = heatmapToneForSignedValue(metricNumber ?? 0);
    final assetLabel = holding.asset.name.trim().isNotEmpty
        ? holding.asset.name.trim()
        : holding.asset.ticker;
    final percentText = metricNumber != null
        ? formatSignedPercent(metricNumber)
        : '-';
    final currentPriceText = formatCurrency(
      holding.latestPrice,
      currency: holding.asset.currency,
    );
    final holdingValueText = formatCompactCurrency(
      holding.marketValue,
      currency: holding.asset.currency,
    );

    return Semantics(
      button: onSelected != null,
      label:
          '$assetLabel, holding value $holdingValueText, current price $currentPriceText, ${metric.semanticLabelFor(percentText)}',
      child: Material(
        color: tone.fill,
        child: InkWell(
          onTap: onSelected == null ? null : () => onSelected!(holding),
          child: DecoratedBox(
            decoration: BoxDecoration(border: Border.all(color: tone.border)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppTheme.space8,
                AppTheme.space8,
                AppTheme.space4,
                AppTheme.space8,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final tiny =
                      constraints.maxWidth < 72 || constraints.maxHeight < 64;
                  final compact =
                      constraints.maxWidth < 124 || constraints.maxHeight < 92;
                  final percentStyle =
                      (compact ? textTheme.labelMedium : textTheme.bodyLarge)
                          ?.copyWith(color: tone.color);

                  if (tiny) {
                    return Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              assetLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleMedium,
                            ),
                            Text(percentText, maxLines: 1, style: percentStyle),
                          ],
                        ),
                      ),
                    );
                  }

                  if (compact) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                assetLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleMedium,
                              ),
                            ),
                            const SizedBox(width: AppTheme.space8),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  currentPriceText,
                                  maxLines: 1,
                                  textAlign: TextAlign.right,
                                  style: textTheme.bodySmall,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppTheme.space4),
                        Text(
                          percentText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: percentStyle,
                        ),
                        const Spacer(),
                        SizedBox(
                          width: double.infinity,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              holdingValueText,
                              style: textTheme.bodyMedium,
                            ),
                          ),
                        ),
                      ],
                    );
                  }

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              assetLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleMedium,
                            ),
                          ),
                          const SizedBox(width: AppTheme.space8),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Text(
                                currentPriceText,
                                maxLines: 1,
                                textAlign: TextAlign.right,
                                style: textTheme.bodyMedium?.copyWith(
                                  color: AppTheme.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppTheme.space4),
                      Text(
                        percentText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: percentStyle,
                      ),
                      const Spacer(),
                      SizedBox(
                        width: double.infinity,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            holdingValueText,
                            style: textTheme.titleMedium,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
