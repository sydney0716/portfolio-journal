import 'dart:io';
import 'package:flutter/material.dart';
import '../services/portfolio_server_client.dart';
import '../widgets/data_state_views.dart';

import '../charts/portfolio_heatmap.dart';
import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/formatters.dart';
import '../widgets/freshness_status.dart';
import '../widgets/section_panel.dart';
import 'asset_detail_screen.dart';
import 'indicator_detail_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.repository,
    this.onRefreshAttempted,
    this.onRefreshRequested,
    this.dataRevision = 0,
  });

  final InvestmentRepository repository;
  final VoidCallback? onRefreshAttempted;
  final VoidCallback? onRefreshRequested;
  final int dataRevision;

  @override
  State<DashboardScreen> createState() => DashboardScreenState();
}

class DashboardScreenState extends State<DashboardScreen> {
  late Future<_DashboardData> _future;
  var _heatmapMetric = PortfolioHeatmapMetric.dayChange;
  bool _refreshInFlight = false;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(DashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dataRevision != widget.dataRevision ||
        oldWidget.repository != widget.repository) {
      _future = _load();
    }
  }

  Future<_DashboardData> _load() async {
    final snapshot = await widget.repository.getSnapshot();
    final marketIndicators = await _loadMarketIndicators();
    return _DashboardData(
      snapshot: snapshot,
      marketIndicators: marketIndicators,
    );
  }

  Future<List<MarketIndicator>> _loadMarketIndicators() async {
    try {
      final indicators = await widget.repository.getMarketIndicators();
      if (indicators.isNotEmpty) return indicators;
    } on IOException {
      // Optional market indicators may be unavailable offline.
    } on PortfolioServerException {
      // An optional market lookup may fail while the ledger remains readable.
    }
    return const [];
  }

  Future<_DashboardData> _refreshAndLoad({required bool marketDataOnly}) async {
    try {
      final snapshot = marketDataOnly
          ? await widget.repository.refreshMarketData()
          : await widget.repository.refresh();
      final marketIndicators = await _loadMarketIndicators();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(refreshOutcomeMessage(snapshot.refreshOutcome)),
          ),
        );
      }
      return _DashboardData(
        snapshot: snapshot,
        marketIndicators: marketIndicators,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Latest price refresh failed. Try again when connected.',
            ),
          ),
        );
      }
      return await _load();
    } finally {
      _refreshInFlight = false;
      widget.onRefreshAttempted?.call();
    }
  }

  void refreshPrices({bool marketDataOnly = false}) {
    if (_refreshInFlight) return;
    setState(() {
      _refreshInFlight = true;
      _future = _refreshAndLoad(marketDataOnly: marketDataOnly);
    });
  }

  void _retry() {
    setState(() {
      _future = _load();
    });
  }

  void _openAsset(Holding holding) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => AssetDetailScreen(
          repository: widget.repository,
          asset: holding.asset,
        ),
      ),
    );
  }

  void _openIndicator(MarketIndicator indicator) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => IndicatorDetailScreen(
          repository: widget.repository,
          indicator: indicator,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_DashboardData>(
      future: _future,
      builder: (context, snapshot) {
        final isLoading = snapshot.connectionState == ConnectionState.waiting;
        if (snapshot.hasError && !snapshot.hasData) {
          return DataLoadErrorView(
            title: 'Dashboard data could not be loaded',
            error: snapshot.error,
            onRetry: _retry,
          );
        }
        if (!snapshot.hasData) return const _DashboardLoadingState();

        final data = snapshot.data!;
        return LayoutBuilder(
          builder: (context, constraints) {
            final layout = AdaptiveLayout.of(
              context,
              width: constraints.maxWidth,
            );
            return SingleChildScrollView(
              padding: layout.screenPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (data.marketIndicators.isNotEmpty) ...[
                    _MarketIndicatorStrip(
                      indicators: data.marketIndicators,
                      onSelected: _openIndicator,
                    ),
                    SizedBox(height: layout.sectionGap),
                  ],
                  _DashboardValueHeader(
                    data: data,
                    isRefreshing: isLoading,
                    onRefresh: widget.onRefreshRequested ?? refreshPrices,
                  ),
                  if (!data.hasHeatmapData) ...[
                    SizedBox(height: layout.sectionGap),
                    const _EmptyPortfolioState(),
                  ],
                  SizedBox(height: layout.sectionGap),
                  SectionPanel(
                    title: '',
                    actions: !data.hasHeatmapData
                        ? null
                        : [
                            _HeatmapMetricToggle(
                              value: _heatmapMetric,
                              onChanged: (value) {
                                setState(() => _heatmapMetric = value);
                              },
                            ),
                          ],
                    child: !data.hasHeatmapData
                        ? const _PanelEmptyState(
                            title: 'No positions to map',
                            message:
                                'Record buy transactions to compare position sizes.',
                          )
                        : PortfolioHeatmap(
                            holdings: data.snapshot.holdings,
                            cashBalances: data.snapshot.cashBalances,
                            exchangeRates: data.snapshot.exchangeRates,
                            metric: _heatmapMetric,
                            onHoldingSelected: _openAsset,
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _HeatmapMetricToggle extends StatelessWidget {
  const _HeatmapMetricToggle({required this.value, required this.onChanged});

  final PortfolioHeatmapMetric value;
  final ValueChanged<PortfolioHeatmapMetric> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<PortfolioHeatmapMetric>(
      showSelectedIcon: false,
      segments: [
        for (final metric in PortfolioHeatmapMetric.values)
          ButtonSegment<PortfolioHeatmapMetric>(
            value: metric,
            label: Text(metric.label),
          ),
      ],
      selected: {value},
      onSelectionChanged: (selected) => onChanged(selected.single),
    );
  }
}

class _MarketIndicatorStrip extends StatelessWidget {
  const _MarketIndicatorStrip({
    required this.indicators,
    required this.onSelected,
  });

  final List<MarketIndicator> indicators;
  final ValueChanged<MarketIndicator> onSelected;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = AdaptiveLayout.of(context, width: constraints.maxWidth);
        final compact = layout.isCompact;
        return Padding(
          key: const Key('market-indicator-strip'),
          padding: EdgeInsets.symmetric(
            vertical: compact ? AppTheme.space12 : AppTheme.space8,
          ),
          child: compact
              ? _CompactMarketIndicatorGrid(
                  indicators: indicators,
                  onSelected: onSelected,
                )
              : Row(
                  children: [
                    for (var index = 0; index < indicators.length; index++) ...[
                      Expanded(
                        child: _MarketIndicatorItem(
                          indicator: indicators[index],
                          onSelected: onSelected,
                        ),
                      ),
                      if (index < indicators.length - 1)
                        Container(
                          width: 1,
                          height: 34,
                          margin: const EdgeInsets.symmetric(
                            horizontal: AppTheme.space8,
                          ),
                          color: AppTheme.border,
                        ),
                    ],
                  ],
                ),
        );
      },
    );
  }
}

class _CompactMarketIndicatorGrid extends StatelessWidget {
  const _CompactMarketIndicatorGrid({
    required this.indicators,
    required this.onSelected,
  });

  final List<MarketIndicator> indicators;
  final ValueChanged<MarketIndicator> onSelected;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - AppTheme.space12) / 2;
        return Wrap(
          spacing: AppTheme.space12,
          runSpacing: AppTheme.space12,
          children: [
            for (final indicator in indicators)
              SizedBox(
                width: width,
                child: _MarketIndicatorItem(
                  indicator: indicator,
                  onSelected: onSelected,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _MarketIndicatorItem extends StatelessWidget {
  const _MarketIndicatorItem({
    required this.indicator,
    required this.onSelected,
  });

  final MarketIndicator indicator;
  final ValueChanged<MarketIndicator> onSelected;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      button: true,
      label:
          '${indicator.label}, ${formatMarketIndicatorValue(indicator, indicator.value)}, ${formatMarketIndicatorPercentChange(indicator)}',
      child: InkWell(
        key: Key('indicator-${indicator.id}'),
        onTap: () => onSelected(indicator),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    indicator.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelMedium,
                  ),
                ),
                if (!indicator.isFreshAt(DateTime.now()))
                  StaleMarker(
                    textKey: Key('indicator-freshness-${indicator.id}'),
                  ),
              ],
            ),
            const SizedBox(height: AppTheme.space4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                formatMarketIndicatorValue(indicator, indicator.value),
                style: textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: AppTheme.space4),
            Text(
              formatMarketIndicatorPercentChange(indicator),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.labelMedium?.copyWith(
                color: AppTheme.changeColor(indicator.dayChangePercent),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashboardValueHeader extends StatelessWidget {
  const _DashboardValueHeader({
    required this.data,
    required this.isRefreshing,
    required this.onRefresh,
  });

  final _DashboardData data;
  final bool isRefreshing;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Semantics(
            container: true,
            label:
                '${formatCurrency(data.snapshot.totalValue)}, ${formatSignedCurrency(data.unrealizedGainLoss)}',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        formatCurrency(data.snapshot.totalValue),
                        style: textTheme.headlineMedium,
                      ),
                      if (data.snapshot.hasStaleValuation) ...[
                        const SizedBox(width: AppTheme.space8),
                        const StaleMarker(key: Key('valuation-stale-marker')),
                      ],
                    ],
                  ),
                ),
                Text(
                  '${formatSignedCurrency(data.snapshot.dayChangeValue)} (${formatSignedPercent(data.snapshot.dayChangePercent)}) Today',
                  style: textTheme.bodyMedium?.copyWith(
                    color: AppTheme.changeColor(data.snapshot.dayChangeValue),
                  ),
                ),
                Text(
                  '${formatSignedCurrency(data.unrealizedGainLoss)} (${formatSignedPercent(data.snapshot.unrealizedGainLossPercent)}) Total Return',
                  style: textTheme.bodySmall?.copyWith(
                    color: AppTheme.changeColor(data.unrealizedGainLoss),
                  ),
                ),
                const SizedBox(height: AppTheme.space12),
                _DashboardValueBreakdown(snapshot: data.snapshot),
              ],
            ),
          ),
        ),
        const SizedBox(width: AppTheme.space8),
        Tooltip(
          message: isRefreshing
              ? 'Refreshing latest prices'
              : 'Refresh latest prices',
          child: IconButton(
            onPressed: isRefreshing ? null : onRefresh,
            icon: isRefreshing
                ? SizedBox.square(
                    dimension: IconTheme.of(context).size ?? AppTheme.space24,
                    child: const Center(
                      child: SizedBox.square(
                        dimension: AppTheme.space16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                : const Icon(Icons.refresh),
            visualDensity: VisualDensity.compact,
            style: IconButton.styleFrom(
              minimumSize: const Size(36, 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ),
      ],
    );
  }
}

class _DashboardValueBreakdown extends StatelessWidget {
  const _DashboardValueBreakdown({required this.snapshot});

  final PortfolioSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppTheme.space24,
      runSpacing: AppTheme.space8,
      children: [
        _DashboardSummaryPair(
          label: 'Holdings',
          value: formatCurrency(snapshot.investedValue),
        ),
        _DashboardSummaryPair(
          label: 'Cash',
          value: formatCurrency(snapshot.cashBalance),
        ),
      ],
    );
  }
}

class _DashboardSummaryPair extends StatelessWidget {
  const _DashboardSummaryPair({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      label: '$label $value',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: textTheme.labelMedium),
          const SizedBox(width: AppTheme.space8),
          Text(value, style: textTheme.titleSmall),
        ],
      ),
    );
  }
}

class _EmptyPortfolioState extends StatelessWidget {
  const _EmptyPortfolioState();

  @override
  Widget build(BuildContext context) {
    return SectionPanel(
      title: 'No portfolio data yet',
      child: Text(
        'Record buy transactions to populate the dashboard.',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    );
  }
}

class _DashboardLoadingState extends StatelessWidget {
  const _DashboardLoadingState();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = AdaptiveLayout.of(context, width: constraints.maxWidth);
        return SingleChildScrollView(
          padding: layout.screenPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Loading portfolio', style: textTheme.titleLarge),
              SizedBox(height: layout.sectionGap),
              const LinearProgressIndicator(),
              SizedBox(height: layout.sectionGap),
              LayoutBuilder(
                builder: (context, constraints) {
                  final nestedLayout = AdaptiveLayout.of(
                    context,
                    width: constraints.maxWidth,
                  );
                  final columns = nestedLayout.isDesktop
                      ? 4
                      : nestedLayout.isWide
                      ? 2
                      : 1;
                  final spacing = nestedLayout.sectionGap;
                  final width =
                      (constraints.maxWidth - spacing * (columns - 1)) /
                      columns;
                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: [
                      for (var index = 0; index < 4; index++)
                        SizedBox(
                          width: width,
                          height: 132,
                          child: const _MetricSkeleton(),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PanelEmptyState extends StatelessWidget {
  const _PanelEmptyState({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTheme.space8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: textTheme.titleMedium),
          const SizedBox(height: AppTheme.space4),
          Text(message, style: textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _MetricSkeleton extends StatelessWidget {
  const _MetricSkeleton();

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            _SkeletonBox(width: 136, height: 14),
            SizedBox(height: AppTheme.space16),
            _SkeletonBox(width: 168, height: 24),
            SizedBox(height: AppTheme.space12),
            _SkeletonBox(width: 112, height: 12),
          ],
        ),
      ),
    );
  }
}

class _SkeletonBox extends StatelessWidget {
  const _SkeletonBox({required this.width, required this.height});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(width: width, height: height, color: AppTheme.surfaceAlt);
  }
}

class _DashboardData {
  const _DashboardData({
    required this.snapshot,
    required this.marketIndicators,
  });

  final PortfolioSnapshot snapshot;
  final List<MarketIndicator> marketIndicators;

  double get unrealizedGainLoss => snapshot.unrealizedGainLoss;

  bool get hasHeatmapData =>
      snapshot.holdings.isNotEmpty ||
      snapshot.cashBalances.values.any((balance) => balance != 0);
}
