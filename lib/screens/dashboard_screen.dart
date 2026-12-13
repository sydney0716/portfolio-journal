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

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.repository,
    this.onRefreshAttempted,
    this.dataRevision = 0,
  });

  final InvestmentRepository repository;
  final VoidCallback? onRefreshAttempted;
  final int dataRevision;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late Future<_DashboardData> _future;
  var _heatmapMetric = PortfolioHeatmapMetric.dayChange;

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

  Future<_DashboardData> _refreshAndLoad() async {
    try {
      final snapshot = await widget.repository.refresh();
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
      return _load();
    } finally {
      widget.onRefreshAttempted?.call();
    }
  }

  void _refresh() {
    setState(() {
      _future = _refreshAndLoad();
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
                  if (isLoading) ...[
                    const LinearProgressIndicator(),
                    SizedBox(height: layout.sectionGap),
                  ],
                  if (data.marketIndicators.isNotEmpty) ...[
                    _MarketIndicatorStrip(indicators: data.marketIndicators),
                    SizedBox(height: layout.sectionGap),
                  ],
                  _DashboardValueHeader(
                    data: data,
                    isRefreshing: isLoading,
                    onRefresh: _refresh,
                  ),
                  if (data.isPortfolioEmpty) ...[
                    SizedBox(height: layout.sectionGap),
                    const _EmptyPortfolioState(),
                  ],
                  SizedBox(height: layout.sectionGap),
                  SectionPanel(
                    title: '',
                    actions: data.snapshot.holdings.isEmpty
                        ? null
                        : [
                            _HeatmapMetricToggle(
                              value: _heatmapMetric,
                              onChanged: (value) {
                                setState(() => _heatmapMetric = value);
                              },
                            ),
                          ],
                    child: data.snapshot.holdings.isEmpty
                        ? const _PanelEmptyState(
                            icon: Icons.grid_view_outlined,
                            title: 'No positions to map',
                            message:
                                'Record buy transactions to compare position sizes.',
                          )
                        : PortfolioHeatmap(
                            holdings: data.snapshot.holdings,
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
  const _MarketIndicatorStrip({required this.indicators});

  final List<MarketIndicator> indicators;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = AdaptiveLayout.of(context, width: constraints.maxWidth);
        final compact = layout.isCompact;
        return Padding(
          key: const Key('market-indicator-strip'),
          padding: compact
              ? const EdgeInsets.all(AppTheme.space12)
              : const EdgeInsets.symmetric(
                  horizontal: AppTheme.space12,
                  vertical: AppTheme.space8,
                ),
          child: compact
              ? _CompactMarketIndicatorGrid(indicators: indicators)
              : Row(
                  children: [
                    for (var index = 0; index < indicators.length; index++) ...[
                      Expanded(
                        child: _MarketIndicatorItem(
                          indicator: indicators[index],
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
  const _CompactMarketIndicatorGrid({required this.indicators});

  final List<MarketIndicator> indicators;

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
                child: _MarketIndicatorItem(indicator: indicator),
              ),
          ],
        );
      },
    );
  }
}

class _MarketIndicatorItem extends StatelessWidget {
  const _MarketIndicatorItem({required this.indicator});

  final MarketIndicator indicator;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      label:
          '${indicator.label}, ${_formatMarketIndicatorValue(indicator)}, ${_formatMarketIndicatorPercentChange(indicator)}',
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
              if (!DataFreshness(
                asOf: indicator.asOf,
                status: indicator.status,
              ).isFreshAt(DateTime.now()))
                Text(
                  'Stale',
                  key: Key('indicator-freshness-${indicator.id}'),
                  style: textTheme.labelSmall?.copyWith(color: AppTheme.amber),
                ),
            ],
          ),
          const SizedBox(height: AppTheme.space4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              _formatMarketIndicatorValue(indicator),
              style: textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: AppTheme.space4),
          Text(
            _formatMarketIndicatorPercentChange(indicator),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.labelMedium?.copyWith(
              color: _changeColor(indicator.dayChangePercent),
            ),
          ),
        ],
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
                '${formatCurrency(data.snapshot.totalValue)}, ${_formatSignedCurrency(data.unrealizedGainLoss)}',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    formatCurrency(data.snapshot.totalValue),
                    style: textTheme.headlineMedium,
                  ),
                ),
                Text(
                  '${_formatSignedCurrency(data.snapshot.dayChangeValue)} (${formatSignedPercent(data.snapshot.dayChangePercent)}) Today',
                  style: textTheme.bodyMedium?.copyWith(
                    color: _changeColor(data.snapshot.dayChangeValue),
                  ),
                ),
                Text(
                  '${_formatSignedCurrency(data.unrealizedGainLoss)} (${formatSignedPercent(data.snapshot.unrealizedGainLossPercent)}) Total Return',
                  style: textTheme.bodySmall?.copyWith(
                    color: _changeColor(data.unrealizedGainLoss),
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
                ? const SizedBox.square(
                    dimension: AppTheme.space16,
                    child: CircularProgressIndicator(strokeWidth: 2),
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
          label: 'Invested',
          value: formatCurrency(snapshot.investedValue),
        ),
        _DashboardSummaryPair(
          label: 'Cash',
          value: formatCurrency(snapshot.cashBalance),
        ),
        _DashboardSummaryPair(
          label: 'Total',
          value: formatCurrency(snapshot.totalValue),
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
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.inventory_2_outlined, color: AppTheme.textMuted),
          const SizedBox(width: AppTheme.space12),
          Expanded(
            child: Text(
              'Record buy transactions to populate the dashboard.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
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
              const SizedBox(height: AppTheme.space8),
              Text(
                'Reading local portfolio records.',
                style: textTheme.bodySmall,
              ),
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
  const _PanelEmptyState({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTheme.space8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: AppTheme.textMuted),
          const SizedBox(width: AppTheme.space12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: textTheme.titleMedium),
                const SizedBox(height: AppTheme.space4),
                Text(message, style: textTheme.bodySmall),
              ],
            ),
          ),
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

  bool get isPortfolioEmpty {
    return snapshot.holdings.isEmpty && snapshot.cashBalance <= 0;
  }
}

Color _changeColor(double change) {
  if (change > 0) return AppTheme.positive;
  if (change < 0) return AppTheme.negative;
  return AppTheme.textMuted;
}

String _formatSignedCurrency(double value) {
  if (value > 0) return '+${formatCurrency(value)}';
  return formatCurrency(value);
}

String _formatMarketIndicatorValue(MarketIndicator indicator) {
  if (indicator.type == MarketIndicatorType.exchangeRate) {
    return '₩${formatNumber(indicator.value, decimals: 2)}';
  }
  return formatNumber(
    indicator.value,
    decimals: _marketIndicatorDecimals(indicator),
  );
}

String _formatMarketIndicatorPercentChange(MarketIndicator indicator) {
  final value = indicator.dayChangePercent;
  if (!value.isFinite) return '-';
  final sign = value > 0
      ? '+'
      : value < 0
      ? '-'
      : '';
  final percent = value.abs() * 100;
  return '$sign${formatNumber(percent, decimals: _marketIndicatorDecimals(indicator))}%';
}

int _marketIndicatorDecimals(MarketIndicator indicator) {
  return {'SPX', 'SP500'}.contains(indicator.id.toUpperCase()) ? 1 : 2;
}
