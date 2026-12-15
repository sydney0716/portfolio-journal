import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/services/broker_import.dart';

void main() {
  test('maps trades and each cash type, including net dividend proceeds', () {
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
        record('SECURITIES_TRANSFER_IN'),
        record('SECURITIES_TRANSFER_OUT'),
        record('BUY', {'assetClass': 'OPTION'}),
        record('OTHER'),
      ],
    );
    final mapped = {for (final tx in imported.transactions) tx.type: tx};
    expect(
      mapped.keys,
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
    expect(imported.result.imported, 7);
    expect(imported.result.skipped, {
      BrokerSkipReason.securitiesTransfer: 2,
      BrokerSkipReason.unsupportedAsset: 1,
      BrokerSkipReason.unsupportedType: 1,
    });
  });

  test('pairs exchange legs by time and reproduces both cash changes', () {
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
    expect(imported.result.skipped, {BrokerSkipReason.unpairedExchange: 3});
    final exchange = imported.transactions.single;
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
