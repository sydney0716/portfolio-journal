import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../services/price_history_session.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/formatters.dart';
import '../widgets/chart_detail_app_bar.dart';
import '../widgets/freshness_status.dart';
import '../widgets/price_history_panel.dart';

class IndicatorDetailScreen extends StatelessWidget {
  const IndicatorDetailScreen({
    super.key,
    required this.repository,
    required this.indicator,
  });

  static const routeName = 'indicator_detail';

  static MaterialPageRoute<void> route({
    required InvestmentRepository repository,
    required MarketIndicator indicator,
  }) => MaterialPageRoute<void>(
    settings: const RouteSettings(name: routeName),
    builder: (context) =>
        IndicatorDetailScreen(repository: repository, indicator: indicator),
  );

  final InvestmentRepository repository;
  final MarketIndicator indicator;

  @override
  Widget build(BuildContext context) {
    final session = PriceHistorySession.of(repository);
    return PriceHistoryPanel(
      key: ValueKey((repository, indicator.id)),
      ticker: indicator.id,
      session: session,
      isIndicator: true,
      formatPrice: (value) => formatMarketIndicatorValue(indicator, value),
      loadHistory: (range) =>
          repository.fetchIndicatorHistory(indicator, range: range),
      buildSummary: (candles) =>
          _RangeSummary(indicator: indicator, candles: candles),
      showStatusDetails: false,
      builder: (buildChart, _, range, onRangeChanged) => Scaffold(
        appBar: ChartDetailAppBar(
          context: context,
          title: onRangeChanged == null
              ? Text(
                  indicator.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                )
              : _IndicatorTitle(indicator: indicator),
          session: session,
          range: range,
          onRangeChanged: onRangeChanged,
        ),
        body: LayoutBuilder(
          builder: (context, constraints) {
            final layout = AdaptiveLayout.of(
              context,
              width: constraints.maxWidth,
            );
            return SingleChildScrollView(
              padding: layout.screenPadding.copyWith(top: 0),
              child: buildChart(
                pricePaneHeight: constraints.maxWidth >= 900
                    ? constraints.maxHeight - 80 - layout.sectionGap
                    : null,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The toolbar's name, value and day change.
class _IndicatorTitle extends StatelessWidget {
  const _IndicatorTitle({required this.indicator});

  final MarketIndicator indicator;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final percent = indicator.dayChangePercent;
    final color = AppTheme.changeColor(percent);
    final change = percent <= -1
        ? null
        : indicator.value - indicator.value / (1 + percent);
    return Semantics(
      header: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Flexible(
            child: Text(
              indicator.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.titleMedium,
            ),
          ),
          const SizedBox(width: AppTheme.space12),
          Flexible(
            flex: 2,
            child: Tooltip(
              message: change == null
                  ? ''
                  : '${change > 0 ? '+' : ''}${formatMarketIndicatorValue(indicator, change)}',
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: formatMarketIndicatorValue(
                        indicator,
                        indicator.value,
                      ),
                      style: textTheme.titleMedium?.copyWith(color: color),
                    ),
                    TextSpan(
                      text:
                          '  ${formatMarketIndicatorPercentChange(indicator)}',
                      style: textTheme.bodyMedium?.copyWith(color: color),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          if (!indicator.isFreshAt(DateTime.now())) ...[
            const SizedBox(width: AppTheme.space8),
            const StaleMarker(textKey: Key('indicator-detail-freshness')),
          ],
        ],
      ),
    );
  }
}

class _RangeSummary extends StatelessWidget {
  const _RangeSummary({required this.indicator, required this.candles});

  final MarketIndicator indicator;
  final List<AssetPriceCandle> candles;

  @override
  Widget build(BuildContext context) {
    var high = candles.first.high;
    var low = candles.first.low;
    for (final candle in candles.skip(1)) {
      high = math.max(high, candle.high);
      low = math.min(low, candle.low);
    }
    final firstClose = candles.first.close;
    final rangeReturn = (candles.last.close - firstClose) / firstClose;
    final textTheme = Theme.of(context).textTheme;

    return Wrap(
      spacing: AppTheme.space24,
      runSpacing: AppTheme.space12,
      children: [
        for (final (label, value, color) in [
          ('High', formatMarketIndicatorValue(indicator, high), null),
          ('Low', formatMarketIndicatorValue(indicator, low), null),
          (
            'Return',
            formatSignedPercent(rangeReturn),
            AppTheme.changeColor(rangeReturn),
          ),
        ])
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: textTheme.labelMedium),
              const SizedBox(height: AppTheme.space4),
              Text(value, style: textTheme.titleMedium?.copyWith(color: color)),
            ],
          ),
      ],
    );
  }
}
