import 'package:portfolio_journal/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

const _usdAsset = Asset(
  ticker: 'ACME',
  name: 'Acme Corp',
  type: AssetType.stock,
  market: 'US',
  sector: 'Industrials',
  currency: 'USD',
);

const _krwAsset = Asset(
  ticker: 'KRTECH',
  name: 'Korea Tech',
  type: AssetType.stock,
  market: 'KR',
  sector: 'Technology',
  currency: 'KRW',
);

void main() {
  test(
    'freshness expires despite a saved fresh flag and allows a market weekend',
    () {
      final now = DateTime.utc(2026, 11, 3);
      expect(
        DataFreshness(
          asOf: now.subtract(const Duration(days: 85)),
        ).isFreshAt(now),
        isFalse,
      );
      expect(
        DataFreshness(
          asOf: now.subtract(const Duration(days: 2)),
        ).isFreshAt(now),
        isTrue,
      );
      expect(const DataFreshness().isFreshAt(now), isFalse);
      expect(
        DataFreshness(
          asOf: now,
          status: DataFreshnessStatus.failed,
        ).isFreshAt(now),
        isFalse,
      );
    },
  );
  test('groups allocation by currency in base value', () {
    final snapshot = PortfolioSnapshot(
      holdings: const [
        Holding(
          asset: _usdAsset,
          quantity: 2,
          averagePrice: 8,
          latestPrice: 10,
        ),
        Holding(
          asset: _krwAsset,
          quantity: 1,
          averagePrice: 9000,
          latestPrice: 10000,
        ),
      ],
      cashBalances: const {'KRW': 5000.0, 'USD': 5.0},
      exchangeRates: const {'USD': 1400.0},
      refreshedAt: DateTime(2026, 6, 1),
    );

    final allocations = snapshot.allocationByCurrency();

    expect(allocations['USD'], 35000);
    expect(allocations['KRW'], 15000);
  });

  test('groups allocation by individual assets and cash', () {
    final snapshot = PortfolioSnapshot(
      holdings: const [
        Holding(
          asset: _usdAsset,
          quantity: 2,
          averagePrice: 8,
          latestPrice: 10,
        ),
        Holding(
          asset: _krwAsset,
          quantity: 1,
          averagePrice: 9000,
          latestPrice: 10000,
        ),
      ],
      cashBalance: 5000,
      exchangeRates: const {'USD': 1400.0},
      refreshedAt: DateTime(2026, 6, 1),
    );

    final allocations = snapshot.allocationByAsset();

    expect(allocations['ACME'], 28000);
    expect(allocations['Korea Tech'], 10000);
    expect(allocations['Cash'], 5000);
  });
}
