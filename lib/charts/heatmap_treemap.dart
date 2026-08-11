import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class TreemapChart<T> extends StatelessWidget {
  const TreemapChart({
    super.key,
    required this.items,
    required this.valueOf,
    required this.heightForWidth,
    required this.itemBuilder,
  });

  final List<T> items;
  final double Function(T item) valueOf;
  final double Function(double width) heightForWidth;
  final Widget Function(BuildContext context, T item) itemBuilder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 0.0;
        final height = heightForWidth(width);
        final cells = TreemapLayout.build<T>(
          items,
          Rect.fromLTWH(0, 0, width, height),
          valueOf,
        );

        return SizedBox(
          width: double.infinity,
          height: height,
          child: Stack(
            children: [
              for (final cell in cells)
                Positioned.fromRect(
                  rect: cell.rect,
                  child: itemBuilder(context, cell.item),
                ),
            ],
          ),
        );
      },
    );
  }
}

class TreemapCell<T> {
  const TreemapCell({required this.item, required this.rect});

  final T item;
  final Rect rect;
}

class TreemapLayout {
  static List<TreemapCell<T>> build<T>(
    List<T> items,
    Rect bounds,
    double Function(T item) valueOf,
  ) {
    final cells = <TreemapCell<T>>[];
    _split(items, bounds, valueOf, cells);
    return cells;
  }

  static void _split<T>(
    List<T> items,
    Rect bounds,
    double Function(T item) valueOf,
    List<TreemapCell<T>> cells,
  ) {
    if (items.isEmpty || bounds.width <= 0 || bounds.height <= 0) return;
    if (items.length == 1) {
      cells.add(TreemapCell(item: items.single, rect: bounds));
      return;
    }

    final total = items.fold<double>(0, (sum, item) => sum + valueOf(item));
    if (total <= 0) return;

    var runningTotal = 0.0;
    var bestIndex = 1;
    var bestDiff = double.infinity;
    for (var index = 0; index < items.length - 1; index++) {
      runningTotal += valueOf(items[index]);
      final diff = (total / 2 - runningTotal).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestIndex = index + 1;
      }
    }

    final firstItems = items.sublist(0, bestIndex);
    final secondItems = items.sublist(bestIndex);
    final firstTotal = firstItems.fold<double>(
      0,
      (sum, item) => sum + valueOf(item),
    );
    final ratio = firstTotal / total;

    if (bounds.width >= bounds.height) {
      final firstWidth = bounds.width * ratio;
      _split(
        firstItems,
        Rect.fromLTWH(bounds.left, bounds.top, firstWidth, bounds.height),
        valueOf,
        cells,
      );
      _split(
        secondItems,
        Rect.fromLTWH(
          bounds.left + firstWidth,
          bounds.top,
          bounds.width - firstWidth,
          bounds.height,
        ),
        valueOf,
        cells,
      );
    } else {
      final firstHeight = bounds.height * ratio;
      _split(
        firstItems,
        Rect.fromLTWH(bounds.left, bounds.top, bounds.width, firstHeight),
        valueOf,
        cells,
      );
      _split(
        secondItems,
        Rect.fromLTWH(
          bounds.left,
          bounds.top + firstHeight,
          bounds.width,
          bounds.height - firstHeight,
        ),
        valueOf,
        cells,
      );
    }
  }
}

class HeatmapTone {
  const HeatmapTone({required this.color, required this.opacity});

  final Color color;
  final double opacity;

  Color get fill => color.withValues(alpha: opacity);
  Color get border => color.withValues(alpha: 0.72);
}

HeatmapTone heatmapToneForSignedValue(
  double value, {
  double minOpacity = 0.24,
  double maxOpacity = 0.58,
  double maxMagnitude = 0.36,
  double intensity = 1.0,
}) {
  final color = value > 0
      ? AppTheme.positive
      : value < 0
      ? AppTheme.negative
      : AppTheme.textMuted;
  final opacity =
      (minOpacity + value.abs().clamp(0.0, maxMagnitude) * intensity)
          .clamp(minOpacity, maxOpacity)
          .toDouble();
  return HeatmapTone(color: color, opacity: opacity);
}
