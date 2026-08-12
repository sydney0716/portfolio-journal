import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

class AssetPriceHistoryChart extends StatelessWidget {
  const AssetPriceHistoryChart({
    super.key,
    required this.history,
    required this.height,
  });

  final AssetPriceHistory history;
  final double height;

  @override
  Widget build(BuildContext context) {
    final showWarning =
        history.freshness.isProblem || history.failedSymbols.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          label:
              '${history.asset.ticker} daily candle chart, ${history.candles.length} candles.',
          child: Container(
            key: const Key('asset-candle-chart'),
            height: height,
            width: double.infinity,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: AppTheme.surface,
              border: Border.all(color: AppTheme.border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: CustomPaint(
              painter: _CandlestickChartPainter(history: history),
            ),
          ),
        ),
        const SizedBox(height: 10),
        AssetPriceHistoryMetadata(history: history),
        if (showWarning) ...[
          const SizedBox(height: 8),
          _HistoryFreshnessWarning(history: history),
        ],
      ],
    );
  }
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
    final sourceParts = [
      history.provider ?? history.freshness.source,
      history.providerSymbol,
      history.adjusted ? 'adjusted' : null,
      history.range.label,
    ].whereType<String>().where((value) => value.trim().isNotEmpty).toList();
    final asOf = history.freshness.asOf ?? history.asOf;
    final source = sourceParts.isEmpty ? 'No source' : sourceParts.join(' · ');
    final freshness = [
      history.freshness.status.label,
      if (asOf != null) 'as of ${formatDate(asOf)}',
    ].join(' ');

    return Wrap(
      spacing: 10,
      runSpacing: 4,
      children: [
        Text(
          source,
          key: const Key('asset-history-source'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Text(
          freshness,
          key: const Key('asset-history-freshness'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _HistoryFreshnessWarning extends StatelessWidget {
  const _HistoryFreshnessWarning({required this.history});

  final AssetPriceHistory history;

  @override
  Widget build(BuildContext context) {
    final message =
        history.freshness.message ??
        (history.failedSymbols.isNotEmpty
            ? 'Some provider symbols failed: ${history.failedSymbols.join(', ')}.'
            : 'Price history freshness is ${history.freshness.status.label}.');
    return Row(
      key: const Key('asset-history-stale-warning'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(
          Icons.warning_amber_outlined,
          color: AppTheme.amber,
          size: 18,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
          ),
        ),
      ],
    );
  }
}

class _CandlestickChartPainter extends CustomPainter {
  const _CandlestickChartPainter({required this.history});

  final AssetPriceHistory history;

  @override
  void paint(Canvas canvas, Size size) {
    const axisWidth = 70.0;
    const bottomAxisHeight = 30.0;
    final chart = Rect.fromLTWH(
      12,
      12,
      math.max(40, size.width - axisWidth - 18),
      math.max(40, size.height - bottomAxisHeight - 20),
    );
    final gridPaint = Paint()
      ..color = AppTheme.border.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    final axisPaint = Paint()
      ..color = AppTheme.borderStrong.withValues(alpha: 0.7)
      ..strokeWidth = 1;

    canvas.drawLine(chart.bottomLeft, chart.bottomRight, axisPaint);
    canvas.drawLine(chart.topRight, chart.bottomRight, axisPaint);

    var minPrice = history.candles.first.low;
    var maxPrice = history.candles.first.high;
    for (final candle in history.candles) {
      minPrice = math.min(minPrice, candle.low);
      maxPrice = math.max(maxPrice, candle.high);
    }
    if (minPrice == maxPrice) {
      minPrice = math.max(0.01, minPrice * 0.98);
      maxPrice = maxPrice * 1.02;
    }
    final padding = (maxPrice - minPrice) * 0.08;
    minPrice = math.max(0, minPrice - padding);
    maxPrice += padding;
    final priceSpan = maxPrice - minPrice;

    double yForPrice(double price) {
      return chart.bottom - ((price - minPrice) / priceSpan) * chart.height;
    }

    const horizontalGuides = 4;
    for (var index = 0; index <= horizontalGuides; index++) {
      final t = index / horizontalGuides;
      final y = chart.top + chart.height * t;
      canvas.drawLine(Offset(chart.left, y), Offset(chart.right, y), gridPaint);
      final price = maxPrice - priceSpan * t;
      _paintChartText(
        canvas,
        formatCurrency(price, currency: history.currency),
        Offset(chart.right + 8, y - 8),
        AppTheme.textMuted,
        11,
      );
    }

    final candles = history.candles;
    final slotWidth = chart.width / candles.length;
    final bodyWidth = math.min(10.0, math.max(3.0, slotWidth * 0.55));
    for (var index = 0; index < candles.length; index++) {
      final candle = candles[index];
      final x = chart.left + slotWidth * (index + 0.5);
      final openY = yForPrice(candle.open);
      final closeY = yForPrice(candle.close);
      final highY = yForPrice(candle.high);
      final lowY = yForPrice(candle.low);
      final color = candle.close > candle.open
          ? AppTheme.positive
          : candle.close < candle.open
          ? AppTheme.negative
          : AppTheme.textMuted;
      final wickPaint = Paint()
        ..color = color.withValues(alpha: 0.9)
        ..strokeWidth = 1.2;
      final bodyPaint = Paint()..color = color.withValues(alpha: 0.78);
      canvas.drawLine(Offset(x, highY), Offset(x, lowY), wickPaint);
      final top = math.min(openY, closeY);
      final bottom = math.max(openY, closeY);
      final bodyRect = Rect.fromLTRB(
        x - bodyWidth / 2,
        top,
        x + bodyWidth / 2,
        math.max(bottom, top + 1.5),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(bodyRect, const Radius.circular(1.5)),
        bodyPaint,
      );
    }

    final labelIndexes = <int>{
      0,
      if (candles.length > 2) candles.length ~/ 2,
      candles.length - 1,
    }.toList()..sort();
    for (final index in labelIndexes) {
      final candle = candles[index];
      final x = chart.left + slotWidth * (index + 0.5);
      _paintChartText(
        canvas,
        _shortDate(candle.time),
        Offset(
          (x - 28).clamp(chart.left, chart.right - 56).toDouble(),
          chart.bottom + 9,
        ),
        AppTheme.textMuted,
        11,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CandlestickChartPainter oldDelegate) {
    return oldDelegate.history != history;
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
      ..color = AppTheme.accent.withValues(alpha: 0.28)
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

void _paintChartText(
  Canvas canvas,
  String text,
  Offset offset,
  Color color,
  double size,
) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(color: color, fontSize: size),
    ),
    maxLines: 1,
    textDirection: TextDirection.ltr,
  )..layout();
  painter.paint(canvas, offset);
}

String _shortDate(DateTime date) {
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '$month-$day';
}
