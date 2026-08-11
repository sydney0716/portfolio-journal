import 'package:flutter/material.dart';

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
  });

  final InvestmentRepository repository;
  final VoidCallback? onRefreshAttempted;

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
    } catch (_) {
      // Market indicators are optional for older local stores.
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
          SnackBar(content: Text('Latest price refresh failed: $error')),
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
          return _DashboardErrorState(error: snapshot.error, onRetry: _retry);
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
                  ValuationFreshnessNotice(snapshot: data.snapshot),
                  if (hasValuationFreshnessProblem(data.snapshot))
                    SizedBox(height: layout.sectionGap),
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
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        textStyle: WidgetStateProperty.all(
          const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
      ),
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
        final content = compact
            ? _CompactMarketIndicatorGrid(indicators: indicators)
            : Row(
                children: [
                  for (var index = 0; index < indicators.length; index++) ...[
                    Expanded(
                      child: _MarketIndicatorItem(
                        indicator: indicators[index],
                        compact: false,
                      ),
                    ),
                    if (index < indicators.length - 1)
                      Container(
                        width: 1,
                        height: 34,
                        margin: const EdgeInsets.symmetric(horizontal: 10),
                        color: AppTheme.border.withValues(alpha: 0.8),
                      ),
                  ],
                ],
              );

        return DecoratedBox(
          key: const Key('market-indicator-strip'),
          decoration: BoxDecoration(
            color: AppTheme.surface.withValues(alpha: 0.74),
            border: Border.all(color: AppTheme.border),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: compact
                ? const EdgeInsets.all(12)
                : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: content,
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
        const spacing = 12.0;
        final width = (constraints.maxWidth - spacing) / 2;
        return Wrap(
          spacing: spacing,
          runSpacing: 12,
          children: [
            for (final indicator in indicators)
              SizedBox(
                width: width,
                child: _MarketIndicatorItem(
                  indicator: indicator,
                  compact: true,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _MarketIndicatorItem extends StatelessWidget {
  const _MarketIndicatorItem({required this.indicator, required this.compact});

  final MarketIndicator indicator;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final changeColor = indicator.dayChangePercent > 0
        ? AppTheme.positive
        : indicator.dayChangePercent < 0
        ? AppTheme.negative
        : AppTheme.textMuted;
    return Semantics(
      container: true,
      label:
          '${indicator.label}, ${_formatMarketIndicatorValue(indicator)}, ${_formatMarketIndicatorPercentChange(indicator)}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            indicator.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium,
          ),
          SizedBox(height: compact ? 4 : 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              _formatMarketIndicatorValue(indicator),
              style: TextStyle(
                fontSize: compact ? 18 : 15,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          SizedBox(height: compact ? 2 : 1),
          Text(
            _formatMarketIndicatorPercentChange(indicator),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: changeColor,
              fontSize: 12,
              fontWeight: FontWeight.w700,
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
    final changeColor = data.unrealizedGainLoss > 0
        ? AppTheme.positive
        : data.unrealizedGainLoss < 0
        ? AppTheme.negative
        : AppTheme.accent;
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
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                ),
                Text(
                  '${_formatSignedCurrency(data.snapshot.dayChangeValue)} (${formatSignedPercent(data.snapshot.dayChangePercent)}) Today',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: data.snapshot.dayChangeValue > 0
                        ? AppTheme.positive
                        : data.snapshot.dayChangeValue < 0
                        ? AppTheme.negative
                        : AppTheme.accent,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  '${_formatSignedCurrency(data.unrealizedGainLoss)} (${formatSignedPercent(data.snapshot.unrealizedGainLossPercent)}) Total Return',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: changeColor),
                ),
                const SizedBox(height: 12),
                _DashboardValueBreakdown(snapshot: data.snapshot),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Tooltip(
          message: isRefreshing
              ? 'Refreshing latest prices'
              : 'Refresh latest prices',
          child: IconButton(
            onPressed: isRefreshing ? null : onRefresh,
            icon: isRefreshing
                ? const SizedBox.square(
                    dimension: 18,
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
      spacing: 14,
      runSpacing: 8,
      children: [
        _DashboardSummaryPill(
          label: 'Invested',
          value: formatCurrency(snapshot.investedValue),
        ),
        _DashboardSummaryPill(
          label: 'Cash',
          value: formatCurrency(snapshot.cashBalance),
        ),
        _DashboardSummaryPill(
          label: 'Total',
          value: formatCurrency(snapshot.totalValue),
        ),
      ],
    );
  }
}

class _DashboardSummaryPill extends StatelessWidget {
  const _DashboardSummaryPill({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$label $value',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppTheme.surfaceAlt.withValues(alpha: 0.58),
          border: Border.all(color: AppTheme.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label, style: Theme.of(context).textTheme.labelMedium),
              const SizedBox(width: 8),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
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
          const SizedBox(width: 12),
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
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = AdaptiveLayout.of(context, width: constraints.maxWidth);
        return SingleChildScrollView(
          padding: layout.screenPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Loading portfolio',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 8),
              const Text(
                'Reading local portfolio records.',
                style: TextStyle(color: AppTheme.textMuted),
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

class _DashboardErrorState extends StatelessWidget {
  const _DashboardErrorState({required this.error, required this.onRetry});

  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = AdaptiveLayout.of(context, width: constraints.maxWidth);
        return Center(
          child: SingleChildScrollView(
            padding: layout.screenPadding,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: SectionPanel(
                title: 'Dashboard data could not be loaded',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.error_outline,
                          color: AppTheme.negative,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            error?.toString() ?? 'Unknown error',
                            style: const TextStyle(color: AppTheme.textMuted),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: layout.sectionGap),
                    FilledButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: AppTheme.textMuted),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  message,
                  style: const TextStyle(color: AppTheme.textMuted),
                ),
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
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            _SkeletonBox(width: 136, height: 14),
            SizedBox(height: 18),
            _SkeletonBox(width: 168, height: 24),
            SizedBox(height: 12),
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

String _formatSignedCurrency(double value) {
  if (value > 0) return '+${formatCurrency(value)}';
  return formatCurrency(value);
}

String _formatMarketIndicatorValue(MarketIndicator indicator) {
  if (indicator.type == MarketIndicatorType.exchangeRate) {
    return '₩${_formatNumber(indicator.value, decimals: 2)}';
  }
  return _formatNumber(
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
  return '$sign${_formatNumber(percent, decimals: _marketIndicatorDecimals(indicator))}%';
}

int _marketIndicatorDecimals(MarketIndicator indicator) {
  final id = indicator.id.toUpperCase();
  if (id == 'SPX' || id == 'SP500') return 1;
  if (id == 'KOSPI' || id == 'IXIC' || id == 'USD_KRW') return 2;
  if (indicator.type == MarketIndicatorType.exchangeRate) return 2;
  return 2;
}

String _formatNumber(double value, {required int decimals}) {
  final fixed = value.toStringAsFixed(decimals);
  final parts = fixed.split('.');
  final whole = parts.first;
  final buffer = StringBuffer();
  for (var index = 0; index < whole.length; index++) {
    final reverseIndex = whole.length - index;
    buffer.write(whole[index]);
    if (reverseIndex > 1 && reverseIndex % 3 == 1) {
      buffer.write(',');
    }
  }
  if (parts.length == 1 || decimals == 0) return buffer.toString();
  return '$buffer.${parts.last}';
}
