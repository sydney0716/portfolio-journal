import 'package:flutter/material.dart';

import '../charts/asset_price_history_chart.dart';
import '../models/models.dart';
import '../theme/app_theme.dart';

class PriceHistoryPanel extends StatefulWidget {
  const PriceHistoryPanel({
    super.key,
    required this.ticker,
    required this.loadHistory,
    this.buildSummary,
    this.showStatusDetails = true,
  });

  final String ticker;
  final Future<AssetPriceHistory> Function(MarketHistoryRange) loadHistory;
  final Widget Function(AssetPriceHistory)? buildSummary;
  final bool showStatusDetails;

  @override
  State<PriceHistoryPanel> createState() => _PriceHistoryPanelState();
}

class _PriceHistoryPanelState extends State<PriceHistoryPanel> {
  var _range = MarketHistoryRange.sixMonths;
  late Future<AssetPriceHistory> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<AssetPriceHistory> _load() => widget.loadHistory(_range);

  void _selectRange(Set<MarketHistoryRange> selected) {
    final next = selected.single;
    if (next == _range) return;
    setState(() {
      _range = next;
      _future = _load();
    });
  }

  void _retry() {
    setState(() {
      _future = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxWidth < 520 ? 220.0 : 300.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _HistoryRangeSelector(
              range: _range,
              onSelectionChanged: _selectRange,
            ),
            const SizedBox(height: AppTheme.space12),
            FutureBuilder<AssetPriceHistory>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.hasError && !snapshot.hasData) {
                  return _HistoryMessagePanel(
                    key: const Key('asset-price-history-error'),
                    ticker: widget.ticker,
                    height: height,
                    title: 'Price history could not be loaded',
                    message: !widget.showStatusDetails
                        ? null
                        : 'Check the connection and try loading this range again.',
                    action: FilledButton(
                      key: const Key('asset-history-retry'),
                      onPressed: _retry,
                      child: const Text('Retry'),
                    ),
                  );
                }
                if (snapshot.connectionState == ConnectionState.waiting ||
                    !snapshot.hasData) {
                  return _HistoryMessagePanel(
                    key: const Key('asset-price-history-loading'),
                    ticker: widget.ticker,
                    height: height,
                    title: 'Loading price history',
                    message: !widget.showStatusDetails
                        ? null
                        : 'Fetching daily candles from the market data server.',
                    progress: true,
                  );
                }
                final history = snapshot.data!;
                final status = history.freshness.status;
                if (status == DataFreshnessStatus.unavailable ||
                    status == DataFreshnessStatus.failed) {
                  return _HistoryMessagePanel(
                    key: const Key('asset-price-history-placeholder'),
                    ticker: widget.ticker,
                    height: height,
                    title: 'Price history unavailable',
                    message: !widget.showStatusDetails
                        ? null
                        : history.freshness.message ??
                              'No reliable historical price source is connected yet.',
                    footer: AssetPriceHistoryMetadata(history: history),
                  );
                }
                if (!history.hasCandles) {
                  return _HistoryMessagePanel(
                    key: const Key('asset-price-history-placeholder'),
                    ticker: widget.ticker,
                    height: height,
                    title: 'No candle data returned',
                    message: !widget.showStatusDetails
                        ? null
                        : history.freshness.message ??
                              'The provider returned no daily candles for this range.',
                    footer: AssetPriceHistoryMetadata(history: history),
                  );
                }
                final chart = AssetPriceHistoryChart(
                  history: history,
                  height: height,
                );
                final summary = widget.buildSummary;
                if (summary == null) return chart;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    chart,
                    const SizedBox(height: AppTheme.space12),
                    summary(history),
                  ],
                );
              },
            ),
          ],
        );
      },
    );
  }
}

class _HistoryRangeSelector extends StatelessWidget {
  const _HistoryRangeSelector({
    required this.range,
    required this.onSelectionChanged,
  });

  final MarketHistoryRange range;
  final ValueChanged<Set<MarketHistoryRange>> onSelectionChanged;

  @override
  Widget build(BuildContext context) {
    Text labelFor(MarketHistoryRange value) =>
        Text(value.buttonLabel, key: Key('asset-history-range-${value.label}'));
    return LayoutBuilder(
      key: const Key('asset-history-range-selector'),
      builder: (context, constraints) {
        if (constraints.maxWidth < 480 ||
            MediaQuery.textScalerOf(context).scale(14) > 18) {
          return Wrap(
            spacing: AppTheme.space8,
            children: [
              for (final value in MarketHistoryRange.values)
                ChoiceChip(
                  label: labelFor(value),
                  selected: value == range,
                  showCheckmark: false,
                  onSelected: (selected) {
                    if (selected) onSelectionChanged({value});
                  },
                ),
            ],
          );
        }
        return SegmentedButton<MarketHistoryRange>(
          segments: [
            for (final value in MarketHistoryRange.values)
              ButtonSegment(value: value, label: labelFor(value)),
          ],
          selected: {range},
          onSelectionChanged: onSelectionChanged,
          showSelectedIcon: false,
        );
      },
    );
  }
}

class _HistoryMessagePanel extends StatelessWidget {
  const _HistoryMessagePanel({
    super.key,
    required this.ticker,
    required this.height,
    required this.title,
    required this.message,
    this.progress = false,
    this.action,
    this.footer,
  });

  final String ticker;
  final double height;
  final String title;
  final String? message;
  final bool progress;
  final Widget? action;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final message = this.message;
    return Semantics(
      label: message == null
          ? '$title for $ticker.'
          : '$title for $ticker. $message',
      child: Container(
        constraints: BoxConstraints(minHeight: height),
        width: double.infinity,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppTheme.surface,
          border: Border.all(color: AppTheme.border),
          borderRadius: BorderRadius.circular(AppTheme.radius),
        ),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            const Positioned.fill(child: AssetPriceHistoryPlaceholderGrid()),
            Padding(
              padding: const EdgeInsets.all(AppTheme.space16),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('$ticker price history', style: textTheme.labelMedium),
                    const SizedBox(height: AppTheme.space16),
                    Expanded(
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (progress) ...[
                              const SizedBox.square(
                                dimension: AppTheme.space24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.4,
                                ),
                              ),
                              const SizedBox(height: AppTheme.space12),
                            ],
                            Text(
                              title,
                              textAlign: TextAlign.center,
                              style: textTheme.titleMedium,
                            ),
                            if (message != null) ...[
                              const SizedBox(height: AppTheme.space8),
                              Text(
                                message,
                                textAlign: TextAlign.center,
                                style: textTheme.labelMedium,
                              ),
                            ],
                            if (action != null) ...[
                              const SizedBox(height: AppTheme.space12),
                              action!,
                            ],
                            if (footer != null) ...[
                              const SizedBox(height: AppTheme.space12),
                              footer!,
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
