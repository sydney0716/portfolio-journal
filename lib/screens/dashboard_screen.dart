import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../accounting/performance_history.dart';
import '../charts/allocation_pie.dart';
import '../charts/asset_trend_chart.dart';
import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../services/portfolio_server_client.dart';
import '../theme/app_theme.dart';
import '../services/price_history_session.dart';
import '../utils/adaptive_layout.dart';
import '../utils/formatters.dart';
import '../widgets/data_state_views.dart';
import '../widgets/freshness_status.dart';
import '../widgets/section_panel.dart';
import 'asset_detail_screen.dart';
import 'indicator_detail_screen.dart';
import 'portfolio_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.repository,
    this.onRefreshAttempted,
    this.holdingsCurrencyMode = HoldingsCurrencyMode.native,
    this.dataRevision = 0,
  });

  final InvestmentRepository repository;
  final VoidCallback? onRefreshAttempted;
  final HoldingsCurrencyMode holdingsCurrencyMode;
  final int dataRevision;

  @override
  State<DashboardScreen> createState() => DashboardScreenState();
}

class DashboardScreenState extends State<DashboardScreen> {
  late Future<_DashboardData> _future;
  bool _refreshInFlight = false;
  Timer? _historyDayTimer;

  @override
  void initState() {
    super.initState();
    _future = _load();
    _scheduleHistoryDay();
  }

  void _scheduleHistoryDay() {
    final now = DateTime.now();
    _historyDayTimer = Timer(nextKoreanMidnight(now).difference(now), () {
      if (!mounted) return;
      if (!_refreshInFlight) _retry();
      _scheduleHistoryDay();
    });
  }

  @override
  void dispose() {
    _historyDayTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(DashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.repository, widget.repository)) {
      _future = _load();
    } else if (oldWidget.dataRevision != widget.dataRevision) {
      _future = _load(waitForHistory: true);
    }
  }

  Future<_DashboardData> _load({bool waitForHistory = false}) async {
    final repository = widget.repository;
    final data = await _withHistory(repository, await repository.getSnapshot());
    // Keep the section height while restoring an existing scroll position.
    if (waitForHistory) {
      final history = await data.history.onError((_, _) => null);
      data.history = SynchronousFuture(history);
    }
    return data;
  }

  Future<_DashboardData> _withHistory(
    InvestmentRepository repository,
    PortfolioSnapshot snapshot,
  ) async {
    final history = _loadHistory(repository, snapshot);
    return _DashboardData(
      snapshot: snapshot,
      marketIndicators: await _loadMarketIndicators(repository),
      history: history,
      hasTransactions:
          snapshot.holdings.isEmpty &&
          snapshot.cashBalances.values.every((balance) => balance == 0) &&
          await _hasTransactions(repository),
    );
  }

  Future<bool> _hasTransactions(InvestmentRepository repository) async {
    try {
      return (await repository.getTransactions()).isNotEmpty;
    } on Exception {
      return false;
    }
  }

  Future<PerformanceHistory?> _loadHistory(
    InvestmentRepository repository,
    PortfolioSnapshot snapshot, {
    bool retry = false,
  }) async {
    if (repository.storageStatus.isReadOnlyCache) return null;
    try {
      return await repository.getPerformanceHistory(
        snapshot,
        now: DateTime.now(),
        retry: retry,
      );
    } on Exception {
      return null;
    }
  }

  Future<void> _retryHistory(_DashboardData data) async {
    final repository = widget.repository;
    if (repository.storageStatus.isReadOnlyCache) {
      try {
        if (await repository.reconnect() &&
            mounted &&
            widget.repository == repository) {
          _retry();
        }
      } on Exception {
        // Leave the chart error visible when reconnection fails.
      }
      return;
    }
    setState(() {
      data.history = _loadHistory(repository, data.snapshot, retry: true);
    });
  }

  Future<List<MarketIndicator>> _loadMarketIndicators(
    InvestmentRepository repository,
  ) async {
    try {
      final indicators = await repository.getMarketIndicators();
      if (indicators.isNotEmpty) return indicators;
    } on IOException {
      // Optional market indicators may be unavailable offline.
    } on PortfolioServerException {
      // An optional market lookup may fail while the ledger remains readable.
    }
    return const [];
  }

  Future<_DashboardData> _refreshAndLoad({required bool marketDataOnly}) async {
    final repository = widget.repository;
    try {
      final snapshot = marketDataOnly
          ? await repository.refreshMarketData()
          : await repository.refresh();
      PriceHistorySession.of(repository).marketDataRefreshed(snapshot);
      return await _withHistory(repository, snapshot);
    } catch (_) {
      return await _load();
    } finally {
      _refreshInFlight = false;
      if (mounted) widget.onRefreshAttempted?.call();
    }
  }

  Future<void> refreshPrices({bool marketDataOnly = false}) async {
    if (_refreshInFlight) return;
    setState(() {
      _refreshInFlight = true;
      _future = _refreshAndLoad(marketDataOnly: marketDataOnly);
    });
    try {
      await _future;
    } catch (_) {
      // The FutureBuilder displays load errors.
    }
  }

  void _retry({bool waitForHistory = false}) {
    setState(() {
      _future = _load(waitForHistory: waitForHistory);
    });
  }

  Future<void> _openAsset(Holding holding) async {
    final repository = widget.repository;
    await Navigator.of(context).push(
      AssetDetailScreen.route(repository: repository, asset: holding.asset),
    );
    if (mounted && identical(repository, widget.repository)) {
      _retry(waitForHistory: true);
    }
  }

  void _openIndicator(MarketIndicator indicator) {
    Navigator.of(context).push(
      IndicatorDetailScreen.route(
        repository: widget.repository,
        indicator: indicator,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_DashboardData>(
      key: ObjectKey(widget.repository),
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError && !snapshot.hasData) {
          return DataLoadErrorView(
            title: 'Dashboard data could not be loaded',
            error: snapshot.error,
            onRetry: _retry,
          );
        }
        if (!snapshot.hasData) return const _DashboardLoadingState();

        final data = snapshot.data!;
        return FutureBuilder<PerformanceHistory?>(
          future: data.history,
          builder: (context, historyState) {
            final loading =
                historyState.connectionState != ConnectionState.done;
            // FutureBuilder keeps the previous result while a new future runs.
            final history = widget.repository.storageStatus.isReadOnlyCache
                ? null
                : historyState.data;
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
                      _DashboardValueHeader(data: data, history: history),
                      SizedBox(height: layout.sectionGap),
                      if (data.hasPortfolioData ||
                          data.hasTransactions ||
                          history != null) ...[
                        SectionPanel(
                          title: 'Asset trend',
                          child: history != null
                              ? AssetTrendChart(history: history)
                              : loading
                              ? const LinearProgressIndicator()
                              : Wrap(
                                  spacing: AppTheme.space8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    const Text('History unavailable'),
                                    TextButton(
                                      onPressed: () => _retryHistory(data),
                                      child: const Text('Retry'),
                                    ),
                                  ],
                                ),
                        ),
                        SizedBox(height: layout.sectionGap),
                      ],
                      if (data.hasPortfolioData)
                        _DashboardAllocation(
                          snapshot: data.snapshot,
                          currencyMode: widget.holdingsCurrencyMode,
                          onHoldingSelected: _openAsset,
                        )
                      else
                        const _EmptyPortfolioState(),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

class _DashboardAllocation extends StatelessWidget {
  const _DashboardAllocation({
    required this.snapshot,
    required this.currencyMode,
    required this.onHoldingSelected,
  });

  final PortfolioSnapshot snapshot;
  final HoldingsCurrencyMode currencyMode;
  final ValueChanged<Holding> onHoldingSelected;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final sideBySide = constraints.maxWidth >= 840;
        // Keep both children in the same order so table sorting survives resize.
        return Flex(
          direction: sideBySide ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppTheme.space24,
          children: [
            SizedBox(
              width: sideBySide ? 260 : constraints.maxWidth,
              child: AllocationPie(snapshot: snapshot),
            ),
            Flexible(
              flex: sideBySide ? 1 : 0,
              child: HoldingsTable.dashboard(
                snapshot: snapshot,
                currencyMode: currencyMode,
                onHoldingSelected: onHoldingSelected,
              ),
            ),
          ],
        );
      },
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
  const _DashboardValueHeader({required this.data, required this.history});

  final _DashboardData data;
  final PerformanceHistory? history;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      label:
          '${formatCurrency(data.snapshot.totalValue)}, ${formatSignedCurrency(data.snapshot.totalReturn)}',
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
          Wrap(
            spacing: AppTheme.space16,
            runSpacing: AppTheme.space4,
            children: [
              _ReturnMetric(
                label: 'Today',
                amount: history?.today.amount ?? data.snapshot.dayChangeValue,
                rate: history?.today.rate ?? data.snapshot.dayChangePercent,
              ),
              if (history case final history?)
                _ReturnMetric(
                  label: 'This month',
                  amount: history.thisMonth.amount,
                  rate: history.thisMonth.rate,
                ),
              _ReturnMetric(
                label: 'Total return',
                amount: data.snapshot.totalReturn,
                rate: history?.totalRate,
              ),
            ],
          ),
          const SizedBox(height: AppTheme.space12),
          _DashboardValueBreakdown(snapshot: data.snapshot),
        ],
      ),
    );
  }
}

class _ReturnMetric extends StatelessWidget {
  const _ReturnMetric({required this.label, required this.amount, this.rate});

  final String label;
  final double amount;
  final double? rate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Text.rich(
      TextSpan(
        style: theme.bodyMedium,
        children: [
          TextSpan(text: '$label  ', style: theme.labelMedium),
          TextSpan(
            text: formatSignedCurrency(amount),
            style: TextStyle(color: AppTheme.changeColor(amount)),
          ),
          if (rate case final rate?)
            TextSpan(
              text: ' (${formatSignedPercent(rate)})',
              style: TextStyle(color: AppTheme.changeColor(rate)),
            ),
        ],
      ),
    );
  }
}

class _DashboardValueBreakdown extends StatelessWidget {
  const _DashboardValueBreakdown({required this.snapshot});

  final PortfolioSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final cash = snapshot.cashBalances.entries.where((e) => e.value != 0);
    return Wrap(
      spacing: AppTheme.space24,
      runSpacing: AppTheme.space8,
      children: [
        _DashboardSummaryPair(
          label: 'Holdings',
          value: formatCurrency(snapshot.investedValue),
        ),
        if (cash.isEmpty)
          _DashboardSummaryPair(label: 'Cash', value: formatCurrency(0)),
        for (final entry in cash)
          _DashboardSummaryPair(
            label: 'Cash (${entry.key})',
            value: formatCurrency(entry.value, currency: entry.key),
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
          Flexible(child: Text(value, style: textTheme.titleSmall)),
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
  _DashboardData({
    required this.snapshot,
    required this.marketIndicators,
    required this.history,
    required this.hasTransactions,
  });

  final PortfolioSnapshot snapshot;
  final List<MarketIndicator> marketIndicators;
  Future<PerformanceHistory?> history;
  final bool hasTransactions;

  bool get hasPortfolioData =>
      snapshot.holdings.isNotEmpty ||
      snapshot.cashBalances.values.any((balance) => balance != 0);
}
