import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/services/broker_import.dart';

void main() {
  test(
    'uses Toss fill times for same-day buys and sells while keeping IDs',
    () {
      final rows = [
        record('SELL', {'quantity': 1, 'price': 40}),
        record('BUY', {'quantity': 1, 'price': 20}),
        record('BUY', {'quantity': 1, 'price': 30}),
        record('DIVIDEND', {'netAmount': 5}),
      ];
      final original = BrokerImport(catalog: [], records: rows).transactions;
      const fills = [
        '2026-08-13T10:01:00+09:00',
        '2026-08-13T10:00:00+09:00',
        '2026-08-13T10:02:00+09:00',
        '2026-08-01T10:00:00+09:00',
      ];
      final imported = BrokerImport(
        catalog: [],
        records: [
          for (final (index, row) in rows.indexed)
            {...row, 'filledAt': fills[index]},
        ],
      );
      expect(imported.tradeDateIssues, isEmpty);
      final merged = imported.mergeWith(original);
      expect(merged.map((tx) => tx.type), [
        TransactionType.buy,
        TransactionType.sell,
        TransactionType.buy,
        TransactionType.dividend,
      ]);
      expect(merged.map((tx) => tx.date), [
        for (final index in [1, 0, 2]) DateTime.parse(fills[index]).toUtc(),
        original.last.date,
      ]);
      expect(
        merged.map((tx) => tx.id),
        unorderedEquals(original.map((tx) => tx.id)),
      );
    },
  );

  test(
    'reports missing fills for tickers and uses settlement time for new trades',
    () {
      final rows = [
        record('BUY', {'quantity': 1, 'price': 20}),
        record('SELL', {'symbol': 'US9314271084', 'quantity': 1, 'price': 20}),
      ];
      final imported = BrokerImport(catalog: [], records: rows);
      expect(imported.tradeDateIssues, [
        '2026-08-15 FUND: No matching Toss order',
      ]);
      expect(imported.mergeWith([]).map((tx) => tx.date), [
        DateTime.utc(2026, 8, 15, 1),
        DateTime.utc(2026, 8, 15, 1),
      ]);
      expect(
        BrokerImport(
          catalog: [],
          records: rows,
          tradeDatesAvailable: false,
        ).tradeDateIssues,
        ['Toss trade dates unavailable'],
      );
    },
  );

  test('a corrected Toss sell leaves the KIS buy timestamp intact', () {
    final imported = BrokerImport(
      catalog: [],
      records: [
        record('SELL', {
          'symbol': '012340',
          'marketCountry': 'KR',
          'currency': 'KRW',
          'quantity': 1,
          'price': 1500,
          'transactionTime': '2026-08-17T08:00:00+09:00',
          'filledAt': '2026-08-15T08:00:00+09:00',
        }),
      ],
      kisRecords: [kisRecord('0001', 'BUY', 1, 1000, '09:00:00')],
    );
    final trades = imported.mergeWith([]);
    expect(trades.first.date, DateTime.utc(2026, 8, 14, 23));
    expect(trades.last.date, DateTime.utc(2026, 8, 15));
  });

  test(
    'Toss transfer-in records a zero-cost acquisition with no reported price',
    () {
      final imported = BrokerImport(
        records: [
          record('SECURITIES_TRANSFER_IN', {'quantity': 0.125}),
        ],
        catalog: [],
      );
      final tx = imported.transactions.single;
      expect(tx.type, TransactionType.buy);
      expect(tx.price, 0);
      expect(tx.memo, 'Transfer in');
      expect(tx.quantity, 0.125);
      final projection = PortfolioAccounting.project(
        openingHoldings: [],
        transactions: [tx],
      );
      expect(projection.holdings.single.quantity, 0.125);
      expect(projection.holdings.single.averagePrice, 0);
    },
  );

  test('orders both brokers before earlier and identical same-day sells', () {
    final transactions = BrokerImport(
      catalog: [],
      records: [
        record('SELL', {
          'quantity': 2,
          'price': 40,
          'transactionTime': '2026-08-15T00:00:00+09:00',
        }),
        record('BUY', {
          'quantity': 1,
          'price': 20,
          'transactionTime': '2026-08-15T00:00:00.018+09:00',
        }),
        record('BUY', {
          'quantity': 1,
          'price': 10,
          'transactionTime': '2026-08-15T00:00:00+09:00',
        }),
        record('BUY', {
          'quantity': 1,
          'price': 50,
          'transactionTime': '2026-08-16T00:00:00+09:00',
        }),
      ],
      kisRecords: [
        kisRecord('0001', 'SELL', 1, 1500, '09:00:00'),
        kisRecord('0002', 'BUY', 1, 1000, '09:01:00'),
      ],
    ).transactions;
    final sorted = orderBrokerTransactions(transactions);
    final toss = sorted.where((item) => item.broker == Broker.toss).toList();
    expect(toss.map((tx) => tx.price), [10, 20, 40, 50]);
    expect(toss[0].date, toss[2].date);
    expect(toss[1].date, toss[2].date);
    expect(toss.last.date, DateTime.utc(2026, 8, 15, 15));
    final kis = sorted.where((item) => item.broker == Broker.kis).toList();
    expect(kis.map((tx) => tx.id), ['kis:20260815-0002', 'kis:20260815-0001']);
    expect(kis.first.date, kis.last.date);
    expect(kis.first.asset.type, AssetType.etf);
    expect(kis.first.asset.currency, 'KRW');
    final restored = sorted
        .map((tx) => TransactionRecord.fromJson(tx.toJson()))
        .toList();
    final projected = PortfolioAccounting.project(
      openingHoldings: [],
      transactions: restored,
      exchangeRates: const {'KRW': 1, 'USD': 1},
    );
    expect(projected.realizedEvents.map((event) => event.costBasis), [
      10,
      20,
      1000,
    ]);
    expect(projected.holdings.single.quantity, 1);
  });

  test(
    'maps KSD dividend with the reported KIS identity and per-share value',
    () {
      final tx = BrokerImport(
        catalog: [],
        records: [],
        kisRecords: [
          {
            ...kisRecord('0003', 'DIVIDEND', 10, 361, '00:00:00'),
            'id': 'kis:div:012340:20260813',
            'tax': 550,
            'memo': '',
          },
        ],
      ).transactions.single;
      expect(tx.id, 'kis:div:012340:20260813');
      expect(tx.memo, isEmpty);
      expect(tx.cashImpact, 3060);
    },
  );

  test(
    'an unavailable stock master preserves existing types and blocks new assets',
    () {
      final row = {
        ...kisRecord('0003', 'BUY', 1, 361, '00:00:00'),
        'securityType': null,
      };
      expect(
        () => BrokerImport(catalog: [], records: [], kisRecords: [row]),
        throwsA(
          isA<BrokerImportException>().having(
            (error) => error.message,
            'message',
            contains('Toss security metadata'),
          ),
        ),
      );
      const fund = Asset(
        ticker: '012340',
        name: 'My fund',
        type: AssetType.etf,
        market: 'KR',
        sector: '',
        currency: 'KRW',
      );
      final imported = BrokerImport(
        catalog: [fund],
        records: [],
        kisRecords: [row],
      );
      expect(imported.transactions.single.asset, same(fund));
    },
  );

  test('holdings comparison sums Korean aliases across broker accounts', () {
    const stock = Asset(
      ticker: '012340.KQ',
      name: 'Fund',
      type: AssetType.etf,
      market: 'KR',
      sector: '',
      currency: 'KRW',
    );
    final mismatches = compareBrokerHoldings(
      [
        const Holding(
          asset: stock,
          quantity: 7,
          averagePrice: 1,
          latestPrice: 1,
        ),
      ],
      [
        (ticker: '012340', market: 'KR', quantity: 3.0),
        (ticker: '012340', market: 'KR', quantity: 2.0),
        (ticker: 'OTHER', market: 'US', quantity: 1.0),
      ],
    );
    expect(mismatches, [
      (ticker: '012340', ledgerQuantity: 7.0, brokerQuantity: 5.0),
      (ticker: 'OTHER', ledgerQuantity: 0.0, brokerQuantity: 1.0),
    ]);
  });

  test('maps supported trades and cash types and omits unsupported rows', () {
    const catalogAsset = Asset(
      ticker: '005930.KS',
      market: 'KR',
      currency: 'KRW',
      name: 'Catalog name',
      type: AssetType.stock,
      sector: 'Technology',
    );
    final imported = BrokerImport(
      catalog: [catalogAsset],
      records: [
        record('BUY', {
          'symbol': '005930',
          'marketCountry': 'KR',
          'currency': 'KRW',
          'quantity': 2,
          'price': 50,
          'commission': 3,
          'tax': 4,
        }),
        record('SELL', {
          'symbol': '005930',
          'marketCountry': 'KR',
          'currency': 'KRW',
          'quantity': 1,
          'price': 60,
          'commission': 2,
          'tax': 1,
        }),
        record('DIVIDEND', {
          'amount': 10,
          'netAmount': 8,
          'tax': 1.5,
          'commission': 0.5,
          'securityType': 'ETF',
        }),
        record('DEPOSIT', {'netAmount': 100, 'transactionTime': null}),
        record('WITHDRAWAL', {'netAmount': -29, 'currency': 'KRW'}),
        record('FEE', {'netAmount': 3}),
        record('INTEREST', {'netAmount': 4}),
        record('SECURITIES_TRANSFER_OUT'),
        record('BUY', {'assetClass': 'OPTION'}),
        record('OTHER'),
      ],
    );
    final mapped = {for (final tx in imported.transactions) tx.type: tx};
    expect(
      imported.transactions.map((tx) => tx.type),
      unorderedEquals([
        TransactionType.buy,
        TransactionType.sell,
        TransactionType.dividend,
        TransactionType.deposit,
        TransactionType.withdrawal,
        TransactionType.fee,
        TransactionType.interest,
      ]),
    );
    expect(mapped[TransactionType.buy]!.asset, same(catalogAsset));
    expect(mapped[TransactionType.buy]!.cashImpact, -107);
    expect(mapped[TransactionType.sell]!.cashImpact, 57);
    final dividend = mapped[TransactionType.dividend]!;
    expect(dividend.asset.type, AssetType.etf);
    expect(dividend.asset.name, 'Test Fund');
    expect(dividend.tax, 1.5);
    expect(dividend.cashImpact, 8);
    expect(dividend.date, DateTime.utc(2026, 8, 15, 1));
    expect(
      mapped[TransactionType.deposit]!.date,
      DateTime.utc(2026, 8, 15, 15),
    );
    expect(mapped[TransactionType.deposit]!.cashImpact, 100);
    expect(mapped[TransactionType.withdrawal]!.asset.currency, 'KRW');
    expect(mapped[TransactionType.withdrawal]!.cashImpact, -29);
    expect(mapped[TransactionType.fee]!.cashImpact, -3);
    expect(mapped[TransactionType.interest]!.cashImpact, 4);
  });

  test('keeps the exact-time exchange ID and reports unmatched legs', () {
    final randomOrder = [
      record('EXCHANGE_IN', {'netAmount': 10}),
      record('EXCHANGE_OUT', {'currency': 'KRW', 'netAmount': -13165}),
      record('EXCHANGE_OUT', {
        'currency': 'KRW',
        'netAmount': -400,
        'transactionTime': '2026-08-15T10:01:00',
      }),
      record('EXCHANGE_IN', {'netAmount': 5, 'transactionTime': null}),
      record('EXCHANGE_IN', {'netAmount': 20, 'currency': 'KRW'}),
    ];
    final imported = BrokerImport(catalog: [], records: randomOrder);
    final exchange = imported.transactions.single;
    expect(
      exchange.id,
      'toss:63fa43033e6916635bb8083715ddaf997dab2216190bdece646276cb9509bee7',
    );
    expect(exchange.type, TransactionType.exchange);
    expect(exchange.asset.ticker, 'USD');
    expect(exchange.linkedAsset!.ticker, 'KRW');
    expect(exchange.quantity, 10);
    expect(exchange.price, 1316.5);
    final projected = PortfolioAccounting.project(
      openingHoldings: [],
      openingCashBalances: const {'KRW': 0, 'USD': 0},
      transactions: [exchange],
    );
    expect(projected.cashBalances, {'KRW': -13165, 'USD': 10});
    final again = BrokerImport(
      catalog: [],
      records: randomOrder.reversed.toList(),
    );
    expect(again.transactions.single.id, exchange.id);
    expect(imported.unpairedExchanges, [
      '2026-08-15 KRW: Unpaired exchange',
      '2026-08-15 KRW: Unpaired exchange',
      '2026-08-16 USD: Unpaired exchange',
    ]);
    expect(again.unpairedExchanges, imported.unpairedExchanges);
  });

  for (final (time, reverse) in [
    ('09:00:00.100', false),
    ('09:00:03', true),
    ('09:05:39', false),
    ('09:10:00', true),
  ]) {
    test(
      'pairs exchange at $time in the ${reverse ? 'USD' : 'KRW'} direction',
      () {
        final rows = [
          exchangeLeg(
            'EXCHANGE_OUT',
            reverse ? 'USD' : 'KRW',
            reverse ? -10 : -13000,
            '09:00:00',
            rate: reverse ? 1300 : null,
          ),
          exchangeLeg(
            'EXCHANGE_IN',
            reverse ? 'KRW' : 'USD',
            reverse ? 13000 : 10,
            time,
            rate: reverse ? null : 1300,
          ),
        ];
        final imported = BrokerImport(catalog: [], records: rows);
        final tx = imported.transactions.single;
        expect(imported.unpairedExchanges, isEmpty);
        expect(tx.type, TransactionType.exchange);
        expect(tx.date, DateTime.parse('2026-03-02T$time+09:00'));
        expect(tx.asset.currency, reverse ? 'KRW' : 'USD');
        expect(tx.linkedAsset!.currency, reverse ? 'USD' : 'KRW');
        expect(tx.quantity, reverse ? 13000 : 10);
        expect(tx.price, reverse ? 10 / 13000 : 1300);
        final projected = PortfolioAccounting.project(
          openingHoldings: [],
          transactions: [tx],
        );
        expect(
          projected.cashBalances['KRW'],
          closeTo(reverse ? 13000 : -13000, 1e-9),
        );
        expect(
          projected.cashBalances['USD'],
          closeTo(reverse ? -10 : 10, 1e-8),
        );
      },
    );
  }

  test('uses the reported rate to distinguish nearby exchanges', () {
    final rows = [
      exchangeLeg('EXCHANGE_OUT', 'KRW', -13013, '09:00:00', rate: 99),
      exchangeLeg('EXCHANGE_OUT', 'KRW', -14000, '09:00:03', rate: 1400),
      exchangeLeg('EXCHANGE_IN', 'USD', 10, '09:00:02', rate: 1300),
      exchangeLeg('EXCHANGE_IN', 'USD', 10, '09:00:01'),
      exchangeLeg('EXCHANGE_OUT', 'KRW', -13015, '09:30:00'),
      exchangeLeg('EXCHANGE_IN', 'USD', 10, '09:30:00', rate: 1300),
    ];
    final imported = BrokerImport(catalog: [], records: rows);
    expect(
      imported.transactions.map((tx) => (tx.date.second, tx.price)),
      unorderedEquals([(2, 1301.3), (1, 1400.0)]),
    );
    expect(imported.unpairedExchanges, [
      '2026-03-02 KRW: Unpaired exchange',
      '2026-03-02 USD: Unpaired exchange',
    ]);
  });

  test(
    'takes the closest eligible pair globally and breaks ties consistently',
    () {
      final rows = [
        exchangeLeg('EXCHANGE_OUT', 'KRW', -12000, '00:00:00'),
        exchangeLeg('EXCHANGE_OUT', 'KRW', -13000, '00:00:03'),
        exchangeLeg('EXCHANGE_IN', 'USD', 10, '00:00:02.900'),
        exchangeLeg('EXCHANGE_IN', 'USD', 20, '00:00:03.100'),
        exchangeLeg('EXCHANGE_IN', 'USD', 30, '00:10:03.000001'),
      ];
      final imported = BrokerImport(catalog: [], records: rows);
      expect(imported.transactions.map((tx) => tx.price), [1300, 600]);
      expect(imported.unpairedExchanges, ['2026-03-02 USD: Unpaired exchange']);
      final shuffled = [rows[4], rows[1], rows[3], rows[0], rows[2]];
      final again = BrokerImport(catalog: [], records: shuffled);
      expect(
        again.transactions.map((tx) => tx.toJson()),
        imported.transactions.map((tx) => tx.toJson()),
      );
      expect(again.unpairedExchanges, imported.unpairedExchanges);
    },
  );

  test('rejects an invalid exchange date even without a transaction time', () {
    final exchange = record('EXCHANGE_IN', {
      'transactionTime': null,
      'settlementDate': 'invalid',
    });
    expect(
      () => BrokerImport(catalog: [], records: [exchange]),
      throwsA(
        isA<BrokerImportException>().having(
          (error) => error.message,
          'message',
          contains('Invalid broker date'),
        ),
      ),
    );
  });

  test('duplicate records have distinct stable hashes across fetches', () {
    final buy = record('BUY', {'quantity': 1, 'price': 10});
    final deposit = record('DEPOSIT', {'netAmount': 5});
    final first = BrokerImport(catalog: [], records: [buy, deposit, buy]);
    final relabeled = {...buy, 'name': 'Updated name', 'quantity': 1.0};
    final second = BrokerImport(
      catalog: [],
      records: [relabeled, relabeled, deposit],
    );
    final ids = first.transactions.map((tx) => tx.id).toSet();
    expect(ids.length, 3);
    expect(
      ids.every((id) => RegExp(r'^toss:[0-9a-f]{64}$').hasMatch(id)),
      isTrue,
    );
    expect(second.transactions.map((tx) => tx.id), unorderedEquals(ids));
  });
}

Map<String, dynamic> record(
  String type, [
  Map<String, dynamic> fields = const {},
]) => {
  'type': type,
  'symbol': 'FUND',
  'name': 'Test Fund',
  'marketCountry': 'US',
  'currency': 'USD',
  'transactionTime': '2026-08-15T10:00:00',
  'settlementDate': '2026-08-16',
  ...fields,
};

Map<String, dynamic> exchangeLeg(
  String type,
  String currency,
  num amount,
  String time, {
  num? rate,
}) => {
  'type': type,
  'currency': currency,
  'netAmount': amount,
  'transactionTime': '2026-03-02T$time',
  'exchangeRate': rate,
};

Map<String, dynamic> kisRecord(
  String id,
  String type,
  double qty,
  double price,
  String time,
) => {
  'id': 'kis:20260815-$id',
  'type': type,
  'marketCountry': 'KR',
  'currency': 'KRW',
  'symbol': '012340',
  'name': 'KIS fund',
  'securityType': 'ETF',
  'quantity': qty,
  'price': price,
  'commission': 0,
  'tax': 0,
  'transactionTime': '2026-08-15T$time+09:00',
};
