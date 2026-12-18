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
import '../widgets/section_panel.dart';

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
    final textTheme = Theme.of(context).textTheme;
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
                    Wrap(
                      spacing: AppTheme.space8,
                      runSpacing: AppTheme.space4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(indicator.label, style: textTheme.titleMedium),
                        if (!indicator.isFreshAt(DateTime.now()))
                          const StaleMarker(
                            textKey: Key('indicator-detail-freshness'),
                          ),
                      ],
                    ),
                    const SizedBox(height: AppTheme.space4),
                    Text(
                      formatMarketIndicatorValue(indicator, indicator.value),
                      style: textTheme.headlineMedium,
                    ),
                    const SizedBox(height: AppTheme.space4),
                    Text(
                      formatMarketIndicatorPercentChange(indicator),
                      style: textTheme.titleMedium?.copyWith(
                        color: AppTheme.changeColor(indicator.dayChangePercent),
                      ),
                    ),
                    SizedBox(height: layout.sectionGap),
                    SectionPanel(
                      title: 'Price history',
                      child: PriceHistoryPanel(
                        key: ValueKey((repository, indicator.id)),
                        ticker: indicator.id,
                        session: PriceHistorySession.of(repository),
                        isIndicator: true,
                        formatPrice: (value) =>
                            formatMarketIndicatorValue(indicator, value),
                        loadHistory: (range) => repository
                            .fetchIndicatorHistory(indicator, range: range),
                        buildSummary: (candles) => _RangeSummary(
                          indicator: indicator,
                          candles: candles,
                        ),
                        showStatusDetails: false,
                      ),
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
