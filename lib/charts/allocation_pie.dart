import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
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
      for (final cash in snapshot.cashBalances.entries)
        (
          name: 'Cash (${cash.key})',
          value:
              cash.value *
              ExchangeRateHelper.rateFor(cash.key, snapshot.exchangeRates) /
              krwRate,
          isCash: true,
        ),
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
                child: _Pie(slices: slices, total: total),
              ),
            ),
          ),
        AllocationLegend(segments: segments, total: total),
      ],
    );
  }
}

class _Pie extends StatefulWidget {
  const _Pie({required this.slices, required this.total});

  final List<AllocationSegment> slices;
  final double total;

  @override
  State<_Pie> createState() => _PieState();
}

class _PieState extends State<_Pie> {
  Offset? _pointer;

  AllocationSegment? _sliceAt(Offset position, Size size) {
    final offset = position - size.center(Offset.zero);
    if (offset.distance > size.shortestSide / 2) return null;
    // Slices run clockwise from the top.
    final angle = (offset.direction + math.pi / 2) % (2 * math.pi);
    var end = 0.0;
    for (final slice in widget.slices) {
      end += slice.value / widget.total * 2 * math.pi;
      if (angle < end) return slice;
    }
    return widget.slices.last;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final pointer = _pointer;
        final slice = pointer == null ? null : _sliceAt(pointer, size);
        return MouseRegion(
          onHover: (event) => setState(() => _pointer = event.localPosition),
          onExit: (_) => setState(() => _pointer = null),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (event) =>
                setState(() => _pointer = event.localPosition),
            child: Stack(
              clipBehavior: Clip.none,
              fit: StackFit.expand,
              children: [
                CustomPaint(painter: _PiePainter(widget.slices, widget.total)),
                if (slice != null)
                  CustomSingleChildLayout(
                    delegate: _LabelLayout(pointer!),
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.all(AppTheme.space8),
                        decoration: BoxDecoration(
                          color: AppTheme.surface,
                          border: Border.all(color: AppTheme.border),
                          borderRadius: BorderRadius.circular(
                            AppTheme.radiusSmall,
                          ),
                        ),
                        child: Text(
                          '${slice.name}  ${formatPercent(slice.value / widget.total)}',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Centers the label below the pointer, within the width of the pie.
class _LabelLayout extends SingleChildLayoutDelegate {
  const _LabelLayout(this.pointer);

  final Offset pointer;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: constraints.maxWidth);

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    (pointer.dx - childSize.width / 2).clamp(0, size.width - childSize.width),
    pointer.dy + AppTheme.space16,
  );

  @override
  bool shouldRelayout(_LabelLayout oldDelegate) =>
      pointer != oldDelegate.pointer;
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
