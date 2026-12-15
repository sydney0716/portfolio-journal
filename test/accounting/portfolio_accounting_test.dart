import 'package:portfolio_journal/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const asset = Asset(
    ticker: 'ACME',
    name: 'Acme Corp',
    type: AssetType.stock,
    market: 'US',
    sector: 'Industrials',
  );

  group('PortfolioAccounting', () {
    test('matches sells with FIFO lots and includes fees in realized P&L', () {
      final result = PortfolioAccounting.project(
        exchangeRates: const {'USD': 1},
        openingHoldings: const [],
        openingCashBalance: 1000,
        latestDayChanges: const {'ACME': 0.015},
        transactions: [
          _transaction(
            id: 'buy-1',
            type: TransactionType.buy,
            date: DateTime.utc(2026, 1, 1),
            quantity: 10,
            price: 10,
            fees: 1,
          ),
          _transaction(
            id: 'buy-2',
            type: TransactionType.buy,
            date: DateTime.utc(2026, 2, 1),
            quantity: 10,
            price: 20,
          ),
          _transaction(
            id: 'sell-1',
            type: TransactionType.sell,
            date: DateTime.utc(2026, 3, 1),
            quantity: 15,
            price: 30,
            fees: 3,
            tax: 2,
          ),
        ],
      );

      expect(result.cashBalance, closeTo(1144, 0.0001));
      expect(result.realizedGainLoss, closeTo(244, 0.0001));
      expect(result.realizedEvents, hasLength(2));
      expect(result.realizedEvents.first.lotId, 'lot:buy-1');
      expect(result.realizedEvents.first.quantity, 10);
      expect(result.realizedEvents.last.lotId, 'lot:buy-2');
      expect(result.realizedEvents.last.quantity, 5);

      final holding = result.holdings.single;
      expect(holding.asset.ticker, 'ACME');
      expect(holding.quantity, closeTo(5, 0.0001));
      expect(holding.averagePrice, closeTo(20, 0.0001));
      expect(holding.latestPrice, closeTo(30, 0.0001));
      expect(holding.dayChangePercent, 0.015);
      expect(holding.gainLoss, closeTo(50, 0.0001));
    });

    test('dividends and standalone fees contribute to income and cash', () {
      final result = PortfolioAccounting.project(
        exchangeRates: const {'USD': 1},
        openingHoldings: const [
          Holding(asset: asset, quantity: 10, averagePrice: 5, latestPrice: 6),
        ],
        openingCashBalance: 0,
        transactions: [
          _transaction(
            id: 'dividend',
            type: TransactionType.dividend,
            date: DateTime.utc(2026, 1, 1),
            quantity: 10,
            price: 0.20,
            fees: 1,
            tax: 0.5,
          ),
          _transaction(
            id: 'deposit',
            type: TransactionType.deposit,
            date: DateTime.utc(2026, 1, 2),
            quantity: 1,
            price: 100,
          ),
          _transaction(
            id: 'fee',
            type: TransactionType.fee,
            date: DateTime.utc(2026, 1, 3),
            quantity: 1,
            price: 12,
          ),
        ],
      );

      expect(result.cashBalance, closeTo(88.5, 0.0001));
      expect(result.realizedGainLoss, 0);

      expect(result.netIncomeByCurrency, {'USD': -11.5});

      final holding = result.holdings.single;
      expect(holding.quantity, 10);
      expect(holding.averagePrice, 5);
      expect(holding.latestPrice, 6);
    });

    test('buy fees and taxes increase open lot cost basis', () {
      final result = PortfolioAccounting.project(
        exchangeRates: const {'USD': 1},
        openingHoldings: const [],
        openingCashBalance: 100,
        latestPrices: const {'ACME': 15},
        transactions: [
          _transaction(
            id: 'buy-with-tax',
            type: TransactionType.buy,
            date: DateTime.utc(2026, 1, 1),
            quantity: 4,
            price: 10,
            fees: 1,
            tax: 3,
          ),
        ],
      );

      expect(result.cashBalance, closeTo(56, 0.0001));
      final holding = result.holdings.single;
      expect(holding.averagePrice, closeTo(11, 0.0001));
      expect(holding.costBasis, closeTo(44, 0.0001));
      expect(holding.gainLoss, closeTo(16, 0.0001));
    });

    test('withdrawals and standalone taxes reduce cash only', () {
      final result = PortfolioAccounting.project(
        exchangeRates: const {'USD': 1},
        openingHoldings: const [
          Holding(asset: asset, quantity: 2, averagePrice: 10, latestPrice: 12),
        ],
        openingCashBalance: 50,
        transactions: [
          _transaction(
            id: 'withdrawal',
            type: TransactionType.withdrawal,
            date: DateTime.utc(2026, 1, 1),
            quantity: 1,
            price: 20,
          ),
          _transaction(
            id: 'tax',
            type: TransactionType.tax,
            date: DateTime.utc(2026, 1, 2),
            quantity: 1,
            price: 5,
          ),
        ],
      );

      expect(result.cashBalance, closeTo(25, 0.0001));
      expect(result.realizedGainLoss, 0);
      expect(result.holdings.single.quantity, 2);
      expect(result.holdings.single.averagePrice, 10);
    });

    test('rejects sells that exceed available long quantity', () {
      expect(
        () => PortfolioAccounting.project(
          exchangeRates: const {'USD': 1},
          openingHoldings: const [],
          openingCashBalance: 0,
          transactions: [
            _transaction(
              id: 'sell-short',
              type: TransactionType.sell,
              date: DateTime.utc(2026, 1, 1),
              quantity: 1,
              price: 10,
            ),
          ],
        ),
        throwsA(isA<PortfolioAccountingException>()),
      );
    });

    test('rejects cash-only rows with zero amount or linked fees', () {
      expect(
        () => PortfolioAccounting.project(
          exchangeRates: const {'USD': 1},
          openingHoldings: const [],
          openingCashBalance: 0,
          transactions: [
            _transaction(
              id: 'zero-deposit',
              type: TransactionType.deposit,
              date: DateTime.utc(2026, 1, 1),
              quantity: 1,
              price: 0,
            ),
          ],
        ),
        throwsA(isA<PortfolioAccountingException>()),
      );

      expect(
        () => PortfolioAccounting.project(
          exchangeRates: const {'USD': 1},
          openingHoldings: const [],
          openingCashBalance: 0,
          transactions: [
            _transaction(
              id: 'fee-with-linked-tax',
              type: TransactionType.fee,
              date: DateTime.utc(2026, 1, 1),
              quantity: 1,
              price: 10,
              tax: 1,
            ),
          ],
        ),
        throwsA(isA<PortfolioAccountingException>()),
      );
    });

    test('currency exchange records both cash legs plus source fees', () {
      const usdCash = Asset(
        ticker: 'USD',
        name: 'USD',
        type: AssetType.cash,
        market: 'US',
        sector: 'Cash',
        currency: 'USD',
      );
      const krwCash = Asset(
        ticker: 'KRW',
        name: 'KRW',
        type: AssetType.cash,
        market: 'KR',
        sector: 'Cash',
        currency: 'KRW',
      );

      final result = PortfolioAccounting.project(
        exchangeRates: const {'USD': 1},
        openingHoldings: const [],
        openingCashBalances: const {'KRW': 100000, 'USD': 0},
        transactions: [
          _transaction(
            id: 'exchange-krw-usd',
            asset: usdCash,
            linkedAsset: krwCash,
            type: TransactionType.exchange,
            date: DateTime.utc(2026, 1, 1),
            quantity: 10,
            price: 1400,
            fees: 100,
            tax: 50,
          ),
        ],
      );

      expect(result.cashBalances['USD'], 10);
      expect(result.cashBalances['KRW'], 85850);
      expect(result.netIncomeByCurrency, {'KRW': -150.0});
    });

    test('rejects incomplete and same-currency exchanges', () {
      const usdCash = Asset(
        ticker: 'USD',
        name: 'USD',
        type: AssetType.cash,
        market: 'US',
        sector: 'Cash',
        currency: 'USD',
      );

      expect(
        () => PortfolioAccounting.project(
          exchangeRates: const {'USD': 1},
          openingHoldings: const [],
          transactions: [
            _transaction(
              id: 'exchange-missing-source',
              asset: usdCash,
              type: TransactionType.exchange,
              date: DateTime.utc(2026, 1, 1),
              quantity: 10,
              price: 1400,
            ),
          ],
        ),
        throwsA(isA<PortfolioAccountingException>()),
      );

      expect(
        () => PortfolioAccounting.project(
          exchangeRates: const {'USD': 1},
          openingHoldings: const [],
          transactions: [
            _transaction(
              id: 'exchange-same-currency',
              asset: usdCash,
              linkedAsset: usdCash,
              type: TransactionType.exchange,
              date: DateTime.utc(2026, 1, 1),
              quantity: 10,
              price: 1,
            ),
          ],
        ),
        throwsA(isA<PortfolioAccountingException>()),
      );
    });

    test('rebuilds deterministically from the same ledger', () {
      final transactions = [
        _transaction(
          id: 'buy',
          type: TransactionType.buy,
          date: DateTime.utc(2026, 1, 1),
          quantity: 3,
          price: 10.123456,
          fees: 0.12,
        ),
      ];

      final first = PortfolioAccounting.project(
        exchangeRates: const {'USD': 1},
        openingHoldings: const [],
        openingCashBalance: 50,
        transactions: transactions,
      );
      final second = PortfolioAccounting.project(
        exchangeRates: const {'USD': 1},
        openingHoldings: const [],
        openingCashBalance: 50,
        transactions: transactions,
      );

      expect(second.cashBalance, first.cashBalance);
      expect(second.realizedGainLoss, first.realizedGainLoss);
      expect(second.holdings.single.quantity, first.holdings.single.quantity);
      expect(
        second.holdings.single.averagePrice,
        first.holdings.single.averagePrice,
      );
    });

    test('tracks USD and KRW cash while reporting KRW base value', () {
      final result = PortfolioAccounting.project(
        openingHoldings: const [
          Holding(asset: asset, quantity: 2, averagePrice: 10, latestPrice: 12),
          Holding(
            asset: Asset(
              ticker: '005930.KS',
              name: 'Samsung Electronics',
              type: AssetType.stock,
              market: 'KR',
              sector: 'Semiconductors',
              currency: 'KRW',
            ),
            quantity: 3,
            averagePrice: 60000,
            latestPrice: 65000,
          ),
        ],
        openingCashBalances: const {'KRW': 100000, 'USD': 100},
        exchangeRates: const {'KRW': 1, 'USD': 1400},
        transactions: [
          _transaction(
            id: 'buy-us',
            type: TransactionType.buy,
            date: DateTime.utc(2026, 1, 1),
            quantity: 1,
            price: 20,
          ),
        ],
      );

      expect(result.cashBalances['USD'], closeTo(80, 0.0001));
      expect(result.cashBalances['KRW'], closeTo(100000, 0.0001));
      expect(result.cashBalance, closeTo(212000, 0.0001));
    });

    test('preserves KRW USD BTC and ETH quantity and price precision', () {
      const krwStock = Asset(
        ticker: '005930.KS',
        name: 'Samsung Electronics',
        type: AssetType.stock,
        market: 'KR',
        sector: 'Semiconductors',
        currency: 'KRW',
      );
      const usdStock = Asset(
        ticker: 'PREC',
        name: 'Precision Corp',
        type: AssetType.stock,
        market: 'US',
        sector: 'Technology',
        currency: 'USD',
      );
      const btc = Asset(
        ticker: 'KRW-BTC',
        name: 'Bitcoin',
        type: AssetType.crypto,
        market: 'Upbit',
        sector: 'Crypto',
        currency: 'KRW',
      );
      const eth = Asset(
        ticker: 'KRW-ETH',
        name: 'Ethereum',
        type: AssetType.crypto,
        market: 'Upbit',
        sector: 'Crypto',
        currency: 'KRW',
      );
      const usdQuantity = 1.23456789;
      const usdPrice = 123.456789;
      const btcQuantity = 0.00000001;
      const btcPrice = 100000000.0;
      const ethQuantity = 0.123456789123;
      const ethPrice = 4250000.123456;

      final result = PortfolioAccounting.project(
        exchangeRates: const {'USD': 1},
        openingHoldings: const [],
        openingCashBalances: const {'KRW': 1000000, 'USD': 1000},
        latestPrices: const {
          '005930.KS': 65000,
          'PREC': 130.123456,
          'KRW-BTC': 110000000,
          'KRW-ETH': 4300000.654321,
        },
        transactions: [
          _transaction(
            id: 'krw-buy',
            asset: krwStock,
            type: TransactionType.buy,
            date: DateTime.utc(2026, 1, 1),
            quantity: 3,
            price: 62100,
          ),
          _transaction(
            id: 'usd-buy',
            asset: usdStock,
            type: TransactionType.buy,
            date: DateTime.utc(2026, 1, 2),
            quantity: usdQuantity,
            price: usdPrice,
          ),
          _transaction(
            id: 'btc-buy',
            asset: btc,
            type: TransactionType.buy,
            date: DateTime.utc(2026, 1, 3),
            quantity: btcQuantity,
            price: btcPrice,
          ),
          _transaction(
            id: 'eth-buy',
            asset: eth,
            type: TransactionType.buy,
            date: DateTime.utc(2026, 1, 4),
            quantity: ethQuantity,
            price: ethPrice,
          ),
        ],
      );

      final krwHolding = _holding(result, '005930.KS');
      expect(krwHolding.quantity, 3);
      expect(krwHolding.averagePrice, 62100);
      expect(krwHolding.latestPrice, 65000);

      final usdHolding = _holding(result, 'PREC');
      expect(usdHolding.quantity, closeTo(usdQuantity, 0.000000000001));
      expect(usdHolding.averagePrice, closeTo(usdPrice, 0.000000001));
      expect(usdHolding.latestPrice, closeTo(130.123456, 0.000000001));

      final btcHolding = _holding(result, 'KRW-BTC');
      expect(btcHolding.quantity, closeTo(btcQuantity, 0.000000000001));
      expect(btcHolding.averagePrice, closeTo(btcPrice, 0.000001));
      expect(btcHolding.costBasis, closeTo(1, 0.000001));
      expect(btcHolding.marketValue, closeTo(1.1, 0.000001));

      final ethHolding = _holding(result, 'KRW-ETH');
      expect(ethHolding.quantity, closeTo(ethQuantity, 0.000000000001));
      expect(ethHolding.averagePrice, closeTo(ethPrice, 0.000001));
      expect(ethHolding.costBasis, closeTo(ethQuantity * ethPrice, 0.0001));
      expect(ethHolding.latestPrice, closeTo(4300000.654321, 0.000001));
    });

    test('rejects positive values below supported decimal precision', () {
      expect(
        () => PortfolioAccounting.project(
          exchangeRates: const {'USD': 1},
          openingHoldings: const [],
          openingCashBalance: 0,
          transactions: [
            _transaction(
              id: 'too-small-btc',
              type: TransactionType.buy,
              date: DateTime.utc(2026, 1, 1),
              quantity: 0.0000000000001,
              price: 100000000,
            ),
          ],
        ),
        throwsA(isA<PortfolioAccountingException>()),
      );
    });
  });
}

TransactionRecord _transaction({
  required String id,
  Asset asset = const Asset(
    ticker: 'ACME',
    name: 'Acme Corp',
    type: AssetType.stock,
    market: 'US',
    sector: 'Industrials',
  ),
  required TransactionType type,
  required DateTime date,
  required double quantity,
  required double price,
  double fees = 0,
  double tax = 0,
  Asset? linkedAsset,
}) {
  return TransactionRecord(
    id: id,
    asset: asset,
    type: type,
    date: date,
    quantity: quantity,
    price: price,
    fees: fees,
    tax: tax,
    memo: '',
    linkedAsset: linkedAsset,
  );
}

Holding _holding(PortfolioAccountingResult result, String ticker) {
  return result.holdings.singleWhere(
    (holding) => holding.asset.ticker == ticker,
  );
}
