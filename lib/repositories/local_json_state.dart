part of 'local_json_investment_repository.dart';

class _RepositoryState {
  _RepositoryState({
    required Map<String, Asset> assets,
    required Map<String, AssetProfile> assetProfiles,
    required List<Holding> holdings,
    required List<TransactionRecord> transactions,
    required List<TradeJournalEntry> journalEntries,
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
    this.hasPendingMigration = false,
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
       marketIndicators = List.of(marketIndicators);

  final Map<String, Asset> assets;
  final Map<String, AssetProfile> assetProfiles;
  final List<Holding> holdings;
  final List<TransactionRecord> transactions;
  final List<TradeJournalEntry> journalEntries;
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
  final bool hasPendingMigration;

  static _RepositoryState empty() {
    return _RepositoryState(
      assets: const {},
      assetProfiles: const {},
      holdings: const [],
      transactions: const [],
      journalEntries: const [],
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
    for (final key in [
      'assets',
      'holdings',
      'transactions',
      'journalEntries',
    ]) {
      final rows = json[key];
      if (rows is! List<dynamic> ||
          rows.any((row) => row is! Map<String, dynamic>)) {
        throw FormatException('The local $key collection is malformed.');
      }
    }
    if (json['cashBalances'] is! Map<String, dynamic> &&
        json['cashBalance'] is! num) {
      throw const FormatException('The local store has no cash balances.');
    }
    final rawCash = json['cashBalances'];
    if (rawCash is Map<String, dynamic> &&
        (rawCash.isEmpty ||
            rawCash.entries.any(
              (entry) =>
                  !{'KRW', 'USD'}.contains(entry.key.toUpperCase()) ||
                  entry.value is! num ||
                  !(entry.value as num).toDouble().isFinite,
            ))) {
      throw const FormatException('Malformed local cash balances.');
    }
    final version = json['schemaVersion'];
    if (version != null && (version is! int || version < 1 || version > 5)) {
      throw const FormatException('Unsupported local schema.');
    }
    final current = version == LocalJsonInvestmentRepository._schemaVersion;
    if (current) {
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
        'marketIndicators',
      };
      if (json.keys.any((key) => !allowed.contains(key))) {
        throw const FormatException('Unknown current-schema local fields.');
      }
      final canonical = LedgerCodec.decode({
        'ledgerSchemaVersion': 2,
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
      });
      try {
        PortfolioAccounting.project(
          openingHoldings: const [],
          openingCashBalances: Map<String, double>.from(
            canonical['cashBalances'] as Map,
          ),
          transactions: (canonical['transactions'] as List<dynamic>)
              .map(
                (row) =>
                    TransactionRecord.fromJson(row as Map<String, dynamic>),
              )
              .toList(),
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
      json = {...json, ...canonical}..remove('ledgerSchemaVersion');
    } else {
      json = _repairLegacyDocument(json);
    }
    final syncMetadata = json['syncMetadata'] is Map<String, dynamic>
        ? json['syncMetadata'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final now = DateTime.now().toUtc();
    final schemaVersion = json['schemaVersion'] is num
        ? (json['schemaVersion'] as num).toInt()
        : 1;
    if (schemaVersion > LocalJsonInvestmentRepository._schemaVersion) {
      throw FormatException('Unsupported local store schema $schemaVersion.');
    }
    final assets = {
      for (final asset in _maps(json['assets']).map(Asset.fromJson))
        asset.ticker: asset,
    };
    final rawProfiles = json['assetProfiles'];
    if (schemaVersion >= LocalJsonInvestmentRepository._schemaVersion &&
        rawProfiles is! List<dynamic>) {
      throw const FormatException(
        'The local store assetProfiles field must be a list.',
      );
    }
    if (rawProfiles is List<dynamic> &&
        rawProfiles.any((item) => item is! Map<String, dynamic>)) {
      throw const FormatException(
        'The local store contains a malformed asset profile.',
      );
    }
    final assetProfiles = <String, AssetProfile>{};
    final profileIds = <String>{};
    for (final profileJson in _maps(json['assetProfiles'])) {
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
    final holdings = _maps(json['holdings']).map(Holding.fromJson).toList();
    final transactions = _maps(
      json['transactions'],
    ).map(TransactionRecord.fromJson).toList();
    final hasLegacySchema =
        schemaVersion < LocalJsonInvestmentRepository._schemaVersion;
    final marketPrices = _marketPricesFromJson(json, assets, legacy: !current);
    final marketDayChanges = _marketDayChangesFromJson(
      json['marketDayChanges'],
      legacyZeroMeansMissing: schemaVersion < 3,
    );
    final migration = _migrateLegacyHoldingsToTransactions(
      holdings: holdings,
      transactions: transactions,
      cashBalances: _cashBalancesFromJson(json),
      cashBalancesAreOpeningBalances:
          json['cashBalancesAreOpeningBalances'] == true,
      marketPrices: marketPrices.prices,
      marketDayChanges: marketDayChanges,
    );
    final lastRefresh = _parseDate(json['lastRefresh']) ?? now;
    final exchangeRates = _exchangeRatesFromJson(
      json,
      assets: assets.values,
      holdings: migration.holdings,
      transactions: migration.transactions,
      cashBalances: migration.cashBalances,
    );
    final exchangeRatesFreshness = _exchangeRatesFreshnessFromJson(
      json,
      fallbackAsOf: lastRefresh,
      didBackfill: exchangeRates.didBackfill,
    );
    final marketIndicators = _marketIndicatorsFromJson(json);
    final state = _RepositoryState(
      assets: assets,
      assetProfiles: assetProfiles,
      holdings: migration.holdings,
      transactions: migration.transactions,
      journalEntries: _maps(
        json['journalEntries'],
      ).map(TradeJournalEntry.fromJson).toList(),
      marketIndicators: marketIndicators,
      cashBalances: migration.cashBalances,
      exchangeRates: exchangeRates.rates,
      marketPrices: migration.marketPrices,
      marketDayChanges: migration.marketDayChanges,
      lastRefresh: lastRefresh,
      priceFreshness: _priceFreshnessFromJson(json['priceFreshness']),
      exchangeRatesRefreshedAt: exchangeRatesFreshness.asOf,
      exchangeRatesSource: exchangeRatesFreshness.source,
      exchangeRatesStatus: exchangeRatesFreshness.status,
      exchangeRatesMessage: exchangeRatesFreshness.message,
      localStoreId:
          syncMetadata['localStoreId'] as String? ?? _newLocalStoreId(),
      createdAt: _parseDate(syncMetadata['createdAt']) ?? now,
      updatedAt: _parseDate(syncMetadata['updatedAt']) ?? now,
      revision: (syncMetadata['revision'] as num?)?.toInt() ?? 0,
      hasPendingMigration:
          migration.didMigrate ||
          hasLegacySchema ||
          exchangeRates.didBackfill ||
          marketPrices.didNormalize,
    );
    if (!current) {
      LedgerCodec.decode(
        LocalJsonInvestmentRepository._ledgerDocument(
          assets: state.assets,
          transactions: state.transactions,
          journalEntries: state.journalEntries,
          cashBalances: state.cashBalances,
          assetProfiles: state.assetProfiles,
        ),
      );
      PortfolioAccounting.project(
        openingHoldings: const [],
        openingCashBalances: state.cashBalances,
        transactions: state.transactions,
        exchangeRates: state.exchangeRates,
      );
    }
    return state;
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

  static Map<String, dynamic> _repairLegacyDocument(
    Map<String, dynamic> document,
  ) {
    final repaired = jsonDecode(jsonEncode(document)) as Map<String, dynamic>;
    Map<String, dynamic> repairAsset(Map<String, dynamic> row) {
      final asset = Asset.fromJson(row);
      return {...row, if (asset.isKoreanListing) 'currency': 'KRW'};
    }

    repaired['assets'] = [
      for (final row in _maps(repaired['assets'])) repairAsset(row),
    ];
    for (final collection in ['holdings', 'transactions', 'journalEntries']) {
      repaired[collection] = [
        for (final row in _maps(repaired[collection]))
          {
            ...row,
            'asset': repairAsset(row['asset'] as Map<String, dynamic>),
            if (collection == 'holdings') ...{
              for (final key in ['averagePrice', 'latestPrice'])
                key: Asset.fromJson(
                  row['asset'] as Map<String, dynamic>,
                ).normalizeListedPrice((row[key] as num).toDouble()),
            },
            if (collection == 'transactions')
              'price': Asset.fromJson(
                row['asset'] as Map<String, dynamic>,
              ).normalizeListedPrice((row['price'] as num).toDouble()),
          },
      ];
    }
    return repaired;
  }

  static List<Map<String, dynamic>> _maps(Object? value) {
    if (value is! List<dynamic>) return const [];
    return [
      for (final item in value)
        if (item is Map<String, dynamic>) item,
    ];
  }

  static Map<String, double> _cashBalancesFromJson(Map<String, dynamic> json) {
    final cashBalances = _doubleMap(json['cashBalances']);
    if (cashBalances.isNotEmpty) return cashBalances;
    return {
      LocalJsonInvestmentRepository._baseCurrency:
          (json['cashBalance'] as num?)?.toDouble() ?? 0,
    };
  }

  static Map<String, double> _doubleMap(Object? value) {
    if (value is! Map<String, dynamic>) return const {};
    return {
      for (final entry in value.entries)
        if (entry.value is num)
          entry.key.toUpperCase(): (entry.value as num).toDouble(),
    };
  }

  static Map<String, double> _marketDayChangesFromJson(
    Object? value, {
    required bool legacyZeroMeansMissing,
  }) {
    final changes = _doubleMap(value);
    return {
      for (final entry in changes.entries)
        if (_acceptedDailyChange(entry.value) != null &&
            !(legacyZeroMeansMissing && entry.value == 0))
          entry.key: entry.value,
    };
  }

  static List<MarketIndicator> _marketIndicatorsFromJson(
    Map<String, dynamic> json,
  ) {
    return _maps(
      json['marketIndicators'],
    ).map(MarketIndicator.fromJson).toList();
  }

  static _MarketPriceNormalization _marketPricesFromJson(
    Map<String, dynamic> json,
    Map<String, Asset> assets, {
    required bool legacy,
  }) {
    final prices = _doubleMap(json['marketPrices']);
    final normalizedPrices = <String, double>{};
    var didNormalize = false;
    for (final entry in prices.entries) {
      final normalized = legacy
          ? _normalizeMarketPrice(entry.key, entry.value, assets)
          : entry.value;
      normalizedPrices[entry.key] = normalized;
      if (normalized != entry.value) didNormalize = true;
    }
    return _MarketPriceNormalization(
      prices: normalizedPrices,
      didNormalize: didNormalize,
    );
  }

  static double _normalizeMarketPrice(
    String ticker,
    double price,
    Map<String, Asset> assets,
  ) {
    final asset = assets[ticker] ?? assets[ticker.toUpperCase()];
    if (asset != null) return asset.normalizeListedPrice(price);
    final normalizedTicker = ticker.toUpperCase();
    final isKoreanListing =
        normalizedTicker.endsWith('.KS') || normalizedTicker.endsWith('.KQ');
    if (!isKoreanListing || !price.isFinite || price <= 0 || price >= 1000) {
      return price;
    }
    if (price == price.roundToDouble()) return price;
    return price * 1000;
  }

  static NormalizedExchangeRates _exchangeRatesFromJson(
    Map<String, dynamic> json, {
    required Iterable<Asset> assets,
    required Iterable<Holding> holdings,
    required Iterable<TransactionRecord> transactions,
    required Map<String, double> cashBalances,
  }) {
    return ExchangeRateHelper.normalize(
      baseCurrency: LocalJsonInvestmentRepository._baseCurrency,
      exchangeRates: _doubleMap(json['exchangeRates']),
      requiredCurrencies: [
        ...cashBalances.keys,
        for (final asset in assets) asset.currency,
        for (final holding in holdings) holding.asset.currency,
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

  static _LegacyHoldingMigration _migrateLegacyHoldingsToTransactions({
    required List<Holding> holdings,
    required List<TransactionRecord> transactions,
    required Map<String, double> cashBalances,
    required bool cashBalancesAreOpeningBalances,
    required Map<String, double> marketPrices,
    required Map<String, double> marketDayChanges,
  }) {
    final alreadyMigrated = transactions.any(
      (transaction) => transaction.id.startsWith('legacy-opening:'),
    );
    if (holdings.isEmpty || alreadyMigrated) {
      final shouldConvertCurrentCashToOpeningCash =
          alreadyMigrated && !cashBalancesAreOpeningBalances;
      return _LegacyHoldingMigration(
        holdings: holdings,
        transactions: transactions,
        cashBalances: shouldConvertCurrentCashToOpeningCash
            ? _cashBalancesBeforeTransactions(cashBalances, transactions)
            : cashBalances,
        marketPrices: marketPrices,
        marketDayChanges: marketDayChanges,
        didMigrate: shouldConvertCurrentCashToOpeningCash,
      );
    }

    final openingDate = _legacyOpeningDate(transactions);
    final openingTransactions = <TransactionRecord>[];
    final migratedPrices = Map<String, double>.of(marketPrices);
    final migratedDayChanges = Map<String, double>.of(marketDayChanges);

    for (final holding in holdings) {
      final relatedTransactions = transactions
          .where(
            (transaction) =>
                transaction.asset.ticker == holding.asset.ticker &&
                (transaction.type == TransactionType.buy ||
                    transaction.type == TransactionType.sell),
          )
          .toList();
      final openingQuantity = _legacyOpeningQuantity(
        holding,
        relatedTransactions,
      );
      if (!openingQuantity.isFinite || openingQuantity <= 0) continue;

      final openingPrice = _legacyOpeningPrice(
        holding: holding,
        openingQuantity: openingQuantity,
        transactions: relatedTransactions,
      );
      if (!openingPrice.isFinite || openingPrice <= 0) continue;

      openingTransactions.add(
        TransactionRecord(
          id: 'legacy-opening:${holding.asset.ticker}',
          asset: holding.asset,
          type: TransactionType.buy,
          date: openingDate,
          quantity: openingQuantity,
          price: openingPrice,
          fees: 0,
          tax: 0,
          memo: 'Migrated opening position.',
        ),
      );
      migratedPrices.putIfAbsent(
        holding.asset.ticker,
        () => holding.latestPrice,
      );
      final dayChangePercent = holding.dayChangePercent;
      if (dayChangePercent != null) {
        migratedDayChanges.putIfAbsent(
          holding.asset.ticker,
          () => dayChangePercent,
        );
      }
    }

    if (openingTransactions.isEmpty) {
      return _LegacyHoldingMigration(
        holdings: holdings,
        transactions: transactions,
        cashBalances: cashBalances,
        marketPrices: migratedPrices,
        marketDayChanges: migratedDayChanges,
        didMigrate: false,
      );
    }

    final migratedTransactions = [...openingTransactions, ...transactions];
    final migratedCashBalances = Map<String, double>.of(cashBalances);
    for (final transaction in migratedTransactions) {
      final currency = transaction.asset.currency.toUpperCase();
      migratedCashBalances[currency] =
          (migratedCashBalances[currency] ?? 0) - transaction.cashImpact;
    }

    return _LegacyHoldingMigration(
      holdings: const [],
      transactions: migratedTransactions,
      cashBalances: migratedCashBalances,
      marketPrices: migratedPrices,
      marketDayChanges: migratedDayChanges,
      didMigrate: true,
    );
  }

  static Map<String, double> _cashBalancesBeforeTransactions(
    Map<String, double> currentCashBalances,
    List<TransactionRecord> transactions,
  ) {
    final openingCashBalances = Map<String, double>.of(currentCashBalances);
    for (final transaction in transactions) {
      final currency = transaction.asset.currency.toUpperCase();
      openingCashBalances[currency] =
          (openingCashBalances[currency] ?? 0) - transaction.cashImpact;
    }
    return openingCashBalances;
  }

  static DateTime _legacyOpeningDate(List<TransactionRecord> transactions) {
    if (transactions.isEmpty) return DateTime.utc(1970);
    var earliest = transactions.first.date.toUtc();
    for (final transaction in transactions.skip(1)) {
      final date = transaction.date.toUtc();
      if (date.isBefore(earliest)) earliest = date;
    }
    return earliest.subtract(const Duration(days: 1));
  }

  static double _legacyOpeningQuantity(
    Holding holding,
    List<TransactionRecord> transactions,
  ) {
    var quantity = holding.quantity;
    for (final transaction in transactions) {
      switch (transaction.type) {
        case TransactionType.buy:
          quantity -= transaction.quantity;
        case TransactionType.sell:
          quantity += transaction.quantity;
        case TransactionType.dividend:
        case TransactionType.deposit:
        case TransactionType.withdrawal:
        case TransactionType.fee:
        case TransactionType.tax:
        case TransactionType.interest:
        case TransactionType.exchange:
          break;
      }
    }
    return quantity;
  }

  static double _legacyOpeningPrice({
    required Holding holding,
    required double openingQuantity,
    required List<TransactionRecord> transactions,
  }) {
    final buyCost = transactions
        .where((transaction) => transaction.type == TransactionType.buy)
        .fold<double>(0, (sum, transaction) => sum + transaction.totalCost);
    final soldQuantity = transactions
        .where((transaction) => transaction.type == TransactionType.sell)
        .fold<double>(0, (sum, transaction) => sum + transaction.quantity);
    final openingQuantityRemaining = openingQuantity - soldQuantity;
    if (openingQuantityRemaining > 0) {
      final inferredPrice =
          ((holding.quantity * holding.averagePrice) - buyCost) /
          openingQuantityRemaining;
      if (inferredPrice.isFinite && inferredPrice > 0) return inferredPrice;
    }
    return holding.averagePrice > 0
        ? holding.averagePrice
        : holding.latestPrice;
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

class _LegacyHoldingMigration {
  const _LegacyHoldingMigration({
    required this.holdings,
    required this.transactions,
    required this.cashBalances,
    required this.marketPrices,
    required this.marketDayChanges,
    required this.didMigrate,
  });

  final List<Holding> holdings;
  final List<TransactionRecord> transactions;
  final Map<String, double> cashBalances;
  final Map<String, double> marketPrices;
  final Map<String, double> marketDayChanges;
  final bool didMigrate;
}

class _MarketPriceNormalization {
  const _MarketPriceNormalization({
    required this.prices,
    required this.didNormalize,
  });

  final Map<String, double> prices;
  final bool didNormalize;
}
