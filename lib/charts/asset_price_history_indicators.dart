part of 'asset_price_history_chart.dart';

class _IndicatorLegend extends StatelessWidget {
  const _IndicatorLegend({required this.series, required this.index});

  final IndicatorSeries series;
  final int index;

  @override
  Widget build(BuildContext context) {
    final kind = series.indicator.kind;
    final style = Theme.of(context).textTheme.labelSmall;
    final label = series.indicator.label;
    String format(double? value) => value == null
        ? '–'
        : kind == ChartIndicatorKind.obv
        ? formatCompactNumber(value)
        : formatNumber(
            value,
            decimals: kind.isOverlay && value.abs() >= 1000 ? 0 : 2,
          );

    if (kind == ChartIndicatorKind.superTrend) {
      final active = series.lines.indexWhere((line) => line[index] != null);
      return Text(
        '$label  ${active < 0 ? '–' : format(series.lines[active][index])}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style?.copyWith(
          color: active < 0
              ? series.color
              : _indicatorLineColor(series, active),
        ),
      );
    }

    final lineLabels = _indicatorLineLabels(kind);
    if (lineLabels.isNotEmpty) {
      return Text.rich(
        TextSpan(
          text: label,
          children: [
            for (final (i, name) in lineLabels.indexed)
              TextSpan(
                text: '  $name ${format(series.lines[i][index])}',
                style: TextStyle(color: _indicatorLineColor(series, i)),
              ),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style?.copyWith(color: AppTheme.textMuted),
      );
    }

    final values = series.valuesAt(index).map(format);
    final separator = kind.isBand ? ' / ' : '  ';
    return Text(
      '$label  ${values.join(separator)}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style?.copyWith(color: series.color),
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
    if (_kind == ChartIndicatorKind.rsi || _kind == ChartIndicatorKind.mfi) {
      _min = 0;
      _max = 100;
      return;
    }
    var min = _fitsValues ? double.infinity : 0.0;
    var max = _fitsValues
        ? double.negativeInfinity
        : _kind == ChartIndicatorKind.kdj
        ? 100.0
        : 0.0;
    for (var i = time.first; i < time.first + time.visible.length; i++) {
      for (final value in series.valuesAt(i)) {
        if (value == null) continue;
        min = math.min(min, value);
        max = math.max(max, value);
      }
    }
    if (!min.isFinite) {
      _min = 0;
      _max = 1;
      return;
    }
    final padding = min == max
        ? (min == 0 ? 1.0 : min.abs() * .1)
        : (max - min) * .1;
    switch (_kind) {
      case ChartIndicatorKind.kdj:
        _min = min < 0 ? min - padding : 0;
        _max = max > 100 ? max + padding : 100;
      case ChartIndicatorKind.dmi:
        _min = 0;
        _max = max + padding;
      default:
        _min = min - padding;
        _max = max + padding;
    }
  }

  static const height = 120.0;
  final _PricePane time;
  final IndicatorSeries series;
  final double top;
  final Rect plot;
  late final double _min;
  late final double _max;

  ChartIndicatorKind get _kind => series.indicator.kind;
  bool get _fitsValues =>
      _kind == ChartIndicatorKind.atr || _kind == ChartIndicatorKind.obv;
  double _y(double value) =>
      plot.bottom - (value - _min) / (_max - _min) * plot.height;

  String _format(double value) => _kind == ChartIndicatorKind.obv
      ? formatCompactNumber(value)
      : formatNumber(value);

  _ChartAxis axis(Offset? pointer) {
    final ticks = switch (_kind) {
      ChartIndicatorKind.rsi => [0.0, 30.0, 70.0, 100.0],
      ChartIndicatorKind.mfi ||
      ChartIndicatorKind.kdj => [_min, 20.0, 80.0, _max],
      ChartIndicatorKind.macd => [_min, 0.0, _max],
      _ => [_min, (_min + _max) / 2, _max],
    };
    return _ChartAxis(
      plot,
      ticks: [
        for (final value in ticks)
          (
            y: _y(value),
            label: switch (_kind) {
              ChartIndicatorKind.rsi ||
              ChartIndicatorKind.mfi ||
              ChartIndicatorKind.kdj => formatNumber(value, decimals: 0),
              _ => _format(value),
            },
          ),
      ],
      series: _seriesTags(series, _y, _format).toList(),
      crosshair: pointer != null && plot.contains(pointer)
          ? (
              y: pointer.dy,
              label: _format(
                _max - (pointer.dy - plot.top) / plot.height * (_max - _min),
              ),
            )
          : null,
    );
  }

  void paint(Canvas canvas, Paint grid) {
    canvas.drawLine(Offset(0, top), Offset(plot.right + 76, top), grid);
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
  }
}

List<String> _indicatorLineLabels(ChartIndicatorKind kind) => switch (kind) {
  ChartIndicatorKind.kdj => const ['K', 'D', 'J'],
  ChartIndicatorKind.dmi => const ['ADX', '+DI', '−DI'],
  _ => const [],
};

Color _indicatorLineColor(IndicatorSeries series, int lineIndex) =>
    switch (series.indicator.kind) {
      ChartIndicatorKind.superTrend =>
        lineIndex == 0 ? AppTheme.positive : AppTheme.negative,
      ChartIndicatorKind.kdj || ChartIndicatorKind.dmi =>
        AppTheme.chartPalette[(lineIndex * 2) % AppTheme.chartPalette.length],
      ChartIndicatorKind.macd when lineIndex == 1 => Color.lerp(
        series.color,
        AppTheme.text,
        .65,
      )!,
      _ => series.color,
    };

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
    paint.color = _indicatorLineColor(series, lineIndex);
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
