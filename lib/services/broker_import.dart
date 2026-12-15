import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/models.dart';
import '../models/utc_timestamp.dart';

enum BrokerSkipReason {
  unsettled('Unsettled'),
  cancellation('Cancellations'),
  securitiesTransfer('Securities transfers'),
  unpairedExchange('Unpaired exchange rows'),
  unsupportedAsset('Unsupported assets'),
  unsupportedType('Unsupported types');

  const BrokerSkipReason(this.label);
  final String label;
}

typedef BrokerHistory = ({
  List<Map<String, dynamic>> records,
  Map<BrokerSkipReason, int> skipped,
});

class BrokerSyncResult {
  const BrokerSyncResult({required this.imported, required this.skipped});

  final int imported;
  final Map<BrokerSkipReason, int> skipped;

  int get skippedCount => skipped.values.fold(0, (sum, count) => sum + count);
}

class BrokerImportException implements Exception {
  const BrokerImportException(this.message);

  factory BrokerImportException.transaction(
    DateTime date,
    String ticker,
    String message,
  ) => BrokerImportException(
    '${date.toUtc().add(const Duration(hours: 9)).toIso8601String().split('T').first} · $ticker: $message',
  );

  final String message;

  @override
  String toString() => message;
}

class BrokerImport {
  BrokerImport({
    required List<Map<String, dynamic>> records,
    required Iterable<Asset> catalog,
    Map<BrokerSkipReason, int> skipped = const {},
  }) {
    final mapper = _TossMapper(catalog, skipped);
    mapper.map(records);
    assets = List.unmodifiable(mapper.assets.values);
    transactions = List.unmodifiable(mapper.transactions);
    result = BrokerSyncResult(
      imported: transactions.length,
      skipped: Map.unmodifiable(mapper.skipped),
    );
  }

  static const tossPrefix = 'toss:';
  static const brokerPrefixes = [tossPrefix, 'kis:'];

  late final List<Asset> assets;
  late final List<TransactionRecord> transactions;
  late final BrokerSyncResult result;
}

class _TossMapper {
  _TossMapper(Iterable<Asset> catalog, Map<BrokerSkipReason, int> skipped)
    : assets = {for (final asset in catalog) asset.ticker.toUpperCase(): asset},
      skipped = Map.of(skipped);

  final Map<String, Asset> assets;
  final List<TransactionRecord> transactions = [];
  final Map<BrokerSkipReason, int> skipped;
  final Map<String, int> _occurrences = {};

  void map(List<Map<String, dynamic>> records) {
    final exchanges = <DateTime, List<_TossRecord>>{};
    for (final json in records) {
      final type = json['type'];
      switch (type) {
        case 'SECURITIES_TRANSFER_IN' || 'SECURITIES_TRANSFER_OUT':
          _skip(BrokerSkipReason.securitiesTransfer);
        case 'EXCHANGE_OUT' || 'EXCHANGE_IN':
          final record = _TossRecord(json);
          if (record.hasTransactionTime) {
            (exchanges[record.date] ??= []).add(record);
          } else {
            _skip(BrokerSkipReason.unpairedExchange);
          }
        case 'BUY' || 'SELL' || 'DIVIDEND':
          if (json['assetClass'] != null && json['assetClass'] != 'STOCK') {
            _skip(BrokerSkipReason.unsupportedAsset);
            continue;
          }
          final record = _TossRecord(json);
          final isDividend = type == 'DIVIDEND';
          final asset = isDividend && json['symbol'] == null
              ? _cash(record)
              : _security(record);
          final tax = record.number('tax', missing: 0).abs();
          final fees = record.number('commission', missing: 0).abs();
          _add(
            record,
            asset: asset,
            type: switch (type) {
              'BUY' => TransactionType.buy,
              'SELL' => TransactionType.sell,
              _ => TransactionType.dividend,
            },
            quantity: isDividend ? 1 : record.number('quantity'),
            price: isDividend
                ? record.number('netAmount') + tax + fees
                : record.number('price'),
            fees: fees,
            tax: tax,
          );
        case 'DEPOSIT' || 'WITHDRAWAL' || 'FEE' || 'INTEREST':
          final record = _TossRecord(json);
          final amount = record.number('netAmount');
          _add(
            record,
            asset: _cash(record),
            type: switch (type) {
              'DEPOSIT' => TransactionType.deposit,
              'WITHDRAWAL' => TransactionType.withdrawal,
              'FEE' => TransactionType.fee,
              _ => TransactionType.interest,
            },
            quantity: 1,
            price: type == 'WITHDRAWAL' || type == 'FEE'
                ? amount.abs()
                : amount,
          );
        default:
          _skip(BrokerSkipReason.unsupportedType);
      }
    }
    for (final rows in exchanges.values) {
      rows.sort((a, b) => a.stableKey.compareTo(b.stableKey));
      final incoming = rows
          .where((row) => row.json['type'] == 'EXCHANGE_IN')
          .toList();
      for (final source in rows.where(
        (row) => row.json['type'] == 'EXCHANGE_OUT',
      )) {
        final match = incoming.indexWhere(
          (row) => row.currency != source.currency,
        );
        if (match < 0) {
          _skip(BrokerSkipReason.unpairedExchange);
          continue;
        }
        final target = incoming.removeAt(match);
        final quantity = target.number('netAmount');
        if (quantity <= 0) target.fail('Invalid exchange proceeds.');
        _add(
          target,
          asset: _cash(target),
          linkedAsset: _cash(source),
          type: TransactionType.exchange,
          quantity: quantity,
          price: source.number('netAmount').abs() / quantity,
          exchangeSource: source,
        );
      }
      for (final _ in incoming) {
        _skip(BrokerSkipReason.unpairedExchange);
      }
    }
  }

  void _skip(BrokerSkipReason reason) =>
      skipped.update(reason, (count) => count + 1, ifAbsent: () => 1);

  Asset _security(_TossRecord record) {
    final ticker = record.json['symbol'];
    final market = record.json['marketCountry'];
    if (ticker is! String ||
        ticker.trim().isEmpty ||
        ticker.trim() != ticker ||
        ticker.length > 64 ||
        (market != 'KR' && market != 'US')) {
      record.fail('Invalid security identity.');
    }
    final symbol = ticker.toUpperCase();
    Asset? existing = assets[symbol];
    if (existing == null && market == 'KR') {
      final candidates = [assets['$symbol.KS'], assets['$symbol.KQ']]
          .whereType<Asset>()
          .where((asset) => asset.market.toUpperCase() == market)
          .toList();
      if (candidates.length > 1) record.fail('Ambiguous catalog ticker.');
      existing = candidates.firstOrNull;
    }
    if (existing != null) {
      if (existing.market.toUpperCase() != market ||
          existing.currency != record.currency ||
          existing.type == AssetType.cash) {
        record.fail('Broker security conflicts with the catalog.');
      }
      return existing;
    }
    final name = record.json['name'];
    if (name is! String || name.trim().isEmpty || name.length > 200) {
      record.fail('Broker security name is unavailable.');
    }
    return assets[symbol] = Asset(
      ticker: symbol,
      name: name,
      market: market as String,
      type: record.json['securityType'] == 'ETF'
          ? AssetType.etf
          : AssetType.stock,
      currency: record.currency,
      sector: '',
    );
  }

  Asset _cash(_TossRecord record) {
    final currency = record.currency;
    final existing = assets[currency];
    if (existing != null) {
      if (existing.type != AssetType.cash || existing.currency != currency) {
        record.fail('Cash currency conflicts with the catalog.');
      }
      return existing;
    }
    return assets[currency] = Asset(
      ticker: currency,
      name: currency,
      type: AssetType.cash,
      market: currency == 'USD' ? 'US' : 'KR',
      sector: 'Cash',
      currency: currency,
    );
  }

  void _add(
    _TossRecord record, {
    required Asset asset,
    required TransactionType type,
    required double quantity,
    required double price,
    double fees = 0,
    double tax = 0,
    Asset? linkedAsset,
    _TossRecord? exchangeSource,
  }) {
    final key = jsonEncode([
      record.stableKey,
      if (exchangeSource != null) exchangeSource.stableKey,
    ]);
    final index = _occurrences.update(
      key,
      (value) => value + 1,
      ifAbsent: () => 0,
    );
    final digest = sha256.convert(utf8.encode(jsonEncode([key, index])));
    transactions.add(
      TransactionRecord(
        id: '${BrokerImport.tossPrefix}$digest',
        asset: asset,
        type: type,
        date: record.date,
        quantity: quantity,
        price: price,
        fees: fees,
        tax: tax,
        memo: '',
        linkedAsset: linkedAsset,
      ),
    );
  }
}

class _TossRecord {
  _TossRecord(this.json) {
    final time = json['transactionTime'];
    final settlement = json['settlementDate'];
    hasTransactionTime = time != null;
    final value =
        time ?? (settlement is String ? '${settlement}T00:00:00' : null);
    try {
      final offset = RegExp(r'(Z|[+-]\d{2}:\d{2})$', caseSensitive: false);
      date = parseOffsetTimestamp(
        value is String && !offset.hasMatch(value) ? '$value+09:00' : value,
        field: 'broker date',
      );
    } on FormatException {
      throw BrokerImportException(
        '${time ?? settlement ?? 'Unknown date'} · $ticker: Invalid broker date.',
      );
    }
  }

  final Map<String, dynamic> json;
  late final DateTime date;
  late final bool hasTransactionTime;

  String get ticker =>
      (json['symbol'] ?? json['currency'] ?? 'Unknown ticker').toString();

  String get currency => switch (json['currency']) {
    final String value when value == 'KRW' || value == 'USD' => value,
    _ => fail('Unsupported broker currency.'),
  };

  double number(String field, {double? missing}) {
    final value = json[field];
    if (value == null && missing != null) return missing;
    if (value is! num || !value.isFinite) fail('Invalid broker $field.');
    return value.toDouble();
  }

  Never fail(String message) =>
      throw BrokerImportException.transaction(date, ticker, message);

  String get stableKey => jsonEncode([
    json['type'],
    json['marketCountry'],
    json['currency'],
    json['symbol'],
    json['assetClass'],
    for (final key in [
      'quantity',
      'price',
      'amount',
      'commission',
      'tax',
      'netAmount',
      'exchangeRate',
    ])
      if (json[key] == null) null else number(key),
    json['settlementDate'],
    if (hasTransactionTime) date.toIso8601String(),
  ]);
}
