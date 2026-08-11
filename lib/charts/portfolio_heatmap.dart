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
    this.metric = PortfolioHeatmapMetric.dayChange,
    this.onHoldingSelected,
  });

  final List<Holding> holdings;
  final Map<String, double> exchangeRates;
  final PortfolioHeatmapMetric metric;
  final ValueChanged<Holding>? onHoldingSelected;

  @override
  Widget build(BuildContext context) {
    final items =
        [
            for (final holding in holdings)
              _TreemapItem(
                holding: holding,
                value: holding.marketValueInBase(exchangeRates),
              ),
          ].where((item) => item.value > 0).toList()
          ..sort((a, b) => b.value.compareTo(a.value));
    final groups = _SectorGroup.fromItems(items);

    return TreemapChart<_SectorGroup>(
      items: groups,
      valueOf: (group) => group.value,
      heightForWidth: (width) => width < 520 ? 420.0 : 380.0,
      itemBuilder: (context, group) => _SectorHeatmapGroup(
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
  const _TreemapItem({required this.holding, required this.value});

  final Holding holding;
  final double value;
}

class _SectorGroup {
  const _SectorGroup({
    required this.sector,
    required this.items,
    required this.value,
  });

  final String sector;
  final List<_TreemapItem> items;
  final double value;

  static List<_SectorGroup> fromItems(List<_TreemapItem> items) {
    final groupsBySector = <String, List<_TreemapItem>>{};
    for (final item in items) {
      final sector = item.holding.asset.sector.trim();
      final label = sector.isEmpty ? 'Other' : sector;
      groupsBySector.putIfAbsent(label, () => <_TreemapItem>[]).add(item);
    }

    final groups = [
      for (final entry in groupsBySector.entries)
        _SectorGroup(
          sector: entry.key,
          items: [...entry.value]..sort((a, b) => b.value.compareTo(a.value)),
          value: entry.value.fold<double>(0, (sum, item) => sum + item.value),
        ),
    ]..sort((a, b) => b.value.compareTo(a.value));
    return groups;
  }
}

class _SectorHeatmapGroup extends StatelessWidget {
  const _SectorHeatmapGroup({
    required this.group,
    required this.metric,
    required this.onHoldingSelected,
  });

  final _SectorGroup group;
  final PortfolioHeatmapMetric metric;
  final ValueChanged<Holding>? onHoldingSelected;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '${group.sector} sector',
      child: Container(
        foregroundDecoration: BoxDecoration(
          border: Border.all(
            color: AppTheme.borderStrong.withValues(alpha: 0.7),
          ),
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
                      color: AppTheme.surface.withValues(alpha: 0.94),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            group.sector,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppTheme.textMuted,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                for (final cell in cells)
                  Positioned.fromRect(
                    rect: cell.rect,
                    child: _HeatmapTile(
                      holding: cell.item.holding,
                      metric: metric,
                      onSelected: onHoldingSelected,
                    ),
                  ),
              ],
            );
          },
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
    final isPositive = metricNumber != null && metricNumber > 0;
    final isNegative = metricNumber != null && metricNumber < 0;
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
              padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final tiny =
                      constraints.maxWidth < 72 || constraints.maxHeight < 64;
                  final compact =
                      constraints.maxWidth < 124 || constraints.maxHeight < 92;
                  final percentStyle = TextStyle(
                    color: isPositive
                        ? AppTheme.positive
                        : isNegative
                        ? AppTheme.negative
                        : AppTheme.textMuted,
                    fontWeight: FontWeight.w800,
                  );
                  const detailStyle = TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  );
                  const priceStyle = TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  );
                  const valueStyle = TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  );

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
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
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
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  currentPriceText,
                                  maxLines: 1,
                                  textAlign: TextAlign.right,
                                  style: detailStyle,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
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
                            child: Text(holdingValueText),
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
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Text(
                                currentPriceText,
                                maxLines: 1,
                                textAlign: TextAlign.right,
                                style: priceStyle,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        percentText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: percentStyle.copyWith(fontSize: 20),
                      ),
                      const Spacer(),
                      SizedBox(
                        width: double.infinity,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(holdingValueText, style: valueStyle),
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
