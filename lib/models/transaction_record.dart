import 'asset.dart';

enum Broker {
  toss('Toss'),
  kis('KIS');

  const Broker(this.label);

  final String label;
  String get transactionPrefix => '$name:';

  static Broker? fromTransactionId(String id) {
    for (final broker in values) {
      if (id.startsWith(broker.transactionPrefix)) return broker;
    }
    return null;
  }
}

enum TransactionType {
  buy,
  sell,
  dividend,
  deposit,
  withdrawal,
  fee,
  tax,
  interest,
  exchange,
}

typedef TransactionSide = TransactionType;

extension TransactionTypeLabels on TransactionType {
  String get label {
    return switch (this) {
      TransactionType.buy => 'Buy',
      TransactionType.sell => 'Sell',
      TransactionType.dividend => 'Dividend',
      TransactionType.deposit => 'Deposit',
      TransactionType.withdrawal => 'Withdrawal',
      TransactionType.fee => 'Fee',
      TransactionType.tax => 'Tax',
      TransactionType.interest => 'Interest',
      TransactionType.exchange => 'Exchange',
    };
  }

  bool get requiresQuantity {
    return switch (this) {
      TransactionType.buy ||
      TransactionType.sell ||
      TransactionType.dividend ||
      TransactionType.exchange => true,
      TransactionType.deposit ||
      TransactionType.withdrawal ||
      TransactionType.fee ||
      TransactionType.tax ||
      TransactionType.interest => false,
    };
  }
}

class TransactionRecord {
  TransactionRecord({
    required this.id,
    required this.asset,
    TransactionType? type,
    TransactionSide? side,
    required this.date,
    required this.quantity,
    required this.price,
    required this.fees,
    required this.tax,
    required this.memo,
    this.linkedAsset,
  }) : assert(type != null || side != null, 'Transaction type is required.'),
       assert(
         type == null || side == null || type == side,
         'Transaction type and side must match when both are provided.',
       ),
       type = type ?? side!;

  final String id;
  final Asset asset;
  final TransactionType type;
  final DateTime date;
  final double quantity;
  final double price;
  final double fees;
  final double tax;
  final String memo;
  final Asset? linkedAsset;

  Broker? get broker => Broker.fromTransactionId(id);

  TransactionRecord withDate(DateTime date) => TransactionRecord(
    id: id,
    asset: asset,
    type: type,
    date: date,
    quantity: quantity,
    price: price,
    fees: fees,
    tax: tax,
    memo: memo,
    linkedAsset: linkedAsset,
  );

  factory TransactionRecord.fromJson(Map<String, dynamic> json) {
    final asset = Asset.fromJson(json['asset'] as Map<String, dynamic>);
    return TransactionRecord(
      id: json['id'] as String,
      asset: asset,
      type: TransactionType.values.byName(
        (json['type'] ?? json['side']) as String,
      ),
      date: DateTime.parse(json['date'] as String),
      quantity: (json['quantity'] as num).toDouble(),
      price: (json['price'] as num).toDouble(),
      fees: (json['fees'] as num).toDouble(),
      tax: (json['tax'] as num).toDouble(),
      memo: json['memo'] as String,
      linkedAsset: json['linkedAsset'] != null
          ? Asset.fromJson(json['linkedAsset'] as Map<String, dynamic>)
          : null,
    );
  }

  TransactionSide get side => type;
  double get grossAmount => quantity * price;
  double get totalCost => grossAmount + fees + tax;
  double get cashImpact {
    return switch (type) {
      TransactionType.buy => -totalCost,
      TransactionType.sell => grossAmount - fees - tax,
      TransactionType.dividend => grossAmount - fees - tax,
      TransactionType.deposit => grossAmount,
      TransactionType.withdrawal => -grossAmount,
      TransactionType.fee => -grossAmount,
      TransactionType.tax => -grossAmount,
      TransactionType.interest => grossAmount,
      TransactionType.exchange => grossAmount,
    };
  }

  bool get hasQuantity => type.requiresQuantity;
  String get typeLabel => type.label;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'asset': asset.toJson(),
      'type': type.name,
      'date': date.toUtc().toIso8601String(),
      'quantity': quantity,
      'price': price,
      'fees': fees,
      'tax': tax,
      'memo': memo,
      if (linkedAsset != null) 'linkedAsset': linkedAsset!.toJson(),
    };
  }
}
