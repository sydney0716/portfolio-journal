import 'dart:async';

import 'package:flutter/material.dart';

import '../charts/asset_price_history_chart.dart';
import '../models/models.dart';
import '../theme/app_theme.dart';
import '../services/price_history_session.dart';
import 'chart_indicators_dialog.dart';

class PriceHistoryPanel extends StatefulWidget {
  const PriceHistoryPanel({
    super.key,
    required this.ticker,
    required this.loadHistory,
    this.buildSummary,
    this.buildTitle,
    this.trailing,
    this.markers = const [],
    this.onMarkerTap,
    this.session,
    this.isIndicator = false,
    this.formatPrice,
    this.showStatusDetails = true,
  });

  final String ticker;
  final Future<AssetPriceHistory> Function(MarketHistoryRange) loadHistory;
  final Widget Function(List<AssetPriceCandle>)? buildSummary;

  /// Name, price and change at the start of the toolbar.
  final Widget Function(AssetPriceHistory?)? buildTitle;

  /// Shown at the end of the toolbar, such as a settings button.
  final Widget? trailing;
  final List<PriceHistoryMarker> markers;
  final ValueChanged<List<PriceHistoryMarker>>? onMarkerTap;
  final PriceHistorySession? session;
  final bool isIndicator;
  final String Function(double)? formatPrice;
  final bool showStatusDetails;

  @override
  State<PriceHistoryPanel> createState() => _PriceHistoryPanelState();
}

class _PriceHistoryPanelState extends State<PriceHistoryPanel> {
  late final PriceHistorySession _session;
  late MarketHistoryRange _range;
  AssetPriceHistory? _history;
  Object? _error;
  Timer? _dayTimer;
  var _request = 0;
  var _reset = 0;
  var _allPending = false;
  var _pannedPastStart = false;
  var _waitingForPreset = false;
  MarketHistoryRange? _coverage;

  @override
  void initState() {
    super.initState();
    _session = widget.session ?? PriceHistorySession();
    _range = _session.range.value;
    _session.range.addListener(_applySharedRange);
    _session.revision.addListener(_reload);
    // Check after mounting so an expired session can notify other detail routes.
    unawaited(
      Future.microtask(() {
        if (!mounted) return;
        final revision = _session.revision.value;
        _session.checkDay();
        if (revision == _session.revision.value) _reload();
        _scheduleDayCheck();
      }),
    );
  }

  void _scheduleDayCheck() {
    _dayTimer = Timer(_session.untilNextDay, () {
      _session.checkDay();
      _scheduleDayCheck();
    });
  }

  @override
  void dispose() {
    _dayTimer?.cancel();
    _session.range.removeListener(_applySharedRange);
    _session.revision.removeListener(_reload);
    super.dispose();
  }

  Future<AssetPriceHistory> _load(MarketHistoryRange range) => _session.load(
    widget.ticker,
    widget.isIndicator,
    range,
    widget.loadHistory,
  );

  void _reload() => unawaited(_loadStages());

  Future<void> _loadStages() async {
    final request = ++_request;
    bool current() => mounted && request == _request;
    final cached = _session.fullHistory(widget.ticker, widget.isIndicator);
    if (cached != null) {
      setState(() {
        _history = cached;
        _coverage = MarketHistoryRange.all;
      });
      return;
    }
    final initial = switch (_range) {
      MarketHistoryRange.threeYears || MarketHistoryRange.fiveYears => _range,
      _ => MarketHistoryRange.oneYear,
    };
    setState(() {
      _error = null;
      _allPending = false;
      _pannedPastStart = false;
      if (_history case final history?
          when !PriceHistorySession.isUsable(history)) {
        _history = null;
      }
    });

    final AssetPriceHistory recent;
    try {
      recent = await _load(initial);
    } catch (error) {
      if (current() && _history == null) setState(() => _error = error);
      return;
    }
    if (!current()) return;
    if (!PriceHistorySession.isUsable(recent)) {
      if (_history == null) setState(() => _history = recent);
      return;
    }

    setState(() {
      // During refresh, retain the wider data until its replacement is ready.
      if (_coverage == null || _coverage!.index <= initial.index) {
        _history = recent;
        _coverage = initial;
      }
      _allPending = true;
    });

    AssetPriceHistory? full;
    try {
      final result = await _load(MarketHistoryRange.all);
      if (PriceHistorySession.isUsable(result)) full = result;
    } catch (_) {
      // The recent candles remain usable if the background request fails.
    }
    if (!current()) return;
    setState(() {
      if (full != null &&
          _waitingForPreset &&
          _range.index > _coverage!.index) {
        _reset++;
      }
      _waitingForPreset = false;
      _history = full ?? recent;
      _coverage = full == null ? initial : MarketHistoryRange.all;
      _allPending = false;
      _pannedPastStart = false;
    });
  }

  void _applySharedRange() => _resetRange(_session.range.value);

  void _selectRange(MarketHistoryRange next) {
    if (_session.range.value == next) {
      _resetRange(next);
    } else {
      _session.select(next);
    }
  }

  void _resetRange(MarketHistoryRange next) {
    setState(() {
      _range = next;
      _waitingForPreset =
          next.index > (_coverage ?? MarketHistoryRange.oneYear).index;
      _reset++;
      _pannedPastStart = false;
    });
  }

  @override
  Widget build(BuildContext context) => _buildHistory();

  Widget _buildHistory() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxWidth < 520 ? 290.0 : 360.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ChartToolbar(
              title: widget.buildTitle?.call(_history),
              range: _range,
              onSelectionChanged: _selectRange,
              onIndicators: () => showDialog<void>(
                context: context,
                builder: (_) => ChartIndicatorsDialog(session: _session),
              ),
              trailing: widget.trailing,
            ),
            const SizedBox(height: AppTheme.space8),
            Builder(
              builder: (context) {
                if (_error != null) {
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
                      onPressed: _reload,
                      child: const Text('Retry'),
                    ),
                  );
                }
                final loading = _HistoryMessagePanel(
                  key: const Key('asset-price-history-loading'),
                  ticker: widget.ticker,
                  height: height,
                  title: 'Loading price history',
                  message: widget.showStatusDetails
                      ? 'Fetching daily candles from the market data server.'
                      : null,
                  progress: true,
                );
                final history = _history;
                if (history == null) return loading;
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
                final waitingForOlder =
                    _allPending &&
                    _coverage != MarketHistoryRange.all &&
                    (_pannedPastStart ||
                        (_waitingForPreset && _range.index > _coverage!.index));
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Offstage(
                      offstage: waitingForOlder,
                      child: ValueListenableBuilder(
                        valueListenable: _session.indicators,
                        builder: (context, indicators, _) =>
                            AssetPriceHistoryChart(
                              indicators: indicators,
                              key: ValueKey(_reset),
                              history: history,
                              height: height,
                              range: _range,
                              markers: widget.markers,
                              onMarkerTap: widget.onMarkerTap,
                              buildSummary: widget.buildSummary,
                              formatPrice: widget.formatPrice,
                              onOlderHistoryNeeded:
                                  _allPending &&
                                      _coverage != MarketHistoryRange.all
                                  ? () =>
                                        setState(() => _pannedPastStart = true)
                                  : null,
                            ),
                      ),
                    ),
                    if (waitingForOlder) loading,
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

/// TradingView-style strip: name, price and change, range presets, then
/// Indicators. It splits into two lines when one does not fit.
class _ChartToolbar extends StatelessWidget {
  const _ChartToolbar({
    required this.title,
    required this.range,
    required this.onSelectionChanged,
    required this.onIndicators,
    required this.trailing,
  });

  final Widget? title;
  final MarketHistoryRange range;
  final ValueChanged<MarketHistoryRange> onSelectionChanged;
  final VoidCallback onIndicators;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 900;
        final textTheme = Theme.of(context).textTheme;
        final buttonStyle = TextButton.styleFrom(
          minimumSize: const Size(36, 32),
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.space8),
          foregroundColor: AppTheme.textMuted,
          textStyle: textTheme.labelLarge,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          ),
        );
        final ranges = Row(
          key: const Key('asset-history-range-selector'),
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final value in MarketHistoryRange.chartPresets)
              TextButton(
                key: value == range
                    ? const Key('asset-history-range-selected')
                    : null,
                onPressed: () => onSelectionChanged(value),
                style: value == range
                    ? buttonStyle.copyWith(
                        foregroundColor: const WidgetStatePropertyAll(
                          AppTheme.text,
                        ),
                        backgroundColor: const WidgetStatePropertyAll(
                          AppTheme.surfaceHover,
                        ),
                      )
                    : buttonStyle,
                child: Text(
                  value.buttonLabel,
                  key: Key('asset-history-range-${value.label}'),
                ),
              ),
          ],
        );
        final indicators = Tooltip(
          message: narrow ? 'Indicators' : '',
          child: TextButton(
            key: const Key('asset-history-indicators'),
            onPressed: onIndicators,
            style: buttonStyle,
            child: Text(narrow ? 'ƒx' : 'ƒx  Indicators'),
          ),
        );
        final divider = Container(
          width: 1,
          height: 20,
          margin: const EdgeInsets.symmetric(horizontal: AppTheme.space8),
          color: AppTheme.border,
        );
        final controls = [
          ranges,
          divider,
          indicators,
          const Spacer(),
          ?trailing,
        ];
        if (title case final title? when !narrow) {
          // The name gives way first; the controls keep their size.
          return Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(child: title),
                    const SizedBox(width: AppTheme.space16),
                    ranges,
                    divider,
                    indicators,
                  ],
                ),
              ),
              ?trailing,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title case final title?) ...[
              title,
              const SizedBox(height: AppTheme.space4),
            ],
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                child: IntrinsicWidth(child: Row(children: controls)),
              ),
            ),
          ],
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
