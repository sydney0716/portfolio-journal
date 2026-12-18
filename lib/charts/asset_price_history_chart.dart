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
    this.range = MarketHistoryRange.sixMonths,
    this.markers = const [],
    this.indicators = ChartIndicator.defaults,
    this.buildSummary,
    this.formatPrice,
    this.onOlderHistoryNeeded,
    this.onMarkerTap,
  });

  final AssetPriceHistory history;
  final double height;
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
  late double _start;
  late double _count;
  late double _gestureStart;
  late double _gestureCount;
  late double _gestureAnchor;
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
      final count = _count.clamp(_minimum, _candles.length).toDouble();
      _start = shifted.clamp(0, _candles.length - count).toDouble();
      _count = count;
    }
    if (widget.onOlderHistoryNeeded == null) _pendingStart = null;
  }

  void _reset() {
    final first = _presetStart(_candles, widget.range);
    _count = math.max(_minimum, _candles.length - first).toDouble();
    _start = _candles.length - _count;
    _pointer = null;
    _pendingStart = null;
  }

  void _setWindow(double start, double count) {
    if (start < -.5 && widget.onOlderHistoryNeeded != null) {
      _pendingStart = start;
      widget.onOlderHistoryNeeded!();
    }
    _count = count.clamp(_minimum, _candles.length).toDouble();
    _start = start.clamp(0, _candles.length - _count).toDouble();
  }

  String _price(double value) =>
      widget.formatPrice?.call(value) ??
      formatCurrency(value, currency: widget.history.currency);

  @override
  Widget build(BuildContext context) {
    if (_candles.isEmpty) return const SizedBox.shrink();
    final first = (_start - .5).ceil();
    final end = math.min(_candles.length, (_start + _count - .5).ceil());
    final visible = _candles.sublist(first, end);
    final legendHeight = MediaQuery.textScalerOf(
      context,
    ).scale(AppTheme.space16);
    final plotTop = math.max(60.0, 44 + legendHeight * _overlays.length);
    final priceHeight = math.max(widget.height, plotTop + 96);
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
              final index = cursor == null
                  ? _candles.length - 1
                  : pane.indexAt(cursor.dx);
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
                  if (marker.bounds.contains(position) &&
                      nextDistance < distance) {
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

              return Semantics(
                label:
                    '${widget.history.asset.ticker} daily candle chart, ${visible.length} candles.',
                child: MouseRegion(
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
                                  .clamp(_minimum, _candles.length)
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
                            .clamp(_minimum, _candles.length)
                            .toDouble();
                        setState(() {
                          _pointer = details.localFocalPoint;
                          _setWindow(
                            _gestureStart +
                                _gestureAnchor * _gestureCount -
                                pane.fraction(details.localFocalPoint.dx) *
                                    count,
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
                            borderRadius: BorderRadius.circular(
                              AppTheme.radius,
                            ),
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
                                ),
                              ),
                              Positioned(
                                left: AppTheme.space12,
                                right: AppTheme.space12,
                                top: AppTheme.space8,
                                child: IgnorePointer(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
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
                                                            value.startsWith(
                                                              '-',
                                                            )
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
                              for (final marker in targets)
                                Positioned.fromRect(
                                  rect: marker.bounds,
                                  child: IgnorePointer(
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
                                          key: ValueKey((
                                            marker.index,
                                            marker.kind,
                                          )),
                                          style: textTheme.labelSmall?.copyWith(
                                            color: AppTheme.text,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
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
                                  top: AppTheme.space32,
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
    MarketHistoryRange.ytd || MarketHistoryRange.all => 0,
  };
  final month = DateTime.utc(last.year, last.month - months);
  final lastDay = DateTime.utc(month.year, month.month + 1, 0).day;
  final cutoff = range == MarketHistoryRange.ytd
      ? DateTime.utc(last.year)
      : DateTime.utc(month.year, month.month, math.min(last.day, lastDay));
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
    minPrice = low - padding;
    maxPrice = high + padding;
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
  int indexAt(double x) =>
      (start + fraction(x) * count).floor().clamp(0, candles.length - 1);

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

class _CandlePainter extends CustomPainter {
  const _CandlePainter(this.pane, this.price, this.cursor, this.lowerPanes);

  final _PricePane pane;
  final String Function(double) price;
  final Offset? cursor;
  final List<_LowerIndicatorPane> lowerPanes;

  @override
  void paint(Canvas canvas, Size size) {
    final plot = pane.plot;
    final grid = Paint()..color = AppTheme.border;
    final latest = pane.candles.last.close;
    final latestY = pane.y(latest).clamp(plot.top, plot.bottom).toDouble();
    final guide = Paint()..color = AppTheme.textMuted.withValues(alpha: .55);
    for (var i = 0; i <= 4; i++) {
      final y = plot.top + plot.height * i / 4;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
      // The latest-close tag takes precedence over a nearby axis label.
      if ((y - latestY).abs() < 16) continue;
      _label(canvas, price(pane.priceAt(y)), Offset(plot.right + 4, y - 7));
    }
    canvas.drawLine(plot.topRight, plot.bottomRight, grid);

    canvas.save();
    canvas.clipRect(plot);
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
    canvas.restore();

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

    for (final lower in lowerPanes) {
      lower.paint(canvas, grid, guide, cursor);
    }

    final dateY = lowerPanes.isEmpty ? plot.bottom + 25 : size.height - 20;
    final dates = trendDateLabels(
      [for (final candle in pane.visible) candle.time],
      maxLabels: math.max(1, plot.width ~/ 72),
      tradingDays: true,
    );
    for (final (index, label) in dates) {
      _label(
        canvas,
        label,
        Offset(pane.x(pane.first + index) - 22, dateY),
        minX: plot.left,
        maxX: plot.right,
      );
    }

    _dash(
      canvas,
      Offset(plot.left, latestY),
      Offset(plot.right, latestY),
      guide,
    );
    _label(canvas, price(latest), Offset(plot.right, latestY - 8), tag: true);

    if (cursor case final point?) {
      final index = pane.indexAt(point.dx);
      final x = pane.x(index).clamp(plot.left, plot.right).toDouble();
      _dash(canvas, Offset(x, plot.top), Offset(x, plot.bottom), guide);
      if (plot.contains(point)) {
        _dash(
          canvas,
          Offset(plot.left, point.dy),
          Offset(plot.right, point.dy),
          guide,
        );
        _label(
          canvas,
          price(pane.priceAt(point.dy)),
          Offset(plot.right, point.dy - 8),
          tag: true,
        );
      }
      _label(
        canvas,
        pane.candles[index].time.toIso8601String().split('T').first,
        Offset(x - 24, dateY - 1),
        minX: plot.left,
        maxX: plot.right,
        tag: true,
      );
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
  bool tag = false,
}) {
  final text = TextPainter(
    text: TextSpan(
      text: label,
      style: AppTheme.textTheme.labelSmall?.copyWith(
        color: tag ? AppTheme.text : AppTheme.textMuted,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  final width = text.width + (tag ? 8 : 0);
  final offset = Offset(
    origin.dx.clamp(minX, math.max(minX, maxX - width)).toDouble(),
    origin.dy,
  );
  if (tag) {
    canvas.drawRect(
      offset & Size(width, text.height + 2),
      Paint()..color = AppTheme.surfaceHover,
    );
  }
  text.paint(canvas, offset + (tag ? const Offset(4, 1) : Offset.zero));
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
