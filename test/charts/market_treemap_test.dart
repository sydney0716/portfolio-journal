import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/charts/heatmap_treemap.dart';
import 'package:portfolio_journal/charts/market_treemap.dart';
import 'package:portfolio_journal/models/market_map.dart';
import 'package:portfolio_journal/theme/app_theme.dart';

void main() {
  const wide = Rect.fromLTWH(12, 20, 900, 500);
  const compact = Rect.fromLTWH(10, 24, 360, 450);

  for (final bounds in [wide, compact]) {
    test(
      'sectors fill ${bounds.size} with square root weighting and a floor',
      () {
        final sectors = [
          for (final cap in [1.0, 400.0, 25.0, 100.0, 1.0])
            MarketMapSector(name: 'Sector', marketCap: cap, tiles: const []),
        ];
        final cells = MarketTreemapLayout.sectors(sectors, bounds);
        _expectCoverage(cells, bounds);
        expect(cells.map((cell) => cell.item.marketCap), [400, 100, 25, 1, 1]);
        const shares = [0.94 * 4 / 7, 0.94 * 2 / 7, 0.94 / 7, 0.03, 0.03];
        for (final (index, cell) in cells.indexed) {
          expect(
            _area(cell.rect) / _area(bounds),
            closeTo(shares[index], 1e-9),
          );
        }
      },
    );

    test(
      'squarifies tiles and preserves their proportional area in ${bounds.size}',
      () {
        final tiles = [
          for (final cap in [1.0, 20.0, 16.0, 13.0, 10.0]) _tile(cap),
        ];
        final cells = MarketTreemapLayout.tiles(tiles, bounds);
        _expectCoverage(cells, bounds);
        expect(cells.map((cell) => cell.item.marketCap), [20, 16, 13, 10, 1]);
        for (final cell in cells) {
          expect(
            _area(cell.rect) / _area(bounds),
            closeTo(cell.item.marketCap / 60, 1e-9),
          );
        }
      },
    );
  }

  test('equal square tiles form a grid in a square sector', () {
    final cells = MarketTreemapLayout.tiles(
      List.filled(4, _tile(1)),
      const Rect.fromLTWH(0, 0, 200, 200),
    );
    expect(
      cells.map((cell) => cell.rect.size),
      List.filled(4, const Size(100, 100)),
    );
  });

  test('market colors use neutral grey and saturate at three percent', () {
    expect(marketTileColor(0), AppTheme.borderStrong);
    expect(marketTileColor(-0.0005), AppTheme.borderStrong);
    expect(marketTileColor(0.029), isNot(AppTheme.positive));
    expect(marketTileColor(0.03), AppTheme.positive);
    expect(marketTileColor(0.05), AppTheme.positive);
    expect(marketTileColor(-0.03), AppTheme.negative);
    expect(marketTileColor(-0.05), AppTheme.negative);
  });
}

MarketMapTile _tile(double cap) => MarketMapTile(
  ticker: 'T',
  name: 'Tile',
  marketCap: cap,
  price: 1,
  changePercent: 0,
  currency: 'USD',
);

double _area(Rect rect) => rect.width * rect.height;

void _expectCoverage<T>(List<TreemapCell<T>> cells, Rect bounds) {
  expect(
    cells.fold<double>(0, (total, cell) => total + _area(cell.rect)),
    closeTo(_area(bounds), 1e-6),
  );
  for (final (i, cell) in cells.indexed) {
    expect(cell.rect.isEmpty, isFalse);
    expect(cell.rect.intersect(bounds), cell.rect);
    for (final other in cells.skip(i + 1)) {
      expect(cell.rect.overlaps(other.rect), isFalse);
    }
  }
}
