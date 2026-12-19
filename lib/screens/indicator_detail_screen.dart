import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../services/price_history_session.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/formatters.dart';
import '../widgets/freshness_status.dart';
import '../widgets/price_history_panel.dart';

class IndicatorDetailScreen extends StatelessWidget {
  const IndicatorDetailScreen({
    super.key,
    required this.repository,
    required this.indicator,
  });

  final InvestmentRepository repository;
  final MarketIndicator indicator;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          indicator.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final layout = AdaptiveLayout.of(
            context,
            width: constraints.maxWidth,
          );
          return SingleChildScrollView(
            padding: layout.screenPadding,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PriceHistoryPanel(
                      key: ValueKey((repository, indicator.id)),
                      ticker: indicator.id,
                      session: PriceHistorySession.of(repository),
                      isIndicator: true,
                      formatPrice: (value) =>
                          formatMarketIndicatorValue(indicator, value),
                      loadHistory: (range) => repository.fetchIndicatorHistory(
                        indicator,
                        range: range,
                      ),
                      buildTitle: (_) => _IndicatorTitle(indicator: indicator),
                      buildSummary: (candles) =>
                          _RangeSummary(indicator: indicator, candles: candles),
                      showStatusDetails: false,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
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
    final color = AppTheme.changeColor(indicator.dayChangePercent);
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
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: AppTheme.space12),
          Flexible(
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
                    text: '  ${formatMarketIndicatorPercentChange(indicator)}',
                    style: textTheme.bodyMedium?.copyWith(color: color),
                  ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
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
