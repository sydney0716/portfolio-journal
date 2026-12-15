import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/market_map.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'heatmap_treemap.dart';

class MarketTreemapLayout {
  static List<TreemapCell<MarketMapSector>> sectors(
    List<MarketMapSector> sectors,
    Rect bounds,
  ) {
    if (sectors.isEmpty) return const [];
    final ordered = [...sectors]
      ..sort((a, b) => b.marketCap.compareTo(a.marketCap));

    // A 3% floor is feasible for at most 33 sectors.
    final minimumShare = math.min(0.03, 1 / ordered.length);
    final weights = ordered
        .map((sector) => math.sqrt(sector.marketCap))
        .toList();
    var remainingWeight = weights.fold(0.0, (sum, weight) => sum + weight);
    var remainingShare = 1.0;
    final shares = List<double>.filled(ordered.length, minimumShare);
    var last = weights.length - 1;
    while (last > 0 &&
        weights[last] / remainingWeight * remainingShare < minimumShare) {
      remainingWeight -= weights[last];
      remainingShare -= minimumShare;
      last--;
    }
    for (var i = 0; i <= last; i++) {
      shares[i] = weights[i] / remainingWeight * remainingShare;
    }
    return _squarify(ordered, shares, bounds);
  }

  static List<TreemapCell<MarketMapTile>> tiles(
    List<MarketMapTile> tiles,
    Rect bounds,
  ) {
    final ordered = [...tiles]
      ..sort((a, b) => b.marketCap.compareTo(a.marketCap));
    return _squarify(ordered, [
      for (final tile in ordered) tile.marketCap,
    ], bounds);
  }

  static List<TreemapCell<T>> _squarify<T>(
    List<T> items,
    List<double> weights,
    Rect bounds,
  ) {
    if (items.isEmpty || bounds.isEmpty) return [];
    final total = weights.fold(0.0, (sum, weight) => sum + weight);
    final areas = [
      for (final weight in weights)
        weight / total * bounds.width * bounds.height,
    ];
    final cells = <TreemapCell<T>>[];
    var start = 0;
    while (start < items.length && !bounds.isEmpty) {
      final vertical = bounds.width >= bounds.height;
      final side = vertical ? bounds.height : bounds.width;
      var end = start + 1;
      var rowArea = areas[start];
      var worst = _worstAspect(side, rowArea, areas[start], areas[start]);
      while (end < items.length) {
        final nextArea = rowArea + areas[end];
        final nextWorst = _worstAspect(
          side,
          nextArea,
          areas[start],
          areas[end],
        );
        if (nextWorst > worst) break;
        rowArea = nextArea;
        worst = nextWorst;
        end++;
      }

      final farEdge = vertical ? bounds.right : bounds.bottom;
      final nearEdge = vertical ? bounds.left : bounds.top;
      final rowEdge = end == items.length
          ? farEdge
          : math.min(farEdge, nearEdge + rowArea / side);
      var offset = vertical ? bounds.top : bounds.left;
      final limit = vertical ? bounds.bottom : bounds.right;
      for (var i = start; i < end; i++) {
        final edge = i == end - 1
            ? limit
            : math.min(limit, offset + areas[i] / rowArea * side);
        cells.add(
          TreemapCell(
            item: items[i],
            rect: vertical
                ? Rect.fromLTRB(bounds.left, offset, rowEdge, edge)
                : Rect.fromLTRB(offset, bounds.top, edge, rowEdge),
          ),
        );
        offset = edge;
      }
      bounds = vertical
          ? Rect.fromLTRB(rowEdge, bounds.top, bounds.right, bounds.bottom)
          : Rect.fromLTRB(bounds.left, rowEdge, bounds.right, bounds.bottom);
      start = end;
    }
    return cells;
  }

  static double _worstAspect(
    double side,
    double rowArea,
    double largest,
    double smallest,
  ) {
    final thickness = rowArea / side;
    final squareArea = thickness * thickness;
    return math.max(largest / squareArea, squareArea / smallest);
  }
}

Color marketTileColor(double changePercent) {
  const neutralLimit = 0.001;
  const saturation = 0.03;
  final intensity =
      ((changePercent.abs() - neutralLimit) / (saturation - neutralLimit))
          .clamp(0.0, 1.0);
  return Color.lerp(
    AppTheme.borderStrong,
    AppTheme.changeColor(changePercent),
    intensity,
  )!;
}

class MarketTreemap extends StatelessWidget {
  const MarketTreemap({
    super.key,
    required this.map,
    required this.aspectRatio,
    required this.onOpenAsset,
    required this.isHeld,
  });

  final MarketMap map;
  final double aspectRatio;
  final ValueChanged<MarketMapTile> onOpenAsset;
  final bool Function(MarketMapTile tile) isHeld;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: aspectRatio,
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          children: [
            for (final sector in MarketTreemapLayout.sectors(
              map.sectors,
              Offset.zero & constraints.biggest,
            ))
              Positioned.fromRect(
                rect: sector.rect,
                child: _Sector(
                  key: ValueKey(sector.item.name),
                  sector: sector.item,
                  isHeld: isHeld,
                  onOpenAsset: onOpenAsset,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Sector extends StatelessWidget {
  const _Sector({
    super.key,
    required this.sector,
    required this.isHeld,
    required this.onOpenAsset,
  });

  final MarketMapSector sector;
  final bool Function(MarketMapTile tile) isHeld;
  final ValueChanged<MarketMapTile> onOpenAsset;

  @override
  Widget build(BuildContext context) {
    final labelStyle = Theme.of(context).textTheme.labelMedium!;
    const bandHeight = AppTheme.space24;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final showName =
            size.height >= bandHeight * 2 &&
            _textFits(
              context,
              sector.name,
              labelStyle,
              Size(size.width - AppTheme.space16, bandHeight),
              1,
            );
        final top = showName ? bandHeight : 0.0;
        return ColoredBox(
          color: AppTheme.surface,
          child: Stack(
            children: [
              if (showName)
                Positioned(
                  top: 0,
                  left: AppTheme.space8,
                  height: bandHeight,
                  child: Center(child: Text(sector.name, style: labelStyle)),
                ),
              for (final cell in MarketTreemapLayout.tiles(
                sector.tiles,
                Rect.fromLTRB(0, top, size.width, size.height),
              ))
                Positioned.fromRect(
                  rect: cell.rect,
                  child: _Tile(
                    key: ValueKey(cell.item.ticker),
                    tile: cell.item,
                    onOpen: isHeld(cell.item)
                        ? () => onOpenAsset(cell.item)
                        : null,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

const _minimumTickerSize = 6.0;

class _Tile extends StatefulWidget {
  const _Tile({super.key, required this.tile, this.onOpen});

  final MarketMapTile tile;
  final VoidCallback? onOpen;

  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  final _tooltip = GlobalKey<TooltipState>();

  @override
  Widget build(BuildContext context) {
    final tile = widget.tile;
    final change = formatSignedPercent(tile.changePercent, decimals: 2);
    final price = formatCurrency(tile.price, currency: tile.currency);
    final message = '${tile.name} (${tile.ticker})\n$price  $change';
    final label = '${tile.ticker}\n$change';
    final color = marketTileColor(tile.changePercent);
    // At this luminance, dark text has greater contrast than light text.
    final foreground = color.computeLuminance() >= 0.179
        ? Colors.black
        : Colors.white;
    final style = Theme.of(
      context,
    ).textTheme.labelMedium!.copyWith(color: foreground);
    return Tooltip(
      key: _tooltip,
      message: message,
      excludeFromSemantics: true,
      triggerMode: TooltipTriggerMode.manual,
      child: Semantics(
        label: message,
        button: true,
        excludeSemantics: true,
        onTap: _activate,
        child: Padding(
          padding: const EdgeInsets.all(0.5),
          child: Material(
            color: color,
            child: InkWell(
              mouseCursor: SystemMouseCursors.click,
              onTap: _activate,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final available = Size(
                    constraints.maxWidth - AppTheme.space8,
                    constraints.maxHeight - AppTheme.space8,
                  );
                  if (_textFits(context, label, style, available, 2)) {
                    return Center(
                      child: Text(
                        label,
                        style: style,
                        textAlign: TextAlign.center,
                      ),
                    );
                  }
                  final tickerArea = Size(
                    constraints.maxWidth - 2,
                    constraints.maxHeight - 2,
                  );
                  for (
                    var size = style.fontSize!;
                    size >= _minimumTickerSize;
                    size--
                  ) {
                    final tickerStyle = style.copyWith(
                      fontSize: size,
                      height: 1,
                    );
                    if (_textFits(
                      context,
                      tile.ticker,
                      tickerStyle,
                      tickerArea,
                      1,
                    )) {
                      return Center(
                        child: Text(
                          tile.ticker,
                          style: tickerStyle,
                          maxLines: 1,
                          softWrap: false,
                        ),
                      );
                    }
                  }
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _activate() {
    if (widget.onOpen case final open?) {
      Tooltip.dismissAllToolTips();
      open();
    } else {
      _tooltip.currentState?.ensureTooltipVisible();
    }
  }
}

bool _textFits(
  BuildContext context,
  String text,
  TextStyle style,
  Size size,
  int lines,
) {
  if (size.isEmpty) return false;
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: lines,
  )..layout(maxWidth: size.width);
  final fits =
      !painter.didExceedMaxLines &&
      painter.maxIntrinsicWidth <= size.width &&
      painter.height <= size.height;
  painter.dispose();
  return fits;
}
