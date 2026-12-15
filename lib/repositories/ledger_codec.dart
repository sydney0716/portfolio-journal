import '../accounting/portfolio_accounting.dart';
import '../models/asset_profile.dart';
import '../models/note.dart';
import '../models/transaction_record.dart';
import '../models/utc_timestamp.dart';

class LedgerTransactionFormatException extends FormatException {
  const LedgerTransactionFormatException(super.message, this.transactionId);

  final String? transactionId;
}

/// Strict, lossless boundary for the canonical ledger shared with the server.
class LedgerCodec {
  const LedgerCodec._();

  static const currentVersion = 3;

  static Map<String, dynamic> decode(
    Map<String, dynamic> input, {
    bool preserveVersion = false,
  }) {
    final version = input['ledgerSchemaVersion'];
    if (version is! int || (version < 1 || version > currentVersion)) {
      throw const FormatException('Unsupported ledger schema.');
    }
    final keys = {
      'ledgerSchemaVersion',
      'calculationPolicyVersion',
      'baseCurrency',
      'cashBalances',
      'cashBalancesAreOpeningBalances',
      'assets',
      'transactions',
      'journalEntries',
      if (version >= 2) 'assetProfiles',
      if (version >= 3) 'notes',
    };
    _fields(input, keys, keys, 'ledger');
    if (input['calculationPolicyVersion'] !=
            PortfolioAccounting.policyVersion ||
        input['baseCurrency'] != 'KRW' ||
        input['cashBalancesAreOpeningBalances'] != true) {
      throw const FormatException('Incompatible ledger accounting metadata.');
    }
    final cash = _map(input['cashBalances'], 'cashBalances');
    if (cash.isEmpty || cash.keys.any((key) => !_currencies.contains(key))) {
      throw const FormatException(
        'Unsupported or empty opening cash balances.',
      );
    }
    final cashBalances = {
      for (final entry in cash.entries)
        entry.key: _number(entry.value, 'cash balance'),
    };
    final assets = <String, Map<String, dynamic>>{};
    final normalizedTickers = <String>{};
    for (final value in _list(input['assets'], 'assets')) {
      final asset = _asset(_map(value, 'asset'));
      final ticker = asset['ticker'] as String;
      if (!normalizedTickers.add(ticker.toUpperCase())) {
        throw const FormatException('Asset tickers must be unique.');
      }
      assets[ticker] = asset;
    }
    Map<String, dynamic> nested(Object? value) {
      final asset = _asset(_map(value, 'nested asset'));
      final canonical = assets[asset['ticker']];
      if (canonical == null ||
          [
            'type',
            'market',
            'currency',
          ].any((key) => canonical[key] != asset[key])) {
        throw const FormatException(
          'Nested asset identity differs from catalog.',
        );
      }
      return Map<String, dynamic>.of(canonical);
    }

    final transactions = <Map<String, dynamic>>[];
    final byId = <String, Map<String, dynamic>>{};
    for (final value in _list(input['transactions'], 'transactions')) {
      final row = _map(value, 'transaction');
      try {
        const required = {
          'id',
          'asset',
          'type',
          'date',
          'quantity',
          'price',
          'fees',
          'tax',
          'memo',
        };
        _fields(row, {...required, 'linkedAsset'}, required, 'transaction');
        final id = _text(row['id'], 'transaction ID', 200, identity: true);
        if (byId.containsKey(id)) {
          throw const FormatException('Transaction IDs must be unique.');
        }
        final type = row['type'];
        if (type is! String ||
            !TransactionType.values.any((t) => t.name == type)) {
          throw const FormatException('Unsupported transaction type.');
        }
        final asset = nested(row['asset']);
        final quantity = _number(row['quantity'], 'quantity', positive: true);
        final price = _number(
          row['price'],
          'price',
          positive: type != 'buy',
          nonNegative: true,
        );
        final fees = _number(row['fees'], 'fees', nonNegative: true);
        final tax = _number(row['tax'], 'tax', nonNegative: true);
        if (!{'buy', 'sell', 'dividend', 'exchange'}.contains(type) &&
            (fees != 0 || tax != 0)) {
          throw const FormatException(
            'Cash-only records cannot include linked fees/tax.',
          );
        }
        final linked = row['linkedAsset'] == null
            ? null
            : nested(row['linkedAsset']);
        if (type != 'exchange' && linked != null) {
          throw const FormatException(
            'Only exchanges may link a source asset.',
          );
        }
        if (type == 'exchange' &&
            (asset['type'] != 'cash' ||
                linked == null ||
                linked['type'] != 'cash' ||
                linked['currency'] == asset['currency'])) {
          throw const FormatException(
            'Exchange requires two different cash currencies.',
          );
        }
        final transaction = <String, dynamic>{
          'id': id,
          'asset': asset,
          'type': type,
          'date': _date(row['date'], 'transaction date'),
          'quantity': quantity,
          'price': price,
          'fees': fees,
          'tax': tax,
          'memo': _text(row['memo'], 'memo', 10000),
          'linkedAsset': ?linked,
        };
        transactions.add(transaction);
        byId[id] = transaction;
      } on FormatException catch (error) {
        final id = row['id'];
        throw LedgerTransactionFormatException(
          error.message,
          id is String ? id : null,
        );
      }
    }
    final journals = <Map<String, dynamic>>[];
    final journalIds = <String>{};
    for (final value in _list(input['journalEntries'], 'journalEntries')) {
      final row = _map(value, 'journal');
      const required = {
        'id',
        'asset',
        'side',
        'date',
        'memo',
        'investmentRationale',
        'postTradeEvaluation',
        'tags',
        'rating',
      };
      _fields(row, {...required, 'transactionId'}, required, 'journal');
      final id = _text(row['id'], 'journal ID', 200, identity: true);
      if (!journalIds.add(id)) {
        throw const FormatException('Journal IDs must be unique.');
      }
      final asset = nested(row['asset']);
      final side = row['side'];
      if (side is! String ||
          !TransactionType.values.any((t) => t.name == side)) {
        throw const FormatException('Unsupported journal side.');
      }
      final transactionId = row['transactionId'];
      if (transactionId != null) {
        _text(transactionId, 'journal transaction ID', 200, identity: true);
        final linked = byId[transactionId];
        if (linked == null ||
            linked['type'] != side ||
            (linked['asset'] as Map)['ticker'] != asset['ticker']) {
          throw const FormatException(
            'Journal transaction reference is incompatible.',
          );
        }
      }
      final tags = _list(row['tags'], 'tags');
      if (tags.length > 100 || tags.any((tag) => tag is! String)) {
        throw const FormatException('Journal tags are malformed.');
      }
      if (!{'good', 'moderate', 'bad'}.contains(row['rating'])) {
        throw const FormatException('Unsupported journal rating.');
      }
      journals.add({
        'id': id,
        'transactionId': transactionId,
        'asset': asset,
        'side': side,
        'date': _date(row['date'], 'journal date'),
        'memo': _text(row['memo'], 'memo', 10000),
        'investmentRationale': _text(
          row['investmentRationale'],
          'rationale',
          20000,
        ),
        'postTradeEvaluation': _text(
          row['postTradeEvaluation'],
          'evaluation',
          20000,
        ),
        'tags': List<String>.from(tags),
        'rating': row['rating'],
      });
    }
    final profiles = <Map<String, dynamic>>[];
    if (version >= 2) {
      final ids = <String>{};
      final tickers = <String>{};
      for (final value in _list(input['assetProfiles'], 'assetProfiles')) {
        final profile = AssetProfile.fromJson(_map(value, 'asset profile'));
        if (!ids.add(profile.id) ||
            !tickers.add(profile.assetTicker.toUpperCase()) ||
            !assets.containsKey(profile.assetTicker)) {
          throw const FormatException(
            'Duplicate or unreferenced asset profile.',
          );
        }
        profiles.add(profile.toJson());
      }
    }
    final notes = <Map<String, dynamic>>[];
    if (version >= 3) {
      final ids = <String>{};
      for (final value in _list(input['notes'], 'notes')) {
        final row = _map(value, 'note');
        const required = {'id', 'date', 'title', 'body', 'tags'};
        _fields(row, {...required, 'asset'}, required, 'note');
        final id = _text(row['id'], 'note ID', 200, identity: true);
        if (!ids.add(id)) {
          throw const FormatException('Note IDs must be unique.');
        }
        final title = _text(row['title'], 'note title', Note.maxTitleLength);
        if (title.isEmpty) {
          throw const FormatException('Note title is required.');
        }
        final tags = _list(row['tags'], 'note tags');
        if (tags.length > Note.maxTags || tags.any((tag) => tag is! String)) {
          throw const FormatException('Note tags are malformed.');
        }
        final date = parseOffsetTimestamp(row['date'], field: 'note date');
        if (date.year < 1 || date.year > 9999) {
          throw const FormatException('Note date is out of range in UTC.');
        }
        notes.add({
          'id': id,
          if (row['asset'] != null) 'asset': nested(row['asset']),
          'date': date.toIso8601String(),
          'title': title,
          'body': _text(row['body'], 'note body', Note.maxBodyLength),
          'tags': List<String>.from(tags),
        });
      }
    }
    final outputVersion = preserveVersion ? version : currentVersion;
    return {
      'ledgerSchemaVersion': outputVersion,
      'calculationPolicyVersion': PortfolioAccounting.policyVersion,
      'baseCurrency': 'KRW',
      'cashBalances': cashBalances,
      'cashBalancesAreOpeningBalances': true,
      'assets': assets.values.toList(),
      'transactions': transactions,
      'journalEntries': journals,
      if (outputVersion >= 2) 'assetProfiles': profiles,
      if (outputVersion >= 3) 'notes': notes,
    };
  }

  static const _currencies = {'KRW', 'USD'};

  static Map<String, dynamic> _asset(Map<String, dynamic> row) {
    const keys = {'ticker', 'name', 'type', 'market', 'sector', 'currency'};
    _fields(row, keys, keys, 'asset');
    final type = row['type'];
    if (!{'stock', 'etf', 'crypto', 'cash', 'other'}.contains(type) ||
        !_currencies.contains(row['currency'])) {
      throw const FormatException('Unsupported asset type or currency.');
    }
    return {
      'ticker': _text(row['ticker'], 'ticker', 64, identity: true),
      'name': _text(row['name'], 'asset name', 200),
      'type': type,
      'market': _text(row['market'], 'market', 32, identity: true),
      'sector': _text(row['sector'], 'sector', 100),
      'currency': row['currency'],
    };
  }

  static void _fields(
    Map<String, dynamic> row,
    Set<String> allowed,
    Set<String> required,
    String name,
  ) {
    if (row.keys.any((key) => !allowed.contains(key)) ||
        required.any((key) => !row.containsKey(key))) {
      throw FormatException('Malformed $name fields.');
    }
  }

  static Map<String, dynamic> _map(Object? value, String name) {
    if (value is! Map<String, dynamic>) {
      throw FormatException('$name must be an object.');
    }
    return value;
  }

  static List<dynamic> _list(Object? value, String name) {
    if (value is! List<dynamic>) throw FormatException('$name must be a list.');
    return value;
  }

  static String _text(
    Object? value,
    String name,
    int limit, {
    bool identity = false,
  }) {
    if (value is! String ||
        value.runes.length > limit ||
        (identity && (value.trim().isEmpty || value.trim() != value))) {
      throw FormatException('Invalid $name.');
    }
    return value;
  }

  static double _number(
    Object? value,
    String name, {
    bool positive = false,
    bool nonNegative = false,
  }) {
    if (value is! num ||
        !value.toDouble().isFinite ||
        (positive && value <= 0) ||
        (nonNegative && value < 0)) {
      throw FormatException('Invalid $name.');
    }
    return value.toDouble();
  }

  static String _date(Object? value, String name) =>
      parseOffsetTimestamp(value, field: name).toIso8601String();
}
