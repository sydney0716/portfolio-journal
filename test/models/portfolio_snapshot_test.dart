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
  test('total return converts net income at the snapshot rate', () {
    final snapshot = PortfolioSnapshot(
      holdings: const [],
      refreshedAt: DateTime.utc(2026),
      realizedGainLoss: 1000,
      netIncomeByCurrency: const {'USD': 2, 'KRW': -500},
      exchangeRates: const {'USD': 1400},
    );

    expect(snapshot.totalReturn, 3300);
    expect(
      snapshot.copyWith(exchangeRates: const {'USD': 1500}).totalReturn,
      3500,
    );
  });

  group('stale valuation', () {
    const stale = DataFreshness(status: DataFreshnessStatus.stale);
    const usdHolding = Holding(
      asset: _usdAsset,
      quantity: 2,
      averagePrice: 8,
      latestPrice: 10,
    );
    const krwHolding = Holding(
      asset: _krwAsset,
      quantity: 1,
      averagePrice: 9000,
      latestPrice: 10000,
    );
    final empty = PortfolioSnapshot(
      holdings: const [],
      refreshedAt: DateTime(2026, 6, 1),
      exchangeRates: const {'USD': 1400.0},
      baseCurrency: 'krw',
    );

    test('stale prices affect holdings', () {
      final snapshot = empty.copyWith(
        holdings: [krwHolding],
        priceFreshness: stale,
      );
      expect(snapshot.hasStaleValuation, isTrue);
    });

    test('stale prices do not affect cash-only valuation', () {
      final snapshot = empty.copyWith(
        cashBalances: {'KRW': 5000},
        priceFreshness: stale,
      );
      expect(snapshot.hasStaleValuation, isFalse);
    });

    test('stale FX affects foreign holdings', () {
      final snapshot = empty.copyWith(
        holdings: [usdHolding],
        fxFreshness: stale,
      );
      expect(snapshot.hasStaleValuation, isTrue);
    });

    test('stale FX does not affect base-currency holdings and cash', () {
      final snapshot = empty.copyWith(
        holdings: [krwHolding],
        cashBalances: {'KRW': 5000},
        fxFreshness: stale,
      );
      expect(snapshot.hasStaleValuation, isFalse);
    });

    for (final amount in [5.0, -5.0, 0.0]) {
      test('stale FX with foreign cash balance $amount', () {
        final snapshot = empty.copyWith(
          cashBalances: {'usd': amount},
          fxFreshness: stale,
        );
        expect(snapshot.hasStaleValuation, amount != 0);
      });
    }

    test('fresh prices and FX leave foreign valuation unmarked', () {
      final snapshot = empty.copyWith(
        holdings: [usdHolding],
        cashBalances: {'USD': 5},
      );
      expect(snapshot.hasStaleValuation, isFalse);
    });
  });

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
}
