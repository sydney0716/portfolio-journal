import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../models/chart_indicator.dart';
import '../models/models.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/freshness_status.dart';
import 'asset_trend_chart.dart' show trendDateLabels;
import 'indicators/indicator_series.dart';

part 'asset_price_history_indicators.dart';

enum PriceHistoryMarkerKind {
  buy('B', AppTheme.positive),
  sell('S', AppTheme.negative),
  note('N', AppTheme.borderStrong);

  const PriceHistoryMarkerKind(this.label, this.color);

  final String label;
  final Color color;
}

typedef PriceHistoryMarker = ({
  DateTime date,
  PriceHistoryMarkerKind kind,
  String text,
});

class AssetPriceHistoryChart extends StatefulWidget {
  const AssetPriceHistoryChart({
    super.key,
    required this.history,
    required this.height,
    this.averageCost,
    this.range = MarketHistoryRange.sixMonths,
    this.markers = const [],
    this.indicators = ChartIndicator.defaults,
    this.buildSummary,
    this.formatPrice,
    this.onOlderHistoryNeeded,
    this.onMarkerTap,
    this.reserveExpandButtonSpace = false,
  });

  static const lowerPaneHeight = _LowerIndicatorPane.height;

  static double minimumPricePaneHeight(
    BuildContext context,
    int overlayCount, {
    bool hasAverageCost = false,
  }) =>
      _plotTop(context, overlayCount) +
      math.max(
        96.0,
        48 +
            (overlayCount * 3 + (hasAverageCost ? 3 : 2)) *
                _ChartAxis._tagPitch,
      );

  final bool reserveExpandButtonSpace;
  final AssetPriceHistory history;
  final double height;
  final double? averageCost;
  final MarketHistoryRange range;
  final List<PriceHistoryMarker> markers;
  final List<ChartIndicator> indicators;
  final Widget Function(List<AssetPriceCandle>)? buildSummary;
  final String Function(double)? formatPrice;
  final VoidCallback? onOlderHistoryNeeded;
  final ValueChanged<List<PriceHistoryMarker>>? onMarkerTap;

  @override
  State<AssetPriceHistoryChart> createState() => _AssetPriceHistoryChartState();
}

class _AssetPriceHistoryChartState extends State<AssetPriceHistoryChart> {
  static const _presetFill = .95;
  static const _minimumFill = .5;

  late double _start;
  late double _count;
  late double _gestureStart;
  late double _gestureCount;
  late double _gestureAnchor;
  (double, double)? _manualPrices;
  late (double, double) _dragPrices;
  double _axisDrag = 0;
  Offset? _pointer;
  double? _pendingStart;
  late List<IndicatorSeries> _overlays;
  late List<IndicatorSeries> _lowerSeries;

  void _calculateIndicators() {
    final series = IndicatorSeries.calculate(widget.indicators, [
      for (final candle in _candles) candle.close,
    ]);
    _overlays = series.where((item) => item.indicator.kind.isOverlay).toList();
    _lowerSeries = series
        .where((item) => !item.indicator.kind.isOverlay)
        .toList();
  }

  List<AssetPriceCandle> get _candles => widget.history.candles;
  int get _minimum => math.min(10, _candles.length);

  @override
  void initState() {
    super.initState();
    _calculateIndicators();
    _reset();
  }

  @override
  void didUpdateWidget(AssetPriceHistoryChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.history != widget.history ||
        oldWidget.indicators != widget.indicators) {
      _calculateIndicators();
    }
    if (oldWidget.range != widget.range) {
      _reset();
    } else if (oldWidget.history != widget.history) {
      final oldCandles = oldWidget.history.candles;
      final anchor = _start.floor().clamp(0, oldCandles.length - 1);
      final offset = _lowerBound(_candles, oldCandles[anchor].time) - anchor;
      final pending = _pendingStart;
      _pendingStart = null;
      final shifted = (pending ?? _start) + offset;
      final count = _count.clamp(_minimum, _maxCount).toDouble();
      _start = shifted.clamp(0, _maxStart(count)).toDouble();
      _count = count;
    }
    if (widget.onOlderHistoryNeeded == null) _pendingStart = null;
  }

  void _reset() {
    final first = _presetStart(_candles, widget.range);
    final candlesInRange = math.max(_minimum, _candles.length - first);
    _count = candlesInRange / _presetFill;
    _start = (_candles.length - candlesInRange).toDouble();
    _manualPrices = null;
    _pointer = null;
    _pendingStart = null;
  }

  double get _maxCount => _candles.length / _presetFill;
  double _maxStart(double count) => _candles.length - count * _minimumFill;

  void _setWindow(double start, double count) {
    if (start < -.5 && widget.onOlderHistoryNeeded != null) {
      _pendingStart = start;
      widget.onOlderHistoryNeeded!();
    }
    _count = count.clamp(_minimum, _maxCount).toDouble();
    _start = start.clamp(0, _maxStart(_count)).toDouble();
  }

  String _price(double value) =>
      widget.formatPrice?.call(value) ??
      formatCurrency(value, currency: widget.history.currency);

  String _axisPrice(double value, int decimals) {
    final price = _price(value);
    if (decimals == 0) return price;
    final number = RegExp(r'[0-9,]+(?:\.([0-9]+))?').firstMatch(price);
    if (number == null || (number[1]?.length ?? 0) >= decimals) return price;
    return price.replaceRange(
      number.start,
      number.end,
      formatNumber(value.abs(), decimals: decimals),
    );
  }

  void _startAxisDrag(_PricePane pane) {
    _dragPrices = (pane.minPrice, pane.maxPrice);
    _axisDrag = 0;
    setState(() => _pointer = null);
  }

  void _resizeAxis(_PricePane pane, double delta) {
    _axisDrag += delta / pane.plot.height;
    final (low, high) = _dragPrices;
    final center = low / 2 + high / 2;
    final radius = (high - low) / 2 * math.exp(_axisDrag.clamp(-4, 4));
    final min = center - radius;
    final max = center + radius;
    if (!min.isFinite || !max.isFinite || max <= min) return;
    setState(() => _manualPrices = (min, max));
  }

  @override
  Widget build(BuildContext context) {
    if (_candles.isEmpty) return const SizedBox.shrink();
    final first = (_start - .5).ceil();
    final end = math.min(_candles.length, (_start + _count - .5).ceil());
    final visible = _candles.sublist(first, end);
    final plotTop = _plotTop(context, _overlays.length);
    final priceHeight = math.max(
      widget.height,
      AssetPriceHistoryChart.minimumPricePaneHeight(
        context,
        _overlays.length,
        hasAverageCost: widget.averageCost != null,
      ),
    );
    final height =
        priceHeight + _LowerIndicatorPane.height * _lowerSeries.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: height,
          width: double.infinity,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.biggest;
              final pane = _PricePane(
                width: size.width,
                top: plotTop,
                bottom: priceHeight - (_lowerSeries.isEmpty ? 48 : 22),
                overlays: _overlays,
                candles: _candles,
                visible: visible,
                first: first,
                start: _start,
                count: _count,
                manualPrices: _manualPrices,
              );
              final lowerPanes = [
                for (final (index, series) in _lowerSeries.indexed)
                  _LowerIndicatorPane(
                    pane,
                    series,
                    top: priceHeight + index * _LowerIndicatorPane.height,
                    isLast: index == _lowerSeries.length - 1,
                  ),
              ];
              final pointer = _pointer;
              final cursor =
                  pointer != null &&
                      (pane.plot.contains(pointer) ||
                          lowerPanes.any(
                            (lower) => lower.plot.contains(pointer),
                          ))
                  ? pointer
                  : null;
              final cursorIndex = cursor == null
                  ? null
                  : pane.indexAt(cursor.dx);
              final index = cursorIndex ?? _candles.length - 1;
              final averageCost = widget.averageCost;
              _AxisTag? averageTag;
              double? averageLineY;
              if (averageCost != null) {
                final above = averageCost > pane.maxPrice;
                final below = averageCost < pane.minPrice;
                if (!above && !below) averageLineY = pane.y(averageCost);
                final arrow = above ? '↑ ' : (below ? '↓ ' : '');
                averageTag = (
                  // Give an off-scale cost the outermost available slot.
                  y:
                      averageLineY ??
                      (above ? double.negativeInfinity : double.infinity),
                  label: '$arrow${_price(averageCost)}',
                  color: AppTheme.text,
                  key: const Key('asset-chart-average-cost'),
                );
              }
              final priceAxis = _priceAxis(
                pane,
                cursor,
                _axisPrice,
                averageTag,
              );
              final lowerAxes = [
                for (final lower in lowerPanes) lower.axis(cursor),
              ];
              final candle = _candles[index];
              final previous = index == 0 ? null : _candles[index - 1].close;
              final change = previous == null || previous == 0
                  ? null
                  : (candle.close - previous) / previous;
              final targets = pane.markers(widget.markers);
              _MarkerTarget? markerAt(Offset position) {
                _MarkerTarget? hit;
                var distance = double.infinity;
                for (final marker in targets) {
                  final nextDistance =
                      (marker.bounds.center - position).distanceSquared;
                  final hitBounds = marker.kind == PriceHistoryMarkerKind.note
                      ? marker.bounds
                      : marker.bounds.intersect(pane.plot);
                  if (hitBounds.contains(position) && nextDistance < distance) {
                    hit = marker;
                    distance = nextDistance;
                  }
                }
                return hit;
              }

              final hovered = pointer == null ? null : markerAt(pointer);
              final textTheme = Theme.of(context).textTheme;
              final readout = [
                'O ${_price(candle.open)}',
                'H ${_price(candle.high)}',
                'L ${_price(candle.low)}',
                'C ${_price(candle.close)}',
                if (change != null) formatSignedPercent(change, decimals: 2),
                if (candle.volume case final volume?)
                  'Vol ${formatNumber(volume, decimals: volume == volume.truncateToDouble() ? 0 : 2)}',
              ];

              final chart = MouseRegion(
                onHover: (event) =>
                    setState(() => _pointer = event.localPosition),
                onExit: (_) => setState(() => _pointer = null),
                child: Listener(
                  onPointerSignal: (event) {
                    if (event is! PointerScrollEvent ||
                        event.scrollDelta.dy == 0) {
                      return;
                    }
                    GestureBinding.instance.pointerSignalResolver.register(
                      event,
                      (_) {
                        final fraction = pane
                            .fraction(event.localPosition.dx)
                            .clamp(0.0, 1.0);
                        final count =
                            (_count * math.exp(event.scrollDelta.dy * .004))
                                .clamp(_minimum, _maxCount)
                                .toDouble();
                        setState(() {
                          _pointer = event.localPosition;
                          _setWindow(
                            _start + (_count - count) * fraction,
                            count,
                          );
                        });
                      },
                    );
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) {
                      final position = details.localPosition;
                      setState(() => _pointer = position);
                      final marker = markerAt(position);
                      if (marker != null) {
                        widget.onMarkerTap?.call(marker.items);
                      }
                    },
                    onScaleStart: (details) {
                      _gestureStart = _start;
                      _gestureCount = _count;
                      _gestureAnchor = pane.fraction(
                        details.localFocalPoint.dx,
                      );
                    },
                    onScaleUpdate: (details) {
                      final count = (_gestureCount / details.scale)
                          .clamp(_minimum, _maxCount)
                          .toDouble();
                      setState(() {
                        _pointer = details.localFocalPoint;
                        _setWindow(
                          _gestureStart +
                              _gestureAnchor * _gestureCount -
                              pane.fraction(details.localFocalPoint.dx) * count,
                          count,
                        );
                      });
                    },
                    child: ClipRRect(
                      key: const Key('asset-candle-chart'),
                      borderRadius: BorderRadius.circular(AppTheme.radius),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: AppTheme.surface,
                          border: Border.all(color: AppTheme.border),
                          borderRadius: BorderRadius.circular(AppTheme.radius),
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CustomPaint(
                              painter: _CandlePainter(
                                pane,
                                _price,
                                cursor,
                                lowerPanes,
                                priceAxis,
                                lowerAxes,
                                averageLineY,
                              ),
                            ),
                            Positioned(
                              left: AppTheme.space12,
                              right: widget.reserveExpandButtonSpace
                                  ? AppTheme.space12 + kMinInteractiveDimension
                                  : AppTheme.space12,
                              top: AppTheme.space8,
                              child: IgnorePointer(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      key: const Key('asset-chart-readout'),
                                      spacing: AppTheme.space8,
                                      children: [
                                        for (final value in readout)
                                          Text(
                                            value,
                                            style: textTheme.labelSmall
                                                ?.copyWith(
                                                  color:
                                                      value.startsWith('+') ||
                                                          value.startsWith('-')
                                                      ? AppTheme.changeColor(
                                                          change!,
                                                        )
                                                      : AppTheme.textMuted,
                                                ),
                                          ),
                                      ],
                                    ),
                                    for (final overlay in _overlays)
                                      _IndicatorLegend(
                                        series: overlay,
                                        index: index,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            for (final lower in lowerPanes)
                              Positioned(
                                left: AppTheme.space12,
                                right: AppTheme.space12,
                                top: lower.top + AppTheme.space8,
                                child: IgnorePointer(
                                  child: Align(
                                    alignment: Alignment.topLeft,
                                    child: _IndicatorLegend(
                                      series: lower.series,
                                      index: index,
                                    ),
                                  ),
                                ),
                              ),
                            Positioned.fill(
                              child: IgnorePointer(
                                child: Stack(
                                  children: [
                                    Positioned.fromRect(
                                      rect: pane.plot,
                                      child: ClipRect(
                                        child: Stack(
                                          children: [
                                            for (final marker in targets)
                                              if (marker.kind !=
                                                  PriceHistoryMarkerKind.note)
                                                _markerWidget(
                                                  marker,
                                                  textTheme,
                                                  origin: pane.plot.topLeft,
                                                ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    for (final marker in targets)
                                      if (marker.kind ==
                                          PriceHistoryMarkerKind.note)
                                        _markerWidget(marker, textTheme),
                                  ],
                                ),
                              ),
                            ),
                            for (final axis in [priceAxis, ...lowerAxes])
                              ...axis.labels(),
                            if (cursorIndex case final dateIndex?)
                              _dateTag(pane, dateIndex, size.height - 21),
                            if (hovered != null)
                              Positioned(
                                left: hovered.bounds.center.dx
                                    .clamp(
                                      AppTheme.space8,
                                      math.max(
                                        AppTheme.space8,
                                        size.width - 248,
                                      ),
                                    )
                                    .toDouble(),
                                width: math.min(
                                  240,
                                  size.width - AppTheme.space16,
                                ),
                                top: widget.reserveExpandButtonSpace
                                    ? AppTheme.space4 + kMinInteractiveDimension
                                    : AppTheme.space32,
                                child: IgnorePointer(
                                  child: Container(
                                    key: const Key(
                                      'asset-chart-marker-tooltip',
                                    ),
                                    constraints: BoxConstraints(
                                      maxHeight: size.height - 80,
                                    ),
                                    padding: const EdgeInsets.all(
                                      AppTheme.space8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.surface,
                                      border: Border.all(
                                        color: AppTheme.borderStrong,
                                      ),
                                      borderRadius: BorderRadius.circular(
                                        AppTheme.radiusSmall,
                                      ),
                                    ),
                                    child: SingleChildScrollView(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          for (final item in hovered.items)
                                            Text(
                                              item.text,
                                              style: textTheme.bodySmall,
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
              return Semantics(
                label:
                    '${widget.history.asset.ticker} daily candle chart, ${visible.length} candles.',
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    chart,
                    Positioned.fromRect(
                      rect: Rect.fromLTRB(
                        pane.plot.right,
                        pane.plot.top,
                        size.width,
                        pane.plot.bottom,
                      ),
                      child: MouseRegion(
                        cursor: SystemMouseCursors.resizeUpDown,
                        onEnter: (_) => setState(() => _pointer = null),
                        child: GestureDetector(
                          key: const Key('asset-chart-price-axis'),
                          behavior: HitTestBehavior.opaque,
                          onVerticalDragStart: (_) => _startAxisDrag(pane),
                          onVerticalDragUpdate: (details) =>
                              _resizeAxis(pane, details.delta.dy),
                          onDoubleTap: () =>
                              setState(() => _manualPrices = null),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        if (widget.history.freshness.isProblem ||
            widget.history.failedSymbols.isNotEmpty) ...[
          const SizedBox(height: AppTheme.space8),
          AssetPriceHistoryMetadata(history: widget.history),
        ],
        if (widget.buildSummary case final summary?) ...[
          const SizedBox(height: AppTheme.space12),
          summary(visible),
        ],
      ],
    );
  }
}

double _plotTop(BuildContext context, int overlayCount) {
  final legendHeight = MediaQuery.textScalerOf(context).scale(AppTheme.space16);
  return math.max(60.0, 44 + legendHeight * overlayCount);
}

int _presetStart(List<AssetPriceCandle> candles, MarketHistoryRange range) {
  if (range == MarketHistoryRange.all) return 0;
  final last = candles.last.time;
  final months = switch (range) {
    MarketHistoryRange.oneMonth => 1,
    MarketHistoryRange.threeMonths => 3,
    MarketHistoryRange.sixMonths => 6,
    MarketHistoryRange.oneYear => 12,
    MarketHistoryRange.threeYears => 36,
    MarketHistoryRange.fiveYears => 60,
    MarketHistoryRange.all => 0,
  };
  final month = DateTime.utc(last.year, last.month - months);
  final lastDay = DateTime.utc(month.year, month.month + 1, 0).day;
  final cutoff = DateTime.utc(
    month.year,
    month.month,
    math.min(last.day, lastDay),
  );
  return _lowerBound(candles, cutoff);
}

int _lowerBound(List<AssetPriceCandle> candles, DateTime date) {
  var low = 0;
  var high = candles.length;
  while (low < high) {
    final middle = (low + high) ~/ 2;
    if (candles[middle].time.isBefore(date)) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low;
}

typedef _MarkerTarget = ({
  int index,
  PriceHistoryMarkerKind kind,
  Rect bounds,
  List<PriceHistoryMarker> items,
});

/// Common time and price geometry for candles and overlays.
class _PricePane {
  _PricePane({
    required double width,
    required double top,
    required double bottom,
    required this.overlays,
    required this.candles,
    required this.visible,
    required this.first,
    required this.start,
    required this.count,
    required (double, double)? manualPrices,
  }) : plot = Rect.fromLTRB(12, top, math.max(13, width - 76), bottom) {
    for (var offset = 0; offset < visible.length; offset++) {
      final candle = visible[offset];
      if (candle.high > visible[highIndex].high) highIndex = offset;
      if (candle.low < visible[lowIndex].low) lowIndex = offset;
      maxVolume = math.max(maxVolume, candle.volume ?? 0);
    }
    var low = visible[lowIndex].low;
    var high = visible[highIndex].high;
    for (final overlay in overlays) {
      for (var i = first; i < first + visible.length; i++) {
        for (final value in overlay.valuesAt(i)) {
          if (value == null) continue;
          low = math.min(low, value);
          high = math.max(high, value);
        }
      }
    }
    final span = high - low;
    final padding = span == 0 ? math.max(high.abs() * .02, .01) : span * .15;
    final (min, max) = manualPrices ?? (low - padding, high + padding);
    minPrice = min;
    maxPrice = max;
  }

  final Rect plot;
  final List<IndicatorSeries> overlays;
  final List<AssetPriceCandle> candles;
  final List<AssetPriceCandle> visible;
  final int first;
  final double start;
  final double count;
  var highIndex = 0;
  var lowIndex = 0;
  var maxVolume = 0.0;
  late final double minPrice;
  late final double maxPrice;

  double get slot => plot.width / count;
  double x(int index) => plot.left + (index + .5 - start) * slot;
  double y(double price) =>
      plot.bottom - (price - minPrice) / (maxPrice - minPrice) * plot.height;
  double priceAt(double y) =>
      maxPrice - (y - plot.top) / plot.height * (maxPrice - minPrice);
  double fraction(double x) => (x - plot.left) / plot.width;
  int? indexAt(double x) {
    final index = (start + fraction(x) * count).floor();
    return index >= 0 && index < candles.length ? index : null;
  }

  double crosshairX(double pointerX) => switch (indexAt(pointerX)) {
    final int index => x(index).clamp(plot.left, plot.right).toDouble(),
    null => pointerX,
  };

  List<_MarkerTarget> markers(List<PriceHistoryMarker> markers) {
    final grouped = <(int, PriceHistoryMarkerKind), List<PriceHistoryMarker>>{};
    for (final marker in markers) {
      final index = _lowerBound(candles, marker.date);
      if (index < first ||
          index >= first + visible.length ||
          x(index) < plot.left ||
          x(index) > plot.right) {
        continue;
      }
      (grouped[(index, marker.kind)] ??= []).add(marker);
    }
    return [
      for (final MapEntry(key: (index, kind), value: items) in grouped.entries)
        (
          index: index,
          kind: kind,
          items: items,
          bounds: Rect.fromCenter(
            center: Offset(x(index), switch (kind) {
              PriceHistoryMarkerKind.buy => y(candles[index].low) + 12,
              PriceHistoryMarkerKind.sell => y(candles[index].high) - 12,
              PriceHistoryMarkerKind.note => plot.bottom + 11,
            }),
            width: 18,
            height: 20,
          ),
        ),
    ];
  }
}

Widget _markerWidget(
  _MarkerTarget marker,
  TextTheme textTheme, {
  Offset origin = Offset.zero,
}) => Positioned.fromRect(
  rect: marker.bounds.shift(-origin),
  child: Center(
    child: Container(
      width: AppTheme.space16,
      height: AppTheme.space16,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: marker.kind.color,
        shape: BoxShape.circle,
      ),
      child: Text(
        marker.kind.label,
        key: ValueKey((marker.index, marker.kind)),
        style: textTheme.labelSmall?.copyWith(color: AppTheme.text),
      ),
    ),
  ),
);

Widget _dateTag(_PricePane pane, int index, double top) {
  final date = pane.candles[index].time;
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  final day = weekdays[date.weekday - 1];
  final iso = date.toIso8601String().split('T').first;
  final width = math.min(108.0, pane.plot.width);
  return Positioned(
    left: (pane.x(index) - width / 2)
        .clamp(pane.plot.left, pane.plot.right - width)
        .toDouble(),
    top: top,
    width: width,
    height: _ChartAxis.tagHeight,
    child: IgnorePointer(
      child: _AxisLabel(
        '$day $iso',
        key: const Key('asset-chart-crosshair-date'),
        fill: AppTheme.surfaceHover,
      ),
    ),
  );
}

typedef _AxisTick = ({double y, String label});
typedef _AxisTag = ({double y, String label, Color color, Key? key});

_ChartAxis _priceAxis(
  _PricePane pane,
  Offset? pointer,
  String Function(double, int) format,
  _AxisTag? averageTag,
) {
  final ideal = (pane.maxPrice - pane.minPrice) / (pane.plot.height / 60);
  final exponent = (math.log(ideal) / math.ln10).floor();
  final power = math.pow(10, exponent).toDouble();
  final scaled = ideal / power;
  // Choose the closest step on a logarithmic scale.
  final factor = switch (scaled) {
    < 1.414214 => 1.0,
    < 2.236068 => 2.0,
    < 3.535534 => 2.5,
    < 7.071068 => 5.0,
    _ => 10.0,
  };
  final step = factor * power;
  final decimals =
      (factor == 10 ? -exponent - 1 : -exponent + (factor == 2.5 ? 1 : 0))
          .clamp(0, 20);
  String label(double value) => format(value, decimals);
  final first = (pane.minPrice / step).ceil();
  final last = (pane.maxPrice / step).floor();
  final latest = pane.candles.last.close;
  final previous = pane.candles.length < 2
      ? latest
      : pane.candles[pane.candles.length - 2].close;
  return _ChartAxis(
    pane.plot,
    ticks: [
      for (var i = first; i <= last; i++)
        (y: pane.y(i * step), label: label(i * step)),
    ],
    primary: (
      y: pane.y(latest),
      label: label(latest),
      color: latest < previous ? AppTheme.negative : AppTheme.positive,
      key: const Key('asset-chart-latest-close'),
    ),
    series: [
      ?averageTag,
      for (final series in pane.overlays) ..._seriesTags(series, pane.y, label),
    ],
    crosshair: pointer != null && pane.plot.contains(pointer)
        ? (y: pointer.dy, label: label(pane.priceAt(pointer.dy)))
        : null,
  );
}

Iterable<_AxisTag> _seriesTags(
  IndicatorSeries series,
  double Function(double) y,
  String Function(double) label,
) sync* {
  for (final (index, line) in series.lines.indexed) {
    if (line.last case final value?) {
      yield (
        y: y(value),
        label: label(value),
        color: _indicatorLineColor(series, index),
        key: null,
      );
    }
  }
}

class _ChartAxis {
  const _ChartAxis(
    this.plot, {
    required this.ticks,
    required this.series,
    this.primary,
    this.crosshair,
  });

  static const tagHeight = 16.0;
  static const _tagPitch = tagHeight + 1;
  static const _halfTag = tagHeight / 2;

  final Rect plot;
  final List<_AxisTick> ticks;
  final List<_AxisTag> series;
  final _AxisTag? primary;
  final _AxisTick? crosshair;

  double _center(double y) =>
      y.clamp(plot.top + _halfTag, plot.bottom - _halfTag).toDouble();

  void paintGrid(
    Canvas canvas,
    Paint grid,
    Paint dateGrid,
    List<double> dates,
  ) {
    for (final tick in ticks) {
      canvas.drawLine(
        Offset(plot.left, tick.y),
        Offset(plot.right, tick.y),
        grid,
      );
    }
    for (final x in dates) {
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), dateGrid);
    }
    canvas.drawLine(plot.topRight, plot.bottomRight, grid);
  }

  Iterable<Widget> labels() sync* {
    final occupied = <double, _AxisTag>{};
    final sorted = [...series]..sort((a, b) => a.y.compareTo(b.y));
    final top = plot.top + _halfTag;
    final bottom = plot.bottom - _halfTag;
    if (primary case final close?) {
      // Keep the close at its own price. Move crowded tags to the other
      // side of it only when their preferred side runs out of space.
      final anchor = _center(close.y);
      final above = sorted.where((tag) => tag.y <= anchor).length;
      final maxAbove = ((anchor - top) / _tagPitch).floor();
      final maxBelow = ((bottom - anchor) / _tagPitch).floor();
      final split = above
          .clamp(math.max(0, sorted.length - maxBelow), maxAbove)
          .toInt();
      _placeTags(occupied, sorted.take(split), top, anchor - _tagPitch);
      _placeTags(occupied, sorted.skip(split), anchor + _tagPitch, bottom);
      occupied[anchor] = close;
    } else {
      _placeTags(occupied, sorted, top, bottom);
    }

    final hover = crosshair;
    final hoverY = hover == null ? null : _center(hover.y);
    final centers = [...occupied.keys, ?hoverY];
    for (final tick in ticks) {
      if (!centers.any((y) => (y - tick.y).abs() < tagHeight)) {
        yield _labelAt(tick.label, tick.y);
      }
    }
    for (final MapEntry(key: y, value: tag) in occupied.entries) {
      yield _labelAt(tag.label, y, color: tag.color, key: tag.key);
    }
    if (hover != null) {
      yield _labelAt(
        hover.label,
        hoverY!,
        color: AppTheme.surfaceHover,
        key: const Key('asset-chart-crosshair-value'),
      );
    }
  }

  void _placeTags(
    Map<double, _AxisTag> positions,
    Iterable<_AxisTag> tags,
    double low,
    double high,
  ) {
    var remaining = tags.length;
    for (final tag in tags) {
      final upper = high - --remaining * _tagPitch;
      final y = tag.y.clamp(low, math.max(low, upper)).toDouble();
      positions[y] = tag;
      low = y + _tagPitch;
    }
  }

  Widget _labelAt(String label, double y, {Color? color, Key? key}) =>
      Positioned(
        left: plot.right,
        right: AppTheme.space4,
        top: y - _halfTag,
        height: tagHeight,
        child: IgnorePointer(
          child: _AxisLabel(label, fill: color, key: key),
        ),
      );
}

class _AxisLabel extends StatelessWidget {
  const _AxisLabel(this.label, {this.fill, super.key});

  final String label;
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    final background = fill;
    final foreground = background == null
        ? AppTheme.textMuted
        : _contrastText(background);
    final text = Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.space4),
      child: FittedBox(
        alignment: Alignment.centerLeft,
        fit: BoxFit.scaleDown,
        child: Text(
          label,
          style: AppTheme.textTheme.labelSmall?.copyWith(color: foreground),
        ),
      ),
    );
    return background == null
        ? text
        : ColoredBox(color: background, child: text);
  }

  Color _contrastText(Color fill) {
    final luminance = fill.computeLuminance() + .05;
    final lightContrast = (AppTheme.text.computeLuminance() + .05) / luminance;
    final darkContrast =
        luminance / (AppTheme.background.computeLuminance() + .05);
    return lightContrast >= darkContrast ? AppTheme.text : AppTheme.background;
  }
}

class _CandlePainter extends CustomPainter {
  const _CandlePainter(
    this.pane,
    this.price,
    this.cursor,
    this.lowerPanes,
    this.priceAxis,
    this.lowerAxes,
    this.averageLineY,
  );

  final _PricePane pane;
  final String Function(double) price;
  final Offset? cursor;
  final List<_LowerIndicatorPane> lowerPanes;
  final _ChartAxis priceAxis;
  final List<_ChartAxis> lowerAxes;
  final double? averageLineY;

  @override
  void paint(Canvas canvas, Size size) {
    final plot = pane.plot;
    final grid = Paint()..color = AppTheme.border;
    final latestY = pane.y(pane.candles.last.close);
    final guide = Paint()..color = AppTheme.textMuted.withValues(alpha: .55);
    final dateGrid = Paint()..color = AppTheme.border.withValues(alpha: .65);
    final dates = trendDateLabels(
      [for (final candle in pane.visible) candle.time],
      maxLabels: math.max(1, plot.width ~/ 72),
      tradingDays: true,
    );
    final dateLines = [
      for (final (index, _) in dates)
        pane.x(pane.first + index).clamp(plot.left, plot.right).toDouble(),
    ];
    priceAxis.paintGrid(canvas, grid, dateGrid, dateLines);

    canvas.save();
    canvas.clipRect(plot);
    if (averageLineY case final y?) {
      canvas.drawLine(
        Offset(plot.left, y),
        Offset(plot.right, y),
        Paint()..color = AppTheme.text.withValues(alpha: .42),
      );
    }
    final width = (pane.slot * .62).clamp(.5, 12).toDouble();
    for (var offset = 0; offset < pane.visible.length; offset++) {
      final candle = pane.visible[offset];
      final x = pane.x(pane.first + offset);
      final color = AppTheme.changeColor(candle.close - candle.open);
      final paint = Paint()..color = color;
      final volume = candle.volume ?? 0;
      if (volume > 0 && pane.maxVolume > 0) {
        final height = plot.height * .22 * volume / pane.maxVolume;
        canvas.drawRect(
          Rect.fromLTWH(x - width / 2, plot.bottom - height, width, height),
          Paint()..color = color.withValues(alpha: .32),
        );
      }
      canvas.drawLine(
        Offset(x, pane.y(candle.high)),
        Offset(x, pane.y(candle.low)),
        paint,
      );
      final open = pane.y(candle.open);
      final close = pane.y(candle.close);
      canvas.drawRect(
        Rect.fromLTWH(
          x - width / 2,
          math.min(open, close),
          width,
          math.max(1, (open - close).abs()),
        ),
        paint,
      );
    }
    for (final overlay in pane.overlays) {
      if (overlay.indicator.kind == ChartIndicatorKind.bollingerBands) {
        _paintBand(canvas, pane, overlay);
      }
      _paintIndicatorLines(canvas, pane, overlay, pane.y);
    }
    for (final (offset, high) in [
      (pane.highIndex, true),
      (pane.lowIndex, false),
    ]) {
      final candle = pane.visible[offset];
      final value = high ? candle.high : candle.low;
      _label(
        canvas,
        price(value),
        Offset(
          pane.x(pane.first + offset) + 5,
          pane.y(value) + (high ? -16 : 2),
        ),
        minX: plot.left,
        maxX: plot.right,
      );
    }

    if (latestY >= plot.top && latestY <= plot.bottom) {
      _dash(
        canvas,
        Offset(plot.left, latestY),
        Offset(plot.right, latestY),
        guide,
      );
    }
    if (averageLineY case final y?) {
      _label(
        canvas,
        'Avg',
        Offset(
          plot.left + AppTheme.space4,
          y >= plot.top + 16 ? y - 16 : y + 2,
        ),
        minX: plot.left,
        maxX: plot.right,
      );
    }
    canvas.restore();

    for (final (index, lower) in lowerPanes.indexed) {
      lowerAxes[index].paintGrid(canvas, grid, dateGrid, dateLines);
      lower.paint(canvas, grid);
    }

    final dateY = size.height - 20;
    for (final (index, label) in dates) {
      _label(
        canvas,
        label,
        Offset(pane.x(pane.first + index), dateY),
        centered: true,
        minX: plot.left,
        maxX: plot.right,
      );
    }

    if (cursor case final point?) {
      final x = pane.crosshairX(point.dx);
      for (final area in [plot, for (final lower in lowerPanes) lower.plot]) {
        _dash(canvas, Offset(x, area.top), Offset(x, area.bottom), guide);
        if (area.contains(point)) {
          _dash(
            canvas,
            Offset(area.left, point.dy),
            Offset(area.right, point.dy),
            guide,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CandlePainter oldDelegate) => true;
}

void _dash(Canvas canvas, Offset start, Offset end, Paint paint) {
  final delta = end - start;
  final length = delta.distance;
  if (length == 0) return;
  final unit = delta / length;
  for (var step = 0.0; step < length; step += 8) {
    canvas.drawLine(
      start + unit * step,
      start + unit * math.min(step + 4, length),
      paint,
    );
  }
}

void _label(
  Canvas canvas,
  String label,
  Offset origin, {
  double minX = 0,
  double maxX = double.infinity,
  bool centered = false,
}) {
  final text = TextPainter(
    text: TextSpan(
      text: label,
      style: AppTheme.textTheme.labelSmall?.copyWith(color: AppTheme.textMuted),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  final width = text.width;
  final offset = Offset(
    (origin.dx - (centered ? width / 2 : 0))
        .clamp(minX, math.max(minX, maxX - width))
        .toDouble(),
    origin.dy,
  );
  text.paint(canvas, offset);
  text.dispose();
}

class AssetPriceHistoryPlaceholderGrid extends StatelessWidget {
  const AssetPriceHistoryPlaceholderGrid({super.key});

  @override
  Widget build(BuildContext context) {
    return const CustomPaint(painter: _HistoryGrid());
  }
}

class AssetPriceHistoryMetadata extends StatelessWidget {
  const AssetPriceHistoryMetadata({super.key, required this.history});

  final AssetPriceHistory history;

  @override
  Widget build(BuildContext context) {
    if (!history.freshness.isProblem && history.failedSymbols.isEmpty) {
      return const SizedBox.shrink();
    }
    return const StaleMarker(textKey: Key('asset-history-freshness'));
  }
}

class _HistoryGrid extends CustomPainter {
  const _HistoryGrid();

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = AppTheme.border.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    final guidePaint = Paint()
      ..color = AppTheme.borderStrong
      ..strokeWidth = 1.2;

    for (var column = 1; column < 5; column++) {
      final x = size.width * column / 5;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (var row = 1; row < 4; row++) {
      final y = size.height * row / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final y = size.height * 0.62;
    var x = 0.0;
    while (x < size.width) {
      final end = (x + 10).clamp(0, size.width).toDouble();
      canvas.drawLine(Offset(x, y), Offset(end, y), guidePaint);
      x += 18;
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
