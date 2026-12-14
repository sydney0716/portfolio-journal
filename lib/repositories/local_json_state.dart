part of 'local_json_investment_repository.dart';

class _RepositoryState {
  _RepositoryState({
    required Map<String, Asset> assets,
    required Map<String, AssetProfile> assetProfiles,
    required List<Holding> holdings,
    required List<TransactionRecord> transactions,
    required List<TradeJournalEntry> journalEntries,
    required List<Note> notes,
    required List<MarketIndicator> marketIndicators,
    required Map<String, double> cashBalances,
    required Map<String, double> exchangeRates,
    Map<String, double> marketPrices = const {},
    Map<String, double> marketDayChanges = const {},
    required this.lastRefresh,
    this.priceFreshness = const DataFreshness(
      status: DataFreshnessStatus.unavailable,
      source: 'local-cache',
      message: 'Provider observation time is unknown.',
    ),
    DateTime? exchangeRatesRefreshedAt,
    this.exchangeRatesSource = 'local-cache',
    this.exchangeRatesStatus = DataFreshnessStatus.fresh,
    this.exchangeRatesMessage,
    required this.localStoreId,
    required this.createdAt,
    required this.updatedAt,
    required this.revision,
    this.needsExchangeRateWrite = false,
  }) : cashBalances = Map.of(cashBalances),
       exchangeRates = Map.of(exchangeRates),
       marketPrices = Map.of(marketPrices),
       marketDayChanges = Map.of(marketDayChanges),
       exchangeRatesRefreshedAt = exchangeRatesRefreshedAt ?? lastRefresh,
       assets = _collectAssets(
         assets: assets,
         holdings: holdings,
         transactions: transactions,
         journalEntries: journalEntries,
       ),
       assetProfiles = Map.of(assetProfiles),
       holdings = List.of(holdings),
       transactions = List.of(transactions),
       journalEntries = List.of(journalEntries),
       notes = List.of(notes),
       marketIndicators = List.of(marketIndicators);

  final Map<String, Asset> assets;
  final Map<String, AssetProfile> assetProfiles;
  final List<Holding> holdings;
  final List<TransactionRecord> transactions;
  final List<TradeJournalEntry> journalEntries;
  final List<Note> notes;
  final List<MarketIndicator> marketIndicators;
  final Map<String, double> cashBalances;
  final Map<String, double> exchangeRates;
  final Map<String, double> marketPrices;
  final Map<String, double> marketDayChanges;
  final String localStoreId;
  final DateTime createdAt;
  DateTime updatedAt;
  int revision;
  DateTime lastRefresh;
  DataFreshness priceFreshness;
  DateTime exchangeRatesRefreshedAt;
  String? exchangeRatesSource;
  DataFreshnessStatus exchangeRatesStatus;
  String? exchangeRatesMessage;
  final bool needsExchangeRateWrite;

  static _RepositoryState empty() {
    return _RepositoryState(
      assets: const {},
      assetProfiles: const {},
      holdings: const [],
      transactions: const [],
      journalEntries: const [],
      notes: const [],
      marketIndicators: const [],
      cashBalances: const {'KRW': 0, 'USD': 0},
      exchangeRates: LocalJsonInvestmentRepository._fallbackExchangeRates,
      lastRefresh: DateTime.now().toUtc(),
      exchangeRatesRefreshedAt: DateTime.now().toUtc(),
      exchangeRatesSource: 'built-in fallback',
      exchangeRatesStatus: DataFreshnessStatus.fallback,
      exchangeRatesMessage:
          'USD/KRW has not been refreshed; using a built-in fallback rate.',
      localStoreId: _newLocalStoreId(),
      createdAt: DateTime.now().toUtc(),
      updatedAt: DateTime.now().toUtc(),
      revision: 0,
    );
  }

  factory _RepositoryState.fromJson(Map<String, dynamic> json) {
    final version = json['schemaVersion'];
    if (version is! int ||
        version != LocalJsonInvestmentRepository._schemaVersion) {
      throw const UnsupportedJsonSchemaException('Unsupported local schema.');
    }
    const allowed = {
      'schemaVersion',
      'calculationPolicyVersion',
      'syncMetadata',
      'baseCurrency',
      'cashBalance',
      'cashBalances',
      'cashBalancesAreOpeningBalances',
      'exchangeRates',
      'exchangeRatesFreshness',
      'marketPrices',
      'marketDayChanges',
      'lastRefresh',
      'priceFreshness',
      'assets',
      'assetProfiles',
      'holdings',
      'transactions',
      'journalEntries',
      'notes',
      'marketIndicators',
    };
    if (json.keys.any((key) => !allowed.contains(key))) {
      throw const FormatException('Unknown current-schema local fields.');
    }
    final canonical = LedgerCodec.decode({
      'ledgerSchemaVersion': LocalJsonInvestmentRepository._ledgerSchemaVersion,
      for (final key in [
        'calculationPolicyVersion',
        'baseCurrency',
        'cashBalances',
        'cashBalancesAreOpeningBalances',
        'assets',
        'transactions',
        'journalEntries',
        'assetProfiles',
      ])
        key: json[key],
      'notes': json.containsKey('notes') ? json['notes'] : const [],
    });
    final cashBalances = Map<String, double>.from(
      canonical['cashBalances'] as Map,
    );
    final transactions = _maps(
      canonical['transactions'],
    ).map(TransactionRecord.fromJson).toList();
    try {
      PortfolioAccounting.project(
        openingHoldings: const [],
        openingCashBalances: cashBalances,
        transactions: transactions,
        exchangeRates: Map<String, double>.from(
          json['exchangeRates'] as Map? ?? {},
        ),
      );
    } on StateError {
      throw const FormatException(
        'Required valuation exchange rates are unavailable.',
      );
    }
    final holdings = json['holdings'];
    if (holdings is! List || holdings.isNotEmpty) {
      throw const FormatException(
        'Current holdings must be derived from the ledger.',
      );
    }
    final metadata = json['syncMetadata'];
    if (metadata is! Map<String, dynamic> ||
        metadata['localStoreId'] is! String ||
        (metadata['localStoreId'] as String).trim().isEmpty ||
        metadata['revision'] is! int ||
        (metadata['revision'] as int) < 1 ||
        _parseDate(metadata['createdAt']) == null ||
        _parseDate(metadata['updatedAt']) == null) {
      throw const FormatException('Malformed local store metadata.');
    }
    for (final key in ['exchangeRates', 'marketPrices', 'marketDayChanges']) {
      final map = json[key];
      if (map is! Map<String, dynamic> ||
          map.values.any(
            (value) =>
                value is! num ||
                !value.toDouble().isFinite ||
                (key != 'marketDayChanges' && value <= 0),
          )) {
        throw FormatException('Malformed $key.');
      }
    }
    if ((json['exchangeRates'] as Map)['KRW'] != 1 ||
        _parseDate(json['lastRefresh']) == null ||
        json['marketIndicators'] is! List) {
      throw const FormatException('Malformed current valuation metadata.');
    }
    final assets = {
      for (final asset in _maps(canonical['assets']).map(Asset.fromJson))
        asset.ticker: asset,
    };
    final assetProfiles = <String, AssetProfile>{};
    final profileIds = <String>{};
    for (final profileJson in _maps(canonical['assetProfiles'])) {
      final profile = AssetProfile.fromJson(profileJson);
      final key = profile.assetTicker.toUpperCase();
      if (!profileIds.add(profile.id) || assetProfiles.containsKey(key)) {
        throw const FormatException(
          'The local store contains duplicate asset profiles.',
        );
      }
      if (!assets.containsKey(profile.assetTicker)) {
        throw FormatException(
          'Asset profile "${profile.id}" references a missing asset.',
        );
      }
      assetProfiles[key] = profile;
    }
    final lastRefresh = _parseDate(json['lastRefresh'])!;
    final exchangeRates = _exchangeRatesFromJson(
      json,
      assets: assets.values,
      transactions: transactions,
      cashBalances: cashBalances,
    );
    final exchangeRatesFreshness = _exchangeRatesFreshnessFromJson(
      json,
      fallbackAsOf: lastRefresh,
      didBackfill: exchangeRates.didBackfill,
    );
    return _RepositoryState(
      assets: assets,
      assetProfiles: assetProfiles,
      holdings: const [],
      transactions: transactions,
      journalEntries: _maps(
        canonical['journalEntries'],
      ).map(TradeJournalEntry.fromJson).toList(),
      notes: _maps(canonical['notes']).map(Note.fromJson).toList(),
      marketIndicators: _marketIndicatorsFromJson(json),
      cashBalances: cashBalances,
      exchangeRates: exchangeRates.rates,
      marketPrices: _doubleMap(json['marketPrices']),
      marketDayChanges: _marketDayChangesFromJson(json['marketDayChanges']),
      lastRefresh: lastRefresh,
      priceFreshness: _priceFreshnessFromJson(json['priceFreshness']),
      exchangeRatesRefreshedAt: exchangeRatesFreshness.asOf,
      exchangeRatesSource: exchangeRatesFreshness.source,
      exchangeRatesStatus: exchangeRatesFreshness.status,
      exchangeRatesMessage: exchangeRatesFreshness.message,
      localStoreId: metadata['localStoreId'] as String,
      createdAt: _parseDate(metadata['createdAt'])!,
      updatedAt: _parseDate(metadata['updatedAt'])!,
      revision: metadata['revision'] as int,
      needsExchangeRateWrite: exchangeRates.didBackfill,
    );
  }

  Map<String, dynamic> toJson() {
    final sortedAssets = assets.values.toList()
      ..sort((a, b) => a.ticker.compareTo(b.ticker));
    final sortedProfiles = assetProfiles.values.toList()
      ..sort((a, b) => a.assetTicker.compareTo(b.assetTicker));
    return {
      'schemaVersion': LocalJsonInvestmentRepository._schemaVersion,
      'calculationPolicyVersion': PortfolioAccounting.policyVersion,
      'syncMetadata': {
        'localStoreId': localStoreId,
        'revision': revision,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      },
      'baseCurrency': LocalJsonInvestmentRepository._baseCurrency,
      'cashBalance': ExchangeRateHelper.baseCashBalance(
        cashBalances: cashBalances,
        exchangeRates: exchangeRates,
      ),
      'cashBalances': cashBalances,
      'cashBalancesAreOpeningBalances': true,
      'exchangeRates': exchangeRates,
      'exchangeRatesFreshness': {
        'asOf': exchangeRatesRefreshedAt.toIso8601String(),
        'source': exchangeRatesSource,
        'status': exchangeRatesStatus.label,
        if (exchangeRatesMessage != null) 'message': exchangeRatesMessage,
      },
      'marketPrices': marketPrices,
      'marketDayChanges': marketDayChanges,
      'lastRefresh': lastRefresh.toIso8601String(),
      'priceFreshness': {
        'asOf': priceFreshness.asOf?.toUtc().toIso8601String(),
        'source': priceFreshness.source,
        'status': priceFreshness.status.label,
        'message': priceFreshness.message,
      },
      'assets': [for (final asset in sortedAssets) asset.toJson()],
      'assetProfiles': [for (final profile in sortedProfiles) profile.toJson()],
      'holdings': [for (final holding in holdings) holding.toJson()],
      'transactions': [
        for (final transaction in transactions) transaction.toJson(),
      ],
      'journalEntries': [for (final entry in journalEntries) entry.toJson()],
      'notes': [for (final note in notes) note.toJson()],
      'marketIndicators': [
        for (final indicator in marketIndicators) indicator.toJson(),
      ],
    };
  }

  void markPersisting() {
    revision += 1;
    updatedAt = DateTime.now().toUtc();
  }

  static DataFreshness _priceFreshnessFromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      return const DataFreshness(
        status: DataFreshnessStatus.unavailable,
        source: 'local-cache',
        message: 'Provider observation time is unknown.',
      );
    }
    return DataFreshness(
      asOf: _parseDate(value['asOf']),
      source: value['source'] as String?,
      status:
          _freshnessStatus(value['status']) ?? DataFreshnessStatus.unavailable,
      message: value['message'] as String?,
    );
  }

  static Map<String, Asset> _collectAssets({
    required Map<String, Asset> assets,
    required List<Holding> holdings,
    required List<TransactionRecord> transactions,
    required List<TradeJournalEntry> journalEntries,
  }) {
    final collected = Map<String, Asset>.of(assets);
    for (final holding in holdings) {
      collected.putIfAbsent(holding.asset.ticker, () => holding.asset);
    }
    for (final transaction in transactions) {
      collected.putIfAbsent(transaction.asset.ticker, () => transaction.asset);
      final linkedAsset = transaction.linkedAsset;
      if (linkedAsset != null) {
        collected.putIfAbsent(linkedAsset.ticker, () => linkedAsset);
      }
    }
    for (final entry in journalEntries) {
      collected.putIfAbsent(entry.asset.ticker, () => entry.asset);
    }
    return collected;
  }

  static List<Map<String, dynamic>> _maps(Object? value) {
    if (value is! List<dynamic>) return const [];
    return [
      for (final item in value)
        if (item is Map<String, dynamic>) item,
    ];
  }

  static Map<String, double> _doubleMap(Object? value) {
    if (value is! Map<String, dynamic>) return const {};
    return {
      for (final entry in value.entries)
        if (entry.value is num)
          entry.key.toUpperCase(): (entry.value as num).toDouble(),
    };
  }

  static Map<String, double> _marketDayChangesFromJson(Object? value) {
    final changes = _doubleMap(value);
    return {
      for (final entry in changes.entries)
        if (_acceptedDailyChange(entry.value) != null) entry.key: entry.value,
    };
  }

  static List<MarketIndicator> _marketIndicatorsFromJson(
    Map<String, dynamic> json,
  ) {
    return _maps(
      json['marketIndicators'],
    ).map(MarketIndicator.fromJson).toList();
  }

  static NormalizedExchangeRates _exchangeRatesFromJson(
    Map<String, dynamic> json, {
    required Iterable<Asset> assets,
    required Iterable<TransactionRecord> transactions,
    required Map<String, double> cashBalances,
  }) {
    return ExchangeRateHelper.normalize(
      baseCurrency: LocalJsonInvestmentRepository._baseCurrency,
      exchangeRates: _doubleMap(json['exchangeRates']),
      requiredCurrencies: [
        ...cashBalances.keys,
        for (final asset in assets) asset.currency,
        for (final transaction in transactions) transaction.asset.currency,
      ],
      fallbackRates: LocalJsonInvestmentRepository._fallbackExchangeRates,
    );
  }

  static DataFreshness _exchangeRatesFreshnessFromJson(
    Map<String, dynamic> json, {
    required DateTime fallbackAsOf,
    required bool didBackfill,
  }) {
    final value = json['exchangeRatesFreshness'];
    if (value is Map<String, dynamic>) {
      return DataFreshness(
        asOf: _parseDate(value['asOf']) ?? fallbackAsOf,
        source: value['source'] as String? ?? 'local-cache',
        status:
            _freshnessStatus(value['status']) ??
            (didBackfill
                ? DataFreshnessStatus.fallback
                : DataFreshnessStatus.fresh),
        message: value['message'] as String?,
      );
    }
    return DataFreshness(
      asOf: fallbackAsOf,
      source: 'local-cache',
      status: didBackfill
          ? DataFreshnessStatus.fallback
          : DataFreshnessStatus.fresh,
      message: didBackfill
          ? 'USD/KRW was backfilled from local fallback rates.'
          : null,
    );
  }

  static DataFreshnessStatus? _freshnessStatus(Object? value) {
    final text = value?.toString().trim().toLowerCase();
    if (text == null || text.isEmpty) return null;
    for (final status in DataFreshnessStatus.values) {
      if (status.label == text || status.name == text) return status;
    }
    return null;
  }

  static String _newLocalStoreId() {
    return 'local-${DateTime.now().toUtc().microsecondsSinceEpoch}';
  }

  static DateTime? _parseDate(Object? value) {
    if (value is! String) return null;
    return DateTime.tryParse(value);
  }
}

const double _maxAcceptedDailyChangeMagnitude = 0.30;

double? _acceptedDailyChange(double? value) {
  if (value == null || !value.isFinite) return null;
  if (value.abs() > _maxAcceptedDailyChangeMagnitude) return null;
  return value;
}
