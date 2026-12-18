part of 'asset_price_history_chart.dart';

class _IndicatorLegend extends StatelessWidget {
  const _IndicatorLegend({required this.series, required this.index});

  final IndicatorSeries series;
  final int index;

  @override
  Widget build(BuildContext context) {
    final overlay = series.indicator.kind.isOverlay;
    final values = [
      for (final value in series.valuesAt(index))
        value == null
            ? '–'
            : formatNumber(
                value,
                decimals: overlay && value.abs() >= 1000 ? 0 : 2,
              ),
    ];
    final separator = series.indicator.kind == ChartIndicatorKind.bollingerBands
        ? ' / '
        : '  ';
    return Text(
      '${series.indicator.label}  ${values.join(separator)}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(
        context,
      ).textTheme.labelSmall?.copyWith(color: series.color),
    );
  }
}

class _LowerIndicatorPane {
  _LowerIndicatorPane(
    this.time,
    this.series, {
    required this.top,
    required bool isLast,
  }) : plot = Rect.fromLTRB(
         time.plot.left,
         top + 28,
         time.plot.right,
         top + height - (isLast ? 28 : 10),
       ) {
    if (_isRsi) {
      _min = 0;
      _max = 100;
      return;
    }
    var min = 0.0;
    var max = 0.0;
    for (var i = time.first; i < time.first + time.visible.length; i++) {
      for (final value in series.valuesAt(i)) {
        if (value == null) continue;
        min = math.min(min, value);
        max = math.max(max, value);
      }
    }
    final padding = min == max ? 1.0 : (max - min) * .1;
    _min = min - padding;
    _max = max + padding;
  }

  static const height = 120.0;
  final _PricePane time;
  final IndicatorSeries series;
  final double top;
  final Rect plot;
  late final double _min;
  late final double _max;

  bool get _isRsi => series.indicator.kind == ChartIndicatorKind.rsi;
  double _y(double value) =>
      plot.bottom - (value - _min) / (_max - _min) * plot.height;

  void paint(Canvas canvas, Paint grid, Paint guide, Offset? pointer) {
    canvas.drawLine(Offset(0, top), Offset(plot.right + 76, top), grid);
    canvas.drawLine(plot.topRight, plot.bottomRight, grid);
    final ticks = _isRsi ? [0.0, 30.0, 70.0, 100.0] : [_min, 0.0, _max];
    for (final value in ticks) {
      final y = _y(value);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
      _label(
        canvas,
        formatNumber(value, decimals: _isRsi ? 0 : 2),
        Offset(plot.right + 4, y - 7),
      );
    }

    canvas.save();
    canvas.clipRect(plot);
    if (series.histogram case final histogram?) {
      final zero = _y(0);
      final width = (time.slot * .62).clamp(.5, 12).toDouble();
      for (var i = time.first; i < time.first + time.visible.length; i++) {
        final value = histogram[i];
        if (value == null || value == 0) continue;
        final y = _y(value);
        canvas.drawRect(
          Rect.fromLTWH(
            time.x(i) - width / 2,
            math.min(y, zero),
            width,
            (y - zero).abs(),
          ),
          Paint()..color = AppTheme.changeColor(value).withValues(alpha: .72),
        );
      }
    }
    _paintIndicatorLines(canvas, time, series, _y);
    canvas.restore();

    if (pointer != null) {
      final x = time.x(time.indexAt(pointer.dx));
      _dash(canvas, Offset(x, plot.top), Offset(x, plot.bottom), guide);
      if (plot.contains(pointer)) {
        final value =
            _max - (pointer.dy - plot.top) / plot.height * (_max - _min);
        _dash(
          canvas,
          Offset(plot.left, pointer.dy),
          Offset(plot.right, pointer.dy),
          guide,
        );
        _label(
          canvas,
          formatNumber(value),
          Offset(plot.right, pointer.dy - 8),
          tag: true,
        );
      }
    }
  }
}

void _paintIndicatorLines(
  Canvas canvas,
  _PricePane time,
  IndicatorSeries series,
  double Function(double) y,
) {
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.2;
  for (final (lineIndex, values) in series.lines.indexed) {
    paint.color = lineIndex == 1 && series.histogram != null
        ? Color.lerp(series.color, AppTheme.text, .65)!
        : series.color;
    final path = Path();
    var drawing = false;
    // Include adjacent samples so strokes reach the viewport edges.
    final first = math.max(0, time.first - 1);
    final end = math.min(values.length, time.first + time.visible.length + 1);
    for (var i = first; i < end; i++) {
      final value = values[i];
      if (value == null) {
        drawing = false;
      } else if (drawing) {
        path.lineTo(time.x(i), y(value));
      } else {
        path.moveTo(time.x(i), y(value));
        drawing = true;
      }
    }
    canvas.drawPath(path, paint);
  }
}

void _paintBand(Canvas canvas, _PricePane time, IndicatorSeries series) {
  final upper = series.lines.first;
  final lower = series.lines.last;
  final first = math.max(0, time.first - 1);
  final end = math.min(upper.length, time.first + time.visible.length + 1);
  final start = Iterable<int>.generate(
    end - first,
    (i) => first + i,
  ).where((i) => upper[i] != null).firstOrNull;
  if (start == null) return;
  final path = Path()..moveTo(time.x(start), time.y(upper[start]!));
  for (var i = start + 1; i < end; i++) {
    path.lineTo(time.x(i), time.y(upper[i]!));
  }
  for (var i = end - 1; i >= start; i--) {
    path.lineTo(time.x(i), time.y(lower[i]!));
  }
  canvas.drawPath(
    path..close(),
    Paint()..color = series.color.withValues(alpha: .10),
  );
}
