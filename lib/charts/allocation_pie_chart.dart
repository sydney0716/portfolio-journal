import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/formatters.dart';

class AllocationPieItem {
  const AllocationPieItem({
    required this.id,
    required this.label,
    required this.value,
    this.selectable = true,
  });

  final String id;
  final String label;
  final double value;
  final bool selectable;
}

class AllocationPieChart extends StatelessWidget {
  const AllocationPieChart({
    super.key,
    required this.allocations,
    this.items = const [],
    this.onAllocationSelected,
  });

  final Map<String, double> allocations;
  final List<AllocationPieItem> items;
  final ValueChanged<String>? onAllocationSelected;

  @override
  Widget build(BuildContext context) {
    final entries =
        (items.isNotEmpty
                ? items
                : [
                    for (final entry in allocations.entries)
                      AllocationPieItem(
                        id: entry.key,
                        label: entry.key,
                        value: entry.value,
                      ),
                  ])
            .where((entry) => entry.value > 0)
            .toList()
          ..sort((a, b) {
            final valueCompare = b.value.compareTo(a.value);
            if (valueCompare != 0) return valueCompare;
            final labelCompare = a.label.compareTo(b.label);
            if (labelCompare != 0) return labelCompare;
            return a.id.compareTo(b.id);
          });
    final total = entries.fold<double>(0, (sum, entry) => sum + entry.value);
    final hasSelectableEntries = entries.any((entry) => entry.selectable);
    const colors = AppTheme.chartPalette;

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : 560.0;
        final compact = availableWidth < 520;
        final chartSize = compact
            ? math.max(112.0, math.min(170.0, availableWidth * 0.42))
            : math.min(availableWidth, 220).toDouble();
        final gap = compact ? AppTheme.space16 : AppTheme.space24;
        final centerLabelSize = chartSize * 0.48;
        final chart = Semantics(
          button: onAllocationSelected != null && hasSelectableEntries,
          label: onAllocationSelected == null || !hasSelectableEntries
              ? 'Portfolio allocation chart'
              : 'Portfolio allocation chart. Select an asset segment for details.',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: onAllocationSelected == null || !hasSelectableEntries
                ? null
                : (details) {
                    final selected = _allocationAt(
                      details.localPosition,
                      chartSize,
                      entries,
                    );
                    if (selected?.selectable == true) {
                      onAllocationSelected!(selected!.id);
                    }
                  },
            child: SizedBox(
              width: chartSize,
              height: chartSize,
              child: CustomPaint(
                key: const ValueKey('allocation-pie-chart-canvas'),
                painter: _PiePainter(entries: entries, colors: colors),
                child: Center(
                  child: SizedBox.square(
                    dimension: centerLabelSize,
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          formatCompactCurrency(total),
                          maxLines: 1,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final legend = _AllocationLegend(
          entries: entries,
          colors: colors,
          total: total,
          onAllocationSelected: onAllocationSelected,
        );

        return SizedBox(
          width: double.infinity,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              chart,
              SizedBox(width: gap),
              Expanded(child: legend),
            ],
          ),
        );
      },
    );
  }
}

class _AllocationLegend extends StatelessWidget {
  const _AllocationLegend({
    required this.entries,
    required this.colors,
    required this.total,
    required this.onAllocationSelected,
  });

  final List<AllocationPieItem> entries;
  final List<Color> colors;
  final double total;
  final ValueChanged<String>? onAllocationSelected;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var index = 0; index < entries.length; index++)
          Semantics(
            button: onAllocationSelected != null && entries[index].selectable,
            label:
                '${entries[index].label}, ${total == 0 ? '0.0%' : formatPercent(entries[index].value / total)} allocation',
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: Key('allocation-legend-${entries[index].id}'),
                onTap:
                    onAllocationSelected == null || !entries[index].selectable
                    ? null
                    : () => onAllocationSelected!(entries[index].id),
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                child: Padding(
                  padding: const EdgeInsets.only(
                    bottom: AppTheme.space8,
                    top: AppTheme.space4,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        color: colors[index % colors.length],
                      ),
                      const SizedBox(width: AppTheme.space8),
                      Expanded(
                        child: Text(
                          entries[index].label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyMedium,
                        ),
                      ),
                      Text(
                        total == 0
                            ? '0.0%'
                            : formatPercent(entries[index].value / total),
                        style: textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

AllocationPieItem? _allocationAt(
  Offset position,
  double chartSize,
  List<AllocationPieItem> entries,
) {
  final total = entries.fold<double>(0, (sum, entry) => sum + entry.value);
  if (total <= 0) return null;

  final center = Offset(chartSize / 2, chartSize / 2);
  final delta = position - center;
  final radius = delta.distance;
  if (radius < chartSize * 0.32 || radius > chartSize / 2) return null;

  var angle = math.atan2(delta.dy, delta.dx) + math.pi / 2;
  if (angle < 0) angle += math.pi * 2;
  var cursor = 0.0;
  for (final entry in entries) {
    cursor += (entry.value / total) * math.pi * 2;
    if (angle <= cursor) return entry;
  }
  return entries.last;
}

class _PiePainter extends CustomPainter {
  _PiePainter({required this.entries, required this.colors});

  final List<AllocationPieItem> entries;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final total = entries.fold<double>(0, (sum, entry) => sum + entry.value);
    if (total == 0) return;
    final rect = Offset.zero & size;
    final center = rect.center;
    final outerRect = rect.deflate(2);
    final innerRadius = size.width * 0.32;
    final innerRect = Rect.fromCircle(center: center, radius: innerRadius);
    final paint = Paint()..style = PaintingStyle.fill;
    var startAngle = -math.pi / 2;
    for (var index = 0; index < entries.length; index++) {
      final sweep = (entries[index].value / total) * math.pi * 2;
      final gap = entries.length <= 1 ? 0.0 : math.min(0.012, sweep * 0.35);
      final segmentStart = startAngle + gap / 2;
      final segmentSweep = math.max(0.001, sweep - gap);
      final segmentEnd = segmentStart + segmentSweep;
      paint.color = colors[index % colors.length];
      final path = Path()
        ..moveTo(
          center.dx + math.cos(segmentStart) * outerRect.width / 2,
          center.dy + math.sin(segmentStart) * outerRect.height / 2,
        )
        ..arcTo(outerRect, segmentStart, segmentSweep, false)
        ..lineTo(
          center.dx + math.cos(segmentEnd) * innerRadius,
          center.dy + math.sin(segmentEnd) * innerRadius,
        )
        ..arcTo(innerRect, segmentEnd, -segmentSweep, false)
        ..close();
      canvas.drawPath(path, paint);
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _PiePainter oldDelegate) {
    return oldDelegate.entries != entries;
  }
}
