import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/models.dart';
import '../models/utc_timestamp.dart';

typedef BrokerHistory = ({
  List<Map<String, dynamic>> records,
  List<BrokerHolding> holdings,
  bool tradeDatesAvailable,
});

typedef BrokerHolding = ({String ticker, String market, double quantity});
typedef BrokerHoldingMismatch = ({
  String ticker,
  double ledgerQuantity,
  double brokerQuantity,
});

List<BrokerHoldingMismatch> compareBrokerHoldings(
  Iterable<Holding> ledger,
  Iterable<BrokerHolding> broker,
) {
  final quantities = <String, double>{};
  final expected = <String, double>{};
  for (final holding in ledger) {
    final ticker = _holdingSymbol(holding.asset.ticker, holding.asset.market);
    quantities.update(
      ticker,
      (value) => value + holding.quantity,
      ifAbsent: () => holding.quantity,
    );
  }
  for (final holding in broker) {
    final ticker = _holdingSymbol(holding.ticker, holding.market);
    expected.update(
      ticker,
      (value) => value + holding.quantity,
      ifAbsent: () => holding.quantity,
    );
  }
  final tickers = {...quantities.keys, ...expected.keys}.toList()..sort();
  return List.unmodifiable([
    for (final ticker in tickers)
      if (((quantities[ticker] ?? 0) - (expected[ticker] ?? 0)).abs() > 1e-12)
        (
          ticker: ticker,
          ledgerQuantity: quantities[ticker] ?? 0,
          brokerQuantity: expected[ticker] ?? 0,
        ),
  ]);
}

String _holdingSymbol(String ticker, String market) {
  final symbol = ticker.toUpperCase();
  return market.toUpperCase() == 'KR'
      ? symbol.replaceFirst(RegExp(r'\.(KS|KQ)$'), '')
      : symbol;
}

class BrokerImportException implements Exception {
  const BrokerImportException(this.message);

  factory BrokerImportException.transaction(
    DateTime date,
    String ticker,
    String message,
  ) => BrokerImportException(
    '${date.toUtc().add(const Duration(hours: 9)).toIso8601String().split('T').first} $ticker: $message',
  );

  final String message;

  @override
  String toString() => message;
}

class BrokerImport {
  BrokerImport({
    required List<Map<String, dynamic>> records,
    List<Map<String, dynamic>> kisRecords = const [],
    required Iterable<Asset> catalog,
    bool tradeDatesAvailable = true,
  }) {
    final mapper = _BrokerMapper(catalog);
    mapper.mapToss(records, tradeDatesAvailable: tradeDatesAvailable);
    mapper.mapKis(kisRecords);
    assets = List.unmodifiable(mapper.assets.values);
    transactions = List.unmodifiable(mapper.transactions);
    unpairedExchanges = List.unmodifiable(mapper.unpairedExchanges);
    tradeDateIssues = List.unmodifiable(
      !tradeDatesAvailable
          ? ['Toss trade dates unavailable']
          : (mapper.tradeDateIssues..sort()),
    );
    _tossTradeDates = mapper.tossTradeDates;
  }

  late final List<Asset> assets;
  late final List<TransactionRecord> transactions;
  late final List<String> unpairedExchanges;
  late final List<String> tradeDateIssues;
  late final Map<String, _TossTradeDates> _tossTradeDates;

  List<TransactionRecord> mergeWith(List<TransactionRecord> existing) =>
      _mergeBrokerTransactions(existing, transactions, _tossTradeDates);
}

typedef _TossTradeDates = ({
  DateTime settlementTime,
  int settlementDay,
  DateTime? fill,
});

List<TransactionRecord> _mergeBrokerTransactions(
  List<TransactionRecord> existing,
  List<TransactionRecord> fetched,
  Map<String, _TossTradeDates> tradeDates,
) {
  final fetchedIds = {for (final transaction in fetched) transaction.id};
  final byId = {
    for (final transaction in existing) transaction.id: transaction,
  };
  // Reserve exact IDs before considering a changed Toss ID.
  final unmatchedToss = <_TossMatch, List<TransactionRecord>>{};
  for (final transaction in existing) {
    if (transaction.broker == Broker.toss &&
        !fetchedIds.contains(transaction.id)) {
      (unmatchedToss[_tossMatch(transaction)] ??= []).add(transaction);
    }
  }

  final matched = <String, TransactionRecord>{};
  for (final transaction in fetched) {
    if (transaction.broker != Broker.toss || byId.containsKey(transaction.id)) {
      continue;
    }
    final dates = tradeDates[transaction.id];
    final options = unmatchedToss[_tossMatch(transaction)];
    if (options == null || options.isEmpty) continue;
    final days = {
      _kstDay(transaction.date),
      if (dates != null) ...[
        _kstDay(dates.settlementTime),
        dates.settlementDay,
      ],
    };
    final exactTime = options.indexWhere(
      (item) =>
          item.date == transaction.date || item.date == dates?.settlementTime,
    );
    final index = exactTime >= 0
        ? exactTime
        : options.indexWhere((item) => days.contains(_kstDay(item.date)));
    if (index >= 0) {
      matched[transaction.id] = options.removeAt(index);
    }
  }

  // Without a fill, a corrected trade can only be identified by its signature
  // and settlement window. Require a unique match on both sides of that window.
  final possible = <String, List<TransactionRecord>>{};
  final claims = <String, int>{};
  for (final transaction in fetched) {
    final dates = tradeDates[transaction.id];
    if (dates == null ||
        dates.fill != null ||
        byId.containsKey(transaction.id) ||
        matched.containsKey(transaction.id)) {
      continue;
    }
    final options = unmatchedToss[_tossMatch(transaction)] ?? const [];
    final eligible = [
      for (final item in options)
        if (_canMatchWithinSettlementWindow(transaction, item, dates)) item,
    ];
    possible[transaction.id] = eligible;
    for (final item in eligible) {
      claims.update(item.id, (count) => count + 1, ifAbsent: () => 1);
    }
  }
  for (final MapEntry(key: id, value: options) in possible.entries) {
    if (options.length == 1 && claims[options.single.id] == 1) {
      matched[id] = options.single;
    }
  }

  final merged = {...byId};
  final preserveDates = {
    for (final transaction in existing)
      if (!fetchedIds.contains(transaction.id)) transaction.id,
  };
  final settlementTimes = <String, DateTime>{};
  for (final transaction in fetched) {
    final previous = byId[transaction.id] ?? matched[transaction.id];
    final dates = tradeDates[transaction.id];
    if (dates != null) {
      final id = previous?.id ?? transaction.id;
      preserveDates.add(id);
      if (transaction.type == TransactionType.sell) {
        settlementTimes[id] = dates.settlementTime;
      }
      merged[id] = previous == null
          ? transaction
          : dates.fill == null
          ? previous
          : previous.withDate(dates.fill!);
    } else if (!matched.containsKey(transaction.id)) {
      merged[transaction.id] = transaction;
    }
  }
  return orderBrokerTransactions(
    merged.values,
    existing: existing,
    preserveDates: preserveDates,
    settlementTimes: settlementTimes,
  );
}

bool _canMatchWithinSettlementWindow(
  TransactionRecord fetched,
  TransactionRecord existing,
  _TossTradeDates dates,
) {
  final offset = dates.settlementDay - _kstDay(existing.date);
  return offset >= 0 &&
      offset <= const Duration(days: 14).inMilliseconds &&
      (fetched.asset.ticker == existing.asset.ticker ||
          _isIsin(fetched.asset.ticker) ||
          _isIsin(existing.asset.ticker));
}

bool _isIsin(String symbol) =>
    RegExp(r'^[A-Z]{2}[A-Z0-9]{9}[0-9]$').hasMatch(symbol);

typedef _TossMatch = ({
  TransactionType type,
  String currency,
  double quantity,
  double price,
  double fees,
  double tax,
});

_TossMatch _tossMatch(TransactionRecord transaction) => (
  type: transaction.type,
  currency: transaction.asset.currency,
  quantity: transaction.quantity,
  price: transaction.price,
  fees: transaction.fees,
  tax: transaction.tax,
);

List<TransactionRecord> orderBrokerTransactions(
  Iterable<TransactionRecord> transactions, {
  List<TransactionRecord> existing = const [],
  Set<String> preserveDates = const {},
  Map<String, DateTime> settlementTimes = const {},
}) {
  final existingBuyOrder = {
    for (final (index, transaction) in existing.indexed)
      if (transaction.broker != null && transaction.type == TransactionType.buy)
        transaction.id: (transaction.date, index),
  };
  final firstSell = <(String, int), DateTime>{};
  final ordered = transactions.toList();
  for (final transaction in ordered) {
    if (transaction.type != TransactionType.sell) continue;
    // Keep legacy buy clamping based on the sell's original broker timestamp.
    final date = settlementTimes[transaction.id] ?? transaction.date;
    final key = (transaction.asset.ticker, _kstDay(date));
    firstSell.update(
      key,
      (existing) => date.isBefore(existing) ? date : existing,
      ifAbsent: () => date,
    );
  }
  DateTime effectiveDate(TransactionRecord transaction) {
    if (transaction.type != TransactionType.buy ||
        transaction.broker == null ||
        preserveDates.contains(transaction.id)) {
      return transaction.date;
    }
    final sell =
        firstSell[(transaction.asset.ticker, _kstDay(transaction.date))];
    return sell != null && transaction.date.isAfter(sell)
        ? sell
        : transaction.date;
  }

  // The persisted date can have been clamped to a sell. Preserve the lot
  // order for existing buys that still share that timestamp after the merge.
  (DateTime, int) buyOrder(TransactionRecord transaction, DateTime date) {
    final previous = existingBuyOrder[transaction.id];
    if (previous != null && previous.$1 == date) return previous;
    return (transaction.date, existing.length);
  }

  final dated =
      [
        for (final transaction in ordered)
          (transaction, effectiveDate(transaction)),
      ]..sort((a, b) {
        final dateOrder = a.$2.compareTo(b.$2);
        if (dateOrder != 0) return dateOrder;
        final aBuy = a.$1.broker != null && a.$1.type == TransactionType.buy;
        final bBuy = b.$1.broker != null && b.$1.type == TransactionType.buy;
        if (aBuy != bBuy) return aBuy ? -1 : 1;
        if (aBuy) {
          final aOrder = buyOrder(a.$1, a.$2);
          final bOrder = buyOrder(b.$1, b.$2);
          final time = aOrder.$1.compareTo(bOrder.$1);
          if (time != 0) return time;
          final index = aOrder.$2.compareTo(bOrder.$2);
          if (index != 0) return index;
        }
        return a.$1.id.compareTo(b.$1.id);
      });
  return [
    for (final (transaction, date) in dated)
      date == transaction.date ? transaction : transaction.withDate(date),
  ];
}

int _kstDay(DateTime date) {
  final kst = date.toUtc().add(const Duration(hours: 9));
  return DateTime.utc(kst.year, kst.month, kst.day).millisecondsSinceEpoch;
}

class _BrokerMapper {
  _BrokerMapper(Iterable<Asset> catalog)
    : assets = {for (final asset in catalog) asset.ticker.toUpperCase(): asset};

  final Map<String, Asset> assets;
  final List<TransactionRecord> transactions = [];
  final List<String> unpairedExchanges = [];
  final List<String> tradeDateIssues = [];
  final Map<String, _TossTradeDates> tossTradeDates = {};
  final Map<String, int> _occurrences = {};

  void mapToss(
    List<Map<String, dynamic>> records, {
    required bool tradeDatesAvailable,
  }) {
    final outgoing = <_BrokerRecord>[];
    final incoming = <_BrokerRecord>[];
    for (final json in records) {
      final type = json['type'];
      switch (type) {
        case 'EXCHANGE_OUT':
          outgoing.add(_BrokerRecord(json));
        case 'EXCHANGE_IN':
          incoming.add(_BrokerRecord(json));
        case 'BUY' || 'SELL' || 'DIVIDEND' || 'SECURITIES_TRANSFER_IN':
          if (json['assetClass'] != null && json['assetClass'] != 'STOCK') {
            continue;
          }
          final record = _BrokerRecord(json);
          final isDividend = type == 'DIVIDEND';
          final isTransfer = type == 'SECURITIES_TRANSFER_IN';
          final asset = isDividend && json['symbol'] == null
              ? _cash(record)
              : _security(record);
          final tax = record.number('tax', missing: 0).abs();
          final fees = record.number('commission', missing: 0).abs();
          final isTrade = !isDividend && !isTransfer;
          final fill = isTrade && tradeDatesAvailable
              ? record.fillTime()
              : null;
          final symbol = json['symbol'];
          if (isTrade &&
              fill == null &&
              tradeDatesAvailable &&
              symbol is String &&
              symbol.isNotEmpty &&
              !_isIsin(symbol)) {
            final day = DateTime.fromMillisecondsSinceEpoch(
              _kstDay(record.date),
              isUtc: true,
            ).toIso8601String().substring(0, 10);
            tradeDateIssues.add('$day $symbol: No matching Toss order');
          }
          _add(
            record,
            asset: asset,
            type: switch (type) {
              'BUY' || 'SECURITIES_TRANSFER_IN' => TransactionType.buy,
              'SELL' => TransactionType.sell,
              _ => TransactionType.dividend,
            },
            quantity: isDividend ? 1 : record.number('quantity'),
            price: isDividend
                ? record.number('netAmount') + tax + fees
                : isTransfer
                ? 0
                : record.number('price'),
            fees: fees,
            tax: tax,
            memo: isTransfer ? 'Transfer in' : '',
            tradeDates: isTrade
                ? (
                    settlementTime: record.date,
                    settlementDay: record.settlementDay,
                    fill: fill,
                  )
                : null,
          );
        case 'DEPOSIT' || 'WITHDRAWAL' || 'FEE' || 'INTEREST':
          final record = _BrokerRecord(json);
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
      }
    }
    _pairExchanges(outgoing, incoming);
  }

  void _pairExchanges(
    List<_BrokerRecord> outgoing,
    List<_BrokerRecord> incoming,
  ) {
    const window = Duration(minutes: 10);
    outgoing.sort((a, b) => a.date.compareTo(b.date));
    final timedIncoming =
        incoming.where((row) => row.hasTransactionTime).toList()
          ..sort((a, b) => a.date.compareTo(b.date));
    final candidates =
        <({_BrokerRecord source, _BrokerRecord target, int gap})>[];
    var firstInWindow = 0;
    for (final source in outgoing.where((row) => row.hasTransactionTime)) {
      final earliest = source.date.subtract(window);
      final latest = source.date.add(window);
      while (firstInWindow < timedIncoming.length &&
          timedIncoming[firstInWindow].date.isBefore(earliest)) {
        firstInWindow++;
      }
      for (var i = firstInWindow; i < timedIncoming.length; i++) {
        final target = timedIncoming[i];
        if (target.date.isAfter(latest)) break;
        final usd = switch ((
          source.json['currency'],
          target.json['currency'],
        )) {
          ('USD', 'KRW') => source,
          ('KRW', 'USD') => target,
          _ => null,
        };
        if (usd == null) continue;
        final krw = identical(usd, source) ? target : source;
        final rateLeg = usd.json['exchangeRate'] != null ? usd : krw;
        if (rateLeg.json['exchangeRate'] != null) {
          final rate = rateLeg.number('exchangeRate');
          final actual = (krw.number('netAmount') / usd.number('netAmount'))
              .abs();
          final tolerance = rate * 0.001;
          if (rate <= 0 ||
              !(actual >= rate - tolerance && actual <= rate + tolerance)) {
            continue;
          }
        }
        candidates.add((
          source: source,
          target: target,
          gap: source.date.difference(target.date).inMicroseconds.abs(),
        ));
      }
    }
    // Compare every eligible pair before consuming legs. Use the existing
    // stable-key order for ties, including the old exact-time matches.
    candidates.sort((a, b) {
      final gap = a.gap.compareTo(b.gap);
      if (gap != 0) return gap;
      final source = a.source.stableKey.compareTo(b.source.stableKey);
      if (source != 0) return source;
      return a.target.stableKey.compareTo(b.target.stableKey);
    });
    final paired = <_BrokerRecord>{};
    for (final (:source, :target, gap: _) in candidates) {
      if (paired.contains(source) || paired.contains(target)) continue;
      paired
        ..add(source)
        ..add(target);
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
    unpairedExchanges.addAll(
      [
        for (final leg in outgoing.followedBy(incoming))
          if (!paired.contains(leg))
            BrokerImportException.transaction(
              leg.date,
              (leg.json['currency'] ?? 'Unknown currency').toString(),
              'Unpaired exchange',
            ).message,
      ]..sort(),
    );
  }

  void mapKis(List<Map<String, dynamic>> records) {
    for (final json in records) {
      final record = _BrokerRecord(json);
      final id = json['id'];
      if (id is! String ||
          id.length <= Broker.kis.transactionPrefix.length ||
          !id.startsWith(Broker.kis.transactionPrefix)) {
        record.fail('Invalid KIS record ID.');
      }
      final type = switch (json['type']) {
        'BUY' => TransactionType.buy,
        'SELL' => TransactionType.sell,
        'DIVIDEND' => TransactionType.dividend,
        _ => record.fail('Unsupported KIS transaction type.'),
      };
      final memo = json['memo'];
      if (memo != null && memo is! String) record.fail('Invalid KIS memo.');
      transactions.add(
        TransactionRecord(
          id: id,
          asset: _security(record, requireSecurityType: true),
          type: type,
          date: record.date,
          quantity: record.number('quantity'),
          price: record.number('price'),
          fees: record.number('commission'),
          tax: record.number('tax'),
          memo: memo as String? ?? '',
        ),
      );
    }
  }

  Asset _security(_BrokerRecord record, {bool requireSecurityType = false}) {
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
    if (requireSecurityType && record.json['securityType'] is! String) {
      record.fail('Toss security metadata is unavailable.');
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

  Asset _cash(_BrokerRecord record) {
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
    _BrokerRecord record, {
    required Asset asset,
    required TransactionType type,
    required double quantity,
    required double price,
    double fees = 0,
    double tax = 0,
    Asset? linkedAsset,
    _BrokerRecord? exchangeSource,
    String memo = '',
    _TossTradeDates? tradeDates,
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
    final id = '${Broker.toss.transactionPrefix}$digest';
    if (tradeDates != null) tossTradeDates[id] = tradeDates;
    transactions.add(
      TransactionRecord(
        id: id,
        asset: asset,
        type: type,
        date: tradeDates?.fill ?? record.date,
        quantity: quantity,
        price: price,
        fees: fees,
        tax: tax,
        memo: memo,
        linkedAsset: linkedAsset,
      ),
    );
  }
}

class _BrokerRecord {
  _BrokerRecord(this.json) {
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
        '${time ?? settlement ?? 'Unknown date'} $ticker: Invalid broker date.',
      );
    }
  }

  final Map<String, dynamic> json;
  late final DateTime date;
  late final bool hasTransactionTime;

  int get settlementDay {
    final settlement = json['settlementDate'];
    final dateLabel = settlement is String
        ? DateTime.tryParse('${settlement}T00:00:00Z')
        : null;
    return dateLabel?.millisecondsSinceEpoch ?? _kstDay(date);
  }

  DateTime? fillTime() {
    final value = json['filledAt'];
    if (value == null) return null;
    try {
      return parseOffsetTimestamp(value, field: 'Toss fill date');
    } on FormatException {
      fail('Invalid Toss fill date.');
    }
  }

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

  late final String stableKey = jsonEncode([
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
