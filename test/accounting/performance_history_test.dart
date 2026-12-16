import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/accounting/performance_history.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/models/performance_market_history.dart';

const _kr = Asset(
  ticker: 'KR-STOCK',
  name: 'KR stock',
  type: AssetType.stock,
  market: 'KR',
  sector: '',
  currency: 'KRW',
);
const _us = Asset(
  ticker: 'US-STOCK',
  name: 'US stock',
  type: AssetType.stock,
  market: 'US',
  sector: '',
);
const _cash = Asset(
  ticker: 'KRW',
  name: 'KRW',
  type: AssetType.cash,
  market: 'CASH',
  sector: '',
  currency: 'KRW',
);

DateTime _day(int day) => DateTime.utc(2026, 6, day);
DailyClose _close(int day, double close) => (date: _day(day), close: close);

TransactionRecord _tx(
  int day,
  TransactionType type,
  double price, {
  Asset asset = _cash,
  double quantity = 1,
  String memo = '',
}) => TransactionRecord(
  id: '$day-${type.name}-$memo',
  asset: asset,
  type: type,
  date: _day(day),
  quantity: quantity,
  price: price,
  fees: 0,
  tax: 0,
  memo: memo,
);

PortfolioSnapshot _live(double krw) => PortfolioSnapshot(
  holdings: const [],
  cashBalance: krw,
  refreshedAt: _day(9),
);

void main() {
  test('opening cash, deposits, dividends, withdrawals and month boundary', () {
    final history = PerformanceHistory.calculate(
      transactions: [
        _tx(0, TransactionType.buy, 100, asset: _kr),
        _tx(1, TransactionType.deposit, 100),
        _tx(2, TransactionType.dividend, 20, asset: _kr),
        _tx(3, TransactionType.withdrawal, 50),
      ],
      openingCash: const {'KRW': 100},
      live: _live(190),
      market: PerformanceMarketHistory(
        closes: {
          _kr.ticker: [_close(0, 120)],
        },
        usdKrw: const [],
        benchmarks: const {},
      ),
      today: _day(3),
    );
    expect(history.days.map((d) => d.value), [120, 220, 240, 190]);
    expect(history.days.map((d) => d.netDeposits), [0, 100, 0, -50]);
    expect(history.days[1].factor, 1);
    expect(history.today, (amount: 0.0, rate: 0.0));
    expect(history.thisMonth.amount, 20);
    expect(history.thisMonth.rate, closeTo(20 / 220, 1e-12));
    expect(history.totalRate, closeTo(1.2 * (240 / 220) - 1, 1e-12));
  });

  test('a recorded split keeps value flat with as-traded closes', () {
    final history = PerformanceHistory.calculate(
      transactions: [
        _tx(1, TransactionType.buy, 100, asset: _kr),
        _tx(2, TransactionType.buy, 0, asset: _kr, memo: '2:1 split'),
      ],
      openingCash: const {'KRW': 100},
      live: _live(100),
      market: PerformanceMarketHistory(
        closes: {
          _kr.ticker: [_close(1, 100), _close(2, 50)],
        },
        usdKrw: const [],
        benchmarks: const {},
      ),
      today: _day(3),
    );
    expect(history.days.map((d) => d.value), [100, 100, 100]);
    expect(history.days.map((d) => d.netDeposits), [0, 0, 0]);
    expect(history.totalRate, 0);
  });

  test('US closes and benchmarks lag a KST day and FX moves daily', () {
    final funding = _tx(
      1,
      TransactionType.deposit,
      1000,
    ).withDate(DateTime.utc(2026, 5, 31, 16)); // June 1 in Korea.
    final history = PerformanceHistory.calculate(
      transactions: [
        funding,
        _tx(1, TransactionType.buy, 10, asset: _us),
      ],
      openingCash: const {'USD': 10},
      live: _live(1200),
      market: PerformanceMarketHistory(
        closes: {
          _us.ticker: [_close(1, 12), _close(2, 50)],
        },
        usdKrw: [
          _close(0, 100),
          _close(1, 100),
          _close(2, 110),
          _close(3, 115),
        ],
        benchmarks: {
          PerformanceBenchmark.sp500: [
            _close(0, 20),
            _close(1, 22),
            _close(2, 24),
          ],
        },
      ),
      today: _day(3),
    );
    expect(history.days.map((d) => d.value), [2000, 2320, 1200]);
    expect(history.days.first.date, _day(1));
    expect(history.days.first.factor, 1);
    expect(history.days[1].factor, closeTo(1.16, 1e-12));
    expect(
      history.days.map((d) => d.benchmarkValues[PerformanceBenchmark.sp500]),
      [2000, 2420, 2760],
    );
  });

  test('a USD sale is valued at that day rate', () {
    final history = PerformanceHistory.calculate(
      transactions: [
        _tx(1, TransactionType.buy, 10, asset: _us),
        _tx(2, TransactionType.sell, 15, asset: _us),
      ],
      openingCash: const {'USD': 10},
      live: PortfolioSnapshot(
        holdings: const [],
        cashBalance: 0,
        cashBalances: const {'USD': 15},
        exchangeRates: const {'KRW': 1, 'USD': 120},
        refreshedAt: _day(3),
      ),
      market: PerformanceMarketHistory(
        closes: const {},
        usdKrw: [_close(0, 100), _close(1, 100), _close(2, 110)],
        benchmarks: const {},
      ),
      today: _day(3),
    );
    expect(history.days.map((d) => d.value), [1000, 1650, 1800]);
    expect(history.totalRate, closeTo(0.8, 1e-12));
  });

  test(
    'transfer uses the closing value and a nonpositive start adds no return',
    () {
      final history = PerformanceHistory.calculate(
        transactions: [
          _tx(
            1,
            TransactionType.buy,
            0,
            asset: _kr,
            memo: 'Transfer in',
            quantity: 2,
          ),
          _tx(2, TransactionType.withdrawal, 200),
        ],
        openingCash: const {},
        live: _live(40),
        market: PerformanceMarketHistory(
          closes: {
            _kr.ticker: [_close(1, 100), _close(2, 120)],
          },
          usdKrw: const [],
          benchmarks: const {},
        ),
        today: _day(3),
      );
      expect(history.days.map((d) => d.netDeposits), [200, -200, 0]);
      expect(history.days.map((d) => d.value), [200, 40, 40]);
      expect(history.totalRate, 0);
    },
  );

  test('missing closes use the latest trade available on each day', () {
    final history = PerformanceHistory.calculate(
      transactions: [
        _tx(1, TransactionType.buy, 10, asset: _kr),
        _tx(2, TransactionType.buy, 12, asset: _kr),
      ],
      openingCash: const {'KRW': 30},
      live: _live(32),
      market: const PerformanceMarketHistory(
        closes: {},
        usdKrw: [],
        benchmarks: {},
      ),
      today: _day(3),
    );
    expect(history.days.map((d) => d.value), [30, 32, 32]);
  });
}
