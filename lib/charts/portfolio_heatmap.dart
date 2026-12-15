import 'dart:math' as math;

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
    final holdingItems =
        [
            for (final holding in holdings)
              if (holding.asset.type != AssetType.cash)
                _TreemapItem(holding, holding.marketValueInBase(exchangeRates)),
          ].where((item) => item.value > 0).toList()
          ..sort((a, b) => b.value.compareTo(a.value));
    final holdingsBySector = <String, List<_TreemapItem>>{};
    for (final item in holdingItems) {
      final asset = item.holding.asset;
      final label = switch (asset) {
        Asset(type: AssetType.etf) => 'ETF',
        Asset(:final sector) when sector.trim().isNotEmpty => sector.trim(),
        _ => 'Other',
      };
      holdingsBySector.putIfAbsent(label, () => []).add(item);
    }
    final groups = [
      for (final entry in holdingsBySector.entries)
        _HeatmapGroup(entry.key, entry.value),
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
  const _TreemapItem(this.holding, this.value);

  final Holding holding;
  final double value;
}

class _HeatmapGroup {
  _HeatmapGroup(this.label, this.items)
    : value = items.fold<double>(0, (sum, item) => sum + item.value);

  final String label;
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
      label: '${group.label} sector',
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
            child: ExcludeSemantics(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final height = constraints.maxHeight;
                  final horizontal = math.min(AppTheme.space8, width / 10);
                  final vertical = math.min(AppTheme.space8, height / 10);
                  final compact = width < 124 || height < 92;
                  return Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: horizontal,
                      vertical: vertical,
                    ),
                    child: _buildLabels(
                      context,
                      width: width - 2 * horizontal,
                      height: height - 2 * vertical,
                      name: assetLabel,
                      percent: percentText,
                      price: currentPriceText,
                      value: holdingValueText,
                      nameStyle: textTheme.titleMedium!,
                      percentStyle:
                          (compact
                                  ? textTheme.labelMedium!
                                  : textTheme.bodyLarge!)
                              .copyWith(color: tone.color),
                      priceStyle:
                          (compact
                                  ? textTheme.bodySmall!
                                  : textTheme.bodyMedium!)
                              .copyWith(color: AppTheme.textMuted),
                      valueStyle: compact
                          ? textTheme.bodyMedium!
                          : textTheme.titleMedium!,
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLabels(
    BuildContext context, {
    required double width,
    required double height,
    required String name,
    required String percent,
    required String price,
    required String value,
    required TextStyle nameStyle,
    required TextStyle percentStyle,
    required TextStyle priceStyle,
    required TextStyle valueStyle,
  }) {
    const gap = AppTheme.space4;
    const minFontSize = 9.0;
    final defaultStyle = DefaultTextStyle.of(context).style;
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
    );

    Size measure(String label, TextStyle style, {int lines = 1}) {
      painter
        ..text = TextSpan(text: label, style: defaultStyle.merge(style))
        ..maxLines = lines
        ..layout(maxWidth: lines == 1 ? double.infinity : width);
      return painter.size;
    }

    final percentSize = measure(percent, percentStyle);
    final priceSize = measure(price, priceStyle);
    final valueSize = measure(value, valueStyle);
    final rowHeight = math.max(percentSize.height, priceSize.height);
    final detailHeights = [
      0.0,
      gap + percentSize.height,
      gap + rowHeight,
      gap + rowHeight + gap + valueSize.height,
    ];
    final maxDetails = percentSize.width > width
        ? 0
        : percentSize.width + gap + priceSize.width > width
        ? 1
        : valueSize.width > width
        ? 2
        : 3;

    var details = -1;
    var nameSize = minFontSize;
    var nameLines = 2;
    var nameHeight = height;
    for (
      var size = math.max(minFontSize, nameStyle.fontSize ?? 14);
      ;
      size = math.max(minFontSize, size - 1)
    ) {
      final measured = measure(
        name,
        nameStyle.copyWith(fontSize: size),
        lines: 2,
      );
      if (!painter.didExceedMaxLines &&
          painter.computeLineMetrics().every((line) => line.width <= width)) {
        for (var count = maxDetails; count > details; count--) {
          if (measured.height + detailHeights[count] <= height) {
            details = count;
            nameSize = size;
            nameHeight = measured.height;
            break;
          }
        }
      }
      if (details == maxDetails || size <= minFontSize) break;
    }

    if (details < 0) {
      measure(name, nameStyle.copyWith(fontSize: minFontSize), lines: 2);
      if (painter.height > height) nameLines = 1;
    }
    painter.dispose();

    return ClipRect(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: nameHeight,
            child: Text(
              name,
              maxLines: nameLines,
              overflow: TextOverflow.ellipsis,
              style: nameStyle.copyWith(fontSize: nameSize),
            ),
          ),
          if (details >= 1) ...[
            const SizedBox(height: gap),
            Row(
              children: [
                Text(percent, maxLines: 1, style: percentStyle),
                if (details >= 2) ...[
                  const SizedBox(width: gap),
                  Text(price, maxLines: 1, style: priceStyle),
                ],
              ],
            ),
          ],
          if (details == 3) ...[
            const Spacer(),
            Padding(
              padding: const EdgeInsets.only(top: gap),
              child: Text(value, maxLines: 1, style: valueStyle),
            ),
          ],
        ],
      ),
    );
  }
}
