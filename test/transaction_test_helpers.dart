import 'package:portfolio_journal/models/models.dart';

const testTransactionAsset = Asset(
  ticker: 'AAPL',
  name: 'Apple Inc.',
  type: AssetType.stock,
  market: 'US',
  sector: 'Technology',
);

TransactionRecord testTransaction({
  String id = 'txn',
  Asset asset = testTransactionAsset,
  TransactionType type = TransactionType.buy,
  DateTime? date,
  double quantity = 1,
  double price = 100,
  double fees = 0,
  double tax = 0,
  String memo = '',
  Asset? linkedAsset,
}) {
  return TransactionRecord(
    id: id,
    asset: asset,
    type: type,
    date: date ?? DateTime(2026, 6, 1),
    quantity: quantity,
    price: price,
    fees: fees,
    tax: tax,
    memo: memo,
    linkedAsset: linkedAsset,
  );
}
