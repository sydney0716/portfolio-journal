import 'package:portfolio_journal/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../transaction_test_helpers.dart';

void main() {
  group('TransactionRecord', () {
    test('labels all MVP transaction types', () {
      expect(TransactionType.buy.label, 'Buy');
      expect(TransactionType.sell.label, 'Sell');
      expect(TransactionType.dividend.label, 'Dividend');
      expect(TransactionType.deposit.label, 'Deposit');
      expect(TransactionType.withdrawal.label, 'Withdrawal');
      expect(TransactionType.fee.label, 'Fee');
      expect(TransactionType.tax.label, 'Tax');
    });

    test('calculates signed cash impact for ledger entries', () {
      final buy = testTransaction(
        id: 'buy',
        date: DateTime(2026, 6, 1),
        quantity: 2,
        price: 100,
        fees: 1,
        tax: 2,
      );
      final sell = testTransaction(
        id: 'sell',
        type: TransactionType.sell,
        date: DateTime(2026, 6, 2),
        quantity: 2,
        price: 100,
        fees: 1,
        tax: 2,
      );
      final deposit = testTransaction(
        id: 'deposit',
        type: TransactionType.deposit,
        date: DateTime(2026, 6, 3),
        price: 500,
      );
      final fee = testTransaction(
        id: 'fee',
        type: TransactionType.fee,
        date: DateTime(2026, 6, 4),
        price: 12,
      );

      expect(buy.cashImpact, -203);
      expect(sell.cashImpact, 197);
      expect(deposit.cashImpact, 500);
      expect(fee.cashImpact, -12);
    });

    test(
      'reads legacy side JSON and writes only explicit transaction type',
      () {
        final transaction = TransactionRecord.fromJson({
          'id': 'txn-1',
          'asset': testTransactionAsset.toJson(),
          'side': 'sell',
          'date': '2026-06-01T00:00:00.000',
          'quantity': 3,
          'price': 50,
          'fees': 1,
          'tax': 0,
          'memo': 'legacy record',
        });

        expect(transaction.type, TransactionType.sell);
        expect(transaction.side, TransactionSide.sell);
        expect(transaction.typeLabel, 'Sell');
        final json = transaction.toJson();
        expect(json['type'], 'sell');
        expect(json.containsKey('side'), isFalse);
      },
    );

    test(
      'current Korean transaction JSON preserves fractional execution prices',
      () {
        final transaction = TransactionRecord.fromJson({
          'id': 'txn-kr',
          'asset': const Asset(
            ticker: '005930.KS',
            name: 'Samsung Electronics',
            type: AssetType.stock,
            market: 'KR',
            sector: 'Semiconductors',
            currency: 'KRW',
          ).toJson(),
          'type': 'buy',
          'date': '2026-06-01T00:00:00.000',
          'quantity': 90,
          'price': 62.1,
          'fees': 0,
          'tax': 0,
          'memo': 'legacy scaled quote',
        });

        expect(transaction.price, 62.1);
      },
    );
  });
}
