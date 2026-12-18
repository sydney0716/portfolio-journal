import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../accounting/performance_history.dart';
import '../models/asset_price_history.dart';
import '../models/performance_market_history.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

const _ranges = {
  MarketHistoryRange.oneMonth: 1,
  MarketHistoryRange.threeMonths: 3,
  MarketHistoryRange.sixMonths: 6,
  MarketHistoryRange.oneYear: 12,
  MarketHistoryRange.all: null,
};

final _labels = [
  'Portfolio',
  ...PerformanceBenchmark.values.map((b) => b.label),
];

class AssetTrendChart extends StatefulWidget {
  const AssetTrendChart({super.key, required this.history});

  final PerformanceHistory history;

  @override
  State<AssetTrendChart> createState() => _AssetTrendChartState();
}

class _AssetTrendChartState extends State<AssetTrendChart> {
  var _range = MarketHistoryRange.threeMonths;
  final _hidden = <int>{};
  int? _selected;
  late var _trend = _points();

  @override
  void didUpdateWidget(AssetTrendChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.history != widget.history) {
      _selected = null;
      _trend = _points();
    }
  }

  List<_TrendPoint> _points() {
    final days = widget.history.days;
    final months = _ranges[_range];
    final end = days.last.date;
    final firstOfMonth = DateTime.utc(end.year, end.month - (months ?? 0));
    final lastDay = DateTime.utc(firstOfMonth.year, firstOfMonth.month + 1, 0);
    final cutoff = months == null
        ? days.first.date
        : DateTime.utc(
            firstOfMonth.year,
            firstOfMonth.month,
            math.min(end.day, lastDay.day),
          );

    var factor = 1.0;
    final benchmarkBases = <PerformanceBenchmark, double>{};
    return [
      for (final (index, day)
          in days.skipWhile((day) => day.date.isBefore(cutoff)).indexed)
        (
          day: day,
          returns: [
            // All includes the first day, so it ends at the Total return rate.
            (factor *= index == 0 && months != null ? 1.0 : day.factor) - 1,
            for (final benchmark in PerformanceBenchmark.values)
              if (day.benchmarkValues[benchmark] case final value?)
                value / benchmarkBases.putIfAbsent(benchmark, () => value) - 1
              else
                null,
          ],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final points = _trend;
    final visible = [
      for (var i = 0; i < _labels.length; i++)
        if (!_hidden.contains(i)) i,
    ];
    final selected = _selected;
    final detail = selected == null ? null : points[selected];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: AppTheme.space8,
          children: [
            for (final range in _ranges.keys)
              ChoiceChip(
                label: Text(range.buttonLabel),
                selected: _range == range,
                showCheckmark: false,
                onSelected: (_) => setState(() {
                  _range = range;
                  _selected = null;
                  _trend = _points();
                }),
              ),
          ],
        ),
        const SizedBox(height: AppTheme.space8),
        SizedBox(
          height: 216,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final axisStyle = theme.labelSmall!;
              final left = _textWidth('−100.0%', axisStyle) + AppTheme.space8;
              final right =
                  _textWidth('00/00', axisStyle) / 2 + AppTheme.space4;
              final plotWidth = math.max(
                1.0,
                constraints.maxWidth - left - right,
              );
              void select(Offset position) {
                final ratio = ((position.dx - left) / plotWidth).clamp(0, 1);
                final index = (ratio * (points.length - 1)).round();
                if (index != _selected) setState(() => _selected = index);
              }

              return MouseRegion(
                onHover: (event) => select(event.localPosition),
                onExit: (_) => setState(() => _selected = null),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (event) => select(event.localPosition),
                  onHorizontalDragUpdate: (event) =>
                      select(event.localPosition),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CustomPaint(
                        key: const Key('asset-trend-plot'),
                        painter: _TrendPainter(
                          points: points,
                          visible: visible,
                          selected: selected,
                          axisStyle: axisStyle,
                          left: left,
                          plotWidth: plotWidth,
                        ),
                      ),
                      if (detail != null)
                        Positioned(
                          top: AppTheme.space4,
                          left: selected! >= points.length / 2 ? left : null,
                          right: selected < points.length / 2 ? right : null,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: AppTheme.surface,
                                border: Border.all(color: AppTheme.border),
                                borderRadius: BorderRadius.circular(
                                  AppTheme.radiusSmall,
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(AppTheme.space8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${_fullDate(detail.day.date)}  ${formatCurrency(detail.day.value)}',
                                      style: theme.labelMedium,
                                    ),
                                    for (final i in visible)
                                      Text(
                                        '${_labels[i]}  ${_returnLabel(detail.returns[i])}',
                                        style: theme.labelMedium?.copyWith(
                                          color: AppTheme.chartPalette[i],
                                        ),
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
              );
            },
          ),
        ),
        const SizedBox(height: AppTheme.space8),
        Wrap(
          spacing: AppTheme.space12,
          runSpacing: AppTheme.space4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _legendEntry(0, points.last.returns[0], theme),
            for (var i = 1; i < _labels.length; i++)
              FilterChip(
                label: _legendEntry(i, points.last.returns[i], theme),
                selected: !_hidden.contains(i),
                showCheckmark: false,
                onSelected: (shown) => setState(() {
                  if (shown) {
                    _hidden.remove(i);
                  } else {
                    _hidden.add(i);
                  }
                }),
              ),
          ],
        ),
      ],
    );
  }

  Widget _legendEntry(int index, double? rate, TextTheme theme) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: AppTheme.space8,
        height: 2,
        color: _hidden.contains(index)
            ? AppTheme.textSubtle
            : AppTheme.chartPalette[index],
      ),
      const SizedBox(width: AppTheme.space4),
      Text(
        '${_labels[index]}  ${_returnLabel(rate)}',
        style: theme.labelMedium,
      ),
    ],
  );
}

typedef _TrendPoint = ({PerformanceDay day, List<double?> returns});

String _returnLabel(double? rate) =>
    rate == null ? '—' : formatSignedPercent(rate, decimals: 1);

String _fullDate(DateTime day) => day.toIso8601String().split('T').first;

const _months = [
  ...['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun'],
  ...['Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'],
];

/// Labels Mondays in short ranges and month starts in longer ones. The year
/// appears on the first month label and wherever it changes.
List<(int, String)> trendDateLabels(
  List<DateTime> days, {
  required int maxLabels,
  bool tradingDays = false,
}) {
  final short = days.length <= 100;
  for (final step in short ? const [1, 2, 4] : const [1, 2, 3, 6, 12, 24]) {
    final ticks = <int>[];
    for (final (index, day) in days.indexed) {
      final previousDay = index == 0 ? null : days[index - 1];
      if (short) {
        final previous = ticks.lastOrNull;
        final isMonday = day.weekday == DateTime.monday;
        final opensWeek =
            tradingDays &&
            previousDay != null &&
            day.difference(previousDay).inDays > day.weekday - 1;
        if ((isMonday || opensWeek) &&
            (previous == null ||
                (tradingDays
                        ? day.difference(days[previous]).inDays
                        : index - previous) >=
                    step * 7)) {
          ticks.add(index);
        }
      } else {
        final opensMonth =
            day.day == 1 ||
            (tradingDays &&
                previousDay != null &&
                previousDay.month != day.month);
        if (opensMonth && (day.year * 12 + day.month - 1) % step == 0) {
          ticks.add(index);
        }
      }
    }
    if (ticks.length > maxLabels) continue;
    if (ticks.isEmpty) break;
    int? year;
    return [
      for (final index in ticks)
        (
          index,
          _dateLabel(
            days[index],
            short: short,
            first: year == null,
            newYear: year != (year = days[index].year),
          ),
        ),
    ];
  }
  return days.isEmpty ? const [] : [(0, _fullDate(days.first))];
}

String _dateLabel(
  DateTime day, {
  required bool short,
  required bool first,
  required bool newYear,
}) {
  if (short) {
    final label = '${day.month}/${day.day}';
    return newYear && !first ? '${day.year}/$label' : label;
  }
  if (!newYear) return _months[day.month - 1];
  return day.month == 1
      ? '${day.year}'
      : '${_months[day.month - 1]} ${day.year}';
}

double _textWidth(String text, TextStyle style) => _axisText(text, style).width;

TextPainter _axisText(String text, TextStyle style) => TextPainter(
  text: TextSpan(text: text, style: style),
  textDirection: TextDirection.ltr,
)..layout();

class _TrendPainter extends CustomPainter {
  const _TrendPainter({
    required this.points,
    required this.visible,
    required this.selected,
    required this.axisStyle,
    required this.left,
    required this.plotWidth,
  });

  final List<_TrendPoint> points;
  final List<int> visible;
  final int? selected;
  final TextStyle axisStyle;
  final double left;
  final double plotWidth;

  @override
  void paint(Canvas canvas, Size size) {
    var low = 0.0;
    var high = 0.0;
    for (final point in points) {
      for (final i in visible) {
        if (point.returns[i] case final value?) {
          low = math.min(low, value);
          high = math.max(high, value);
        }
      }
    }
    if (high - low < 0.02) {
      low -= 0.01;
      high += 0.01;
    }
    // Round the axis outward so zero is a labelled gridline.
    final scale = (high - low) / 4;
    final magnitude = math.pow(10, (math.log(scale) / math.ln10).floor());
    final step =
        magnitude *
        [1, 2, 5, 10].firstWhere((multiple) => multiple * magnitude >= scale);
    final firstTick = (low / step).floor();
    final lastTick = (high / step).ceil();
    low = firstTick * step.toDouble();
    high = lastTick * step.toDouble();

    const top = AppTheme.space12;
    final bottom = size.height - AppTheme.space24;
    double x(int index) =>
        left + index * plotWidth / math.max(1, points.length - 1);
    double y(double value) =>
        top + (high - value) * (bottom - top) / (high - low);
    final grid = Paint();
    for (var tick = firstTick; tick <= lastTick; tick++) {
      final rate = tick * step.toDouble();
      final dy = y(rate);
      grid.color = tick == 0 ? AppTheme.borderStrong : AppTheme.border;
      canvas.drawLine(Offset(left, dy), Offset(left + plotWidth, dy), grid);
      final label = _axisText(_returnLabel(rate), axisStyle);
      label.paint(
        canvas,
        Offset(left - label.width - AppTheme.space4, dy - label.height / 2),
      );
    }

    final dateLabels = trendDateLabels([
      for (final point in points) point.day.date,
    ], maxLabels: plotWidth ~/ 72);
    for (final (index, text) in dateLabels) {
      final label = _axisText(text, axisStyle);
      final dx = math.max(
        0.0,
        math.min(x(index) - label.width / 2, size.width - label.width),
      );
      label.paint(canvas, Offset(dx, bottom + AppTheme.space4));
    }

    if (selected case final index?) {
      canvas.drawLine(
        Offset(x(index), top),
        Offset(x(index), bottom),
        Paint()..color = AppTheme.borderStrong,
      );
    }
    // Draw the portfolio last so it stays visible when curves coincide.
    for (final series in visible.reversed) {
      final path = Path();
      final paint = Paint()
        ..color = AppTheme.chartPalette[series]
        ..strokeWidth = series == 0 ? 2 : 1
        ..style = PaintingStyle.stroke;
      Offset? start;
      var count = 0;
      for (final (index, point) in points.indexed) {
        final value = point.returns[series];
        if (value == null) continue;
        final offset = Offset(x(index), y(value));
        if (start == null) {
          start = offset;
          path.moveTo(offset.dx, offset.dy);
        } else {
          path.lineTo(offset.dx, offset.dy);
        }
        count++;
      }
      canvas.drawPath(path, paint);
      final marker = selected == null
          ? (count == 1 ? start : null)
          : switch (points[selected!].returns[series]) {
              final value? => Offset(x(selected!), y(value)),
              null => null,
            };
      if (marker != null) {
        canvas.drawCircle(marker, 2.5, paint..style = PaintingStyle.fill);
      }
    }
  }

  @override
  bool shouldRepaint(_TrendPainter oldDelegate) => true;
}
