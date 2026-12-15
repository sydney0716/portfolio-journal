import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../theme/app_theme.dart';
import 'allocation_bar.dart';

class AllocationPie extends StatelessWidget {
  const AllocationPie({super.key, required this.snapshot});

  final PortfolioSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final krwRate = ExchangeRateHelper.rateFor('KRW', snapshot.exchangeRates);
    final values = <AllocationValue>[
      for (final holding in snapshot.holdings)
        (
          name: holding.asset.name.trim().isEmpty
              ? holding.asset.ticker
              : holding.asset.name,
          value: holding.marketValueInBase(snapshot.exchangeRates) / krwRate,
          isCash: false,
        ),
      (name: 'Cash', value: snapshot.cashBalance / krwRate, isCash: true),
    ];
    // The denominator matches the drawable slices, including positive cash.
    final total = values.fold<double>(
      0,
      (sum, entry) => sum + math.max(0, entry.value),
    );
    final segments = allocationSegments(values, total, keepCashSeparate: true);
    if (segments.isEmpty) return const SizedBox.shrink();

    final slices = segments.where((segment) => segment.value > 0).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppTheme.space12,
      children: [
        Text('Allocation', style: Theme.of(context).textTheme.titleMedium),
        if (slices.isNotEmpty)
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 208),
              child: AspectRatio(
                aspectRatio: 1,
                child: CustomPaint(painter: _PiePainter(slices, total)),
              ),
            ),
          ),
        AllocationLegend(segments: segments, total: total, currency: 'KRW'),
      ],
    );
  }
}

class _PiePainter extends CustomPainter {
  const _PiePainter(this.slices, this.total);

  final List<AllocationSegment> slices;
  final double total;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final paint = Paint();
    if (slices.length == 1) {
      canvas.drawCircle(
        bounds.center,
        size.shortestSide / 2,
        paint..color = slices.single.color,
      );
      return;
    }

    var start = -math.pi / 2;
    final separators = Path();
    for (final slice in slices) {
      final sweep = slice.value / total * 2 * math.pi;
      canvas.drawArc(bounds, start, sweep, true, paint..color = slice.color);
      final edge =
          bounds.center + Offset.fromDirection(start, size.shortestSide / 2);
      separators
        ..moveTo(bounds.center.dx, bounds.center.dy)
        ..lineTo(edge.dx, edge.dy);
      start += sweep;
    }
    canvas.drawPath(
      separators,
      Paint()
        ..color = AppTheme.background
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _PiePainter oldDelegate) =>
      total != oldDelegate.total || !listEquals(slices, oldDelegate.slices);
}
