import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/models.dart';
import '../services/market_data_service.dart';
import 'investment_repository.dart';

class LocalJsonInvestmentRepository
    implements
        InvestmentRepository,
        MarketDataRefreshRepository,
        AssetPriceHistoryRepository {
  LocalJsonInvestmentRepository._({
    required this._storageFile,
    required this._state,
    required this._marketDataService,
  });

  static const _schemaVersion = 5;
  static const _ledgerSchemaVersion = 2;
  static const _legacyLedgerSchemaVersion = 1;
  static const _baseCurrency = 'KRW';
  static const _storageFileName = 'investment_data_v1.json';
  static const _appDataDirectoryName = 'portfolio_journal';
  static const _legacyAppDataDirectoryName = 'my_finance_portfolio';
  static const _macOSBundleDirectoryName = 'com.portfoliojournal.app';
  static const _legacyMacOSBundleDirectoryName = 'com.myfinance.portfolio';
  static const _androidApplicationId = 'com.portfoliojournal.app';
  static const _legacyAndroidApplicationId = 'com.myfinance.portfolio';
  static const _fallbackExchangeRates = {'KRW': 1.0, 'USD': 1375.0};

  final File _storageFile;
  _RepositoryState _state;
  final MarketDataService _marketDataService;
  Future<void> _operationTail = Future.value();

  static Future<LocalJsonInvestmentRepository> open({
    File? storageFile,
    MarketDataService? marketDataService,
  }) async {
    final file = storageFile ?? await defaultStorageFile();
    if (await file.exists()) {
      final state = _RepositoryState.fromJson(
        jsonDecode(await file.readAsString()) as Map<String, dynamic>,
      );
      final repository = LocalJsonInvestmentRepository._(
        storageFile: file,
        state: state,
        marketDataService: marketDataService ?? CompositeMarketDataService(),
      );
      if (state.hasPendingMigration) {
        await repository._persist();
      }
      return repository;
    }

    final repository = LocalJsonInvestmentRepository._(
      storageFile: file,
      state: await _RepositoryState.empty(),
      marketDataService: marketDataService ?? CompositeMarketDataService(),
    );
    await repository._persist();
    return repository;
  }

  static Future<File> defaultStorageFile({
    String fileName = _storageFileName,
  }) async {
    final appDirectory = _defaultAppSupportDirectory();
    final storageFile = File(
      '${appDirectory.path}${Platform.pathSeparator}$fileName',
    );
    if (await storageFile.exists()) return storageFile;

    final legacyDirectory = _legacyAppSupportDirectory();
    final legacyFile = File(
      '${legacyDirectory.path}${Platform.pathSeparator}$fileName',
    );
    if (await legacyFile.exists()) return legacyFile;

    return storageFile;
  }

  File get storageFile => _storageFile;

  static Directory _defaultAppSupportDirectory() {
    final override =
        _nonEmptyEnv('PORTFOLIO_JOURNAL_LOCAL_DATA_DIR') ??
        _nonEmptyEnv('MYFINANCE_LOCAL_DATA_DIR');
    if (override != null) {
      return Directory(override);
    }

    return _platformAppSupportDirectory(
      directoryName: _appDataDirectoryName,
      macOSBundleDirectoryName: _macOSBundleDirectoryName,
      androidApplicationId: _androidApplicationId,
    );
  }

  static Directory _legacyAppSupportDirectory() {
    return _platformAppSupportDirectory(
      directoryName: _legacyAppDataDirectoryName,
      macOSBundleDirectoryName: _legacyMacOSBundleDirectoryName,
      androidApplicationId: _legacyAndroidApplicationId,
    );
  }

  static Directory _platformAppSupportDirectory({
    required String directoryName,
    required String macOSBundleDirectoryName,
    required String androidApplicationId,
  }) {
    if (Platform.isMacOS) {
      final home = _requiredEnv('HOME');
      return Directory(
        _join(
          home,
          'Library',
          'Application Support',
          macOSBundleDirectoryName,
          directoryName,
        ),
      );
    }

    if (Platform.isIOS) {
      final home = _requiredEnv('HOME');
      return Directory(
        _join(home, 'Library', 'Application Support', directoryName),
      );
    }

    if (Platform.isLinux) {
      final xdgDataHome = _nonEmptyEnv('XDG_DATA_HOME');
      if (xdgDataHome != null) {
        return Directory(_join(xdgDataHome, directoryName));
      }
      final home = _requiredEnv('HOME');
      return Directory(_join(home, '.local', 'share', directoryName));
    }

    if (Platform.isWindows) {
      final appData =
          _nonEmptyEnv('APPDATA') ??
          _nonEmptyEnv('LOCALAPPDATA') ??
          _nonEmptyEnv('USERPROFILE');
      if (appData == null) {
        throw StateError(
          'Set PORTFOLIO_JOURNAL_LOCAL_DATA_DIR; no Windows profile directory was found.',
        );
      }
      return Directory(_join(appData, directoryName));
    }

    if (Platform.isAndroid) {
      return Directory('/data/data/$androidApplicationId/files/$directoryName');
    }

    throw StateError(
      'Set PORTFOLIO_JOURNAL_LOCAL_DATA_DIR; unsupported platform ${Platform.operatingSystem}.',
    );
  }

  static String? _nonEmptyEnv(String name) {
    final value = Platform.environment[name]?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  static String _requiredEnv(String name) {
    final value = _nonEmptyEnv(name);
    if (value == null) {
      throw StateError(
        'Set PORTFOLIO_JOURNAL_LOCAL_DATA_DIR; $name is not available.',
      );
    }
    return value;
  }

  static String _join(
    String first,
    String second, [
    String? third,
    String? fourth,
    String? fifth,
  ]) {
    final parts = [first, second, third, fourth, fifth].whereType<String>();
    return parts.join(Platform.pathSeparator);
  }

  @override
  List<Asset> get allAssets {
    final assets = _state.assets.values.toList()
      ..sort((a, b) => a.ticker.compareTo(b.ticker));
    return List.unmodifiable(assets);
  }

  @override
  Future<PortfolioSnapshot> getSnapshot() async {
    return _buildSnapshot();
  }

  PortfolioSnapshot _buildSnapshot({
    RefreshOutcome? refreshOutcome,
    DataFreshness? priceFreshness,
  }) {
    final projection = _projectPortfolio();
    return PortfolioSnapshot(
      holdings: projection.holdings,
      cashBalances: projection.cashBalances,
      baseCurrency: projection.baseCurrency,
      exchangeRates: projection.exchangeRates,
      refreshedAt: _state.lastRefresh,
      realizedGainLoss: projection.realizedGainLoss,
      calculationPolicyVersion: PortfolioAccounting.policyVersion,
      priceFreshness:
          priceFreshness ??
          DataFreshness(asOf: _state.lastRefresh, source: 'local-cache'),
      fxFreshness: DataFreshness(
        asOf: _state.exchangeRatesRefreshedAt,
        source: _state.exchangeRatesSource,
        status: _state.exchangeRatesStatus,
        message: _state.exchangeRatesMessage,
      ),
      refreshOutcome: refreshOutcome,
    );
  }

  @override
  Future<List<MarketIndicator>> getMarketIndicators() async {
    return List.unmodifiable(_state.marketIndicators);
  }

  @override
  Future<PortfolioSnapshot> refresh() {
    return refreshMarketData();
  }

  @override
  Future<PortfolioSnapshot> refreshMarketData({
    Set<MarketDataCategory> categories = allMarketDataCategories,
  }) {
    return _serializeOperation(
      () => _refreshMarketDataNow(categories: categories),
    );
  }

  @override
  Future<AssetPriceHistory> fetchAssetPriceHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) {
    return _marketDataService.fetchHistory(
      asset,
      range: range,
      interval: interval,
    );
  }

  Future<PortfolioSnapshot> _refreshMarketDataNow({
    required Set<MarketDataCategory> categories,
  }) async {
    final MarketDataSnapshot snapshot;
    final attemptedAt = DateTime.now().toUtc();
    final quoteAssets = _quoteAssets(categories).toList();
    final pricesRequested =
        categories.contains(MarketDataCategory.crypto) ||
        categories.contains(MarketDataCategory.securities);
    final exchangeRatesRequested =
        categories.contains(MarketDataCategory.fx) && _requiresUsdRate();
    try {
      snapshot = await _marketDataService.fetchSnapshot(
        quoteAssets,
        includeExchangeRates: exchangeRatesRequested,
        includeIndices: categories.contains(MarketDataCategory.securities),
      );
    } on MarketDataException catch (error) {
      return _failedRefreshSnapshot(
        attemptedAt,
        error.toString(),
        pricesRequested: pricesRequested,
      );
    } on IOException catch (error) {
      return _failedRefreshSnapshot(
        attemptedAt,
        error.toString(),
        pricesRequested: pricesRequested,
      );
    } on TimeoutException catch (error) {
      return _failedRefreshSnapshot(
        attemptedAt,
        error.toString(),
        pricesRequested: pricesRequested,
      );
    }
    final refreshedAt = DateTime.now().toUtc();
    final updatedQuoteCount = _updatedQuoteAssetCount(
      quoteAssets,
      snapshot.quotes,
    );
    final skippedQuoteCount = quoteAssets.length - updatedQuoteCount;
    final skippedCount =
        skippedQuoteCount +
        (exchangeRatesRequested
            ? snapshot.exchangeRatesFreshness.skippedCount
            : 0);
    final status = quoteAssets.isNotEmpty && updatedQuoteCount == 0
        ? DataFreshnessStatus.unavailable
        : skippedCount > 0
        ? DataFreshnessStatus.partial
        : DataFreshnessStatus.fresh;
    final message = status == DataFreshnessStatus.unavailable
        ? 'Latest prices are unavailable for the current holdings.'
        : skippedQuoteCount > 0
        ? 'Some holdings are unsupported by the current market provider.'
        : snapshot.exchangeRatesFreshness.message;
    _applyQuotes(snapshot.quotes);
    _applyMarketIndicators(snapshot.marketIndicators);
    if (exchangeRatesRequested) {
      _applyExchangeRates(snapshot);
    }
    if (updatedQuoteCount > 0) {
      _state.lastRefresh = refreshedAt;
    }
    await _persist();
    final refreshOutcome = RefreshOutcome(
      status: status,
      attemptedAt: refreshedAt,
      source: snapshot.source,
      message: message,
      updatedCount: updatedQuoteCount,
      skippedCount: skippedCount,
    );
    final priceFreshness = pricesRequested
        ? refreshOutcome.toPriceFreshness(
            asOf: updatedQuoteCount > 0 ? refreshedAt : _state.lastRefresh,
            fallbackSource: 'local-cache',
            fallbackMessage: message,
          )
        : null;
    return _buildSnapshot(
      refreshOutcome: refreshOutcome,
      priceFreshness: priceFreshness,
    );
  }

  PortfolioSnapshot _failedRefreshSnapshot(
    DateTime attemptedAt,
    String error, {
    required bool pricesRequested,
  }) {
    final outcome = RefreshOutcome.failed(
      attemptedAt: attemptedAt,
      source: 'local-cache',
      message: 'Latest price refresh failed.',
    );
    return _buildSnapshot(
      refreshOutcome: outcome,
      priceFreshness: pricesRequested
          ? outcome.toPriceFreshness(
              asOf: _state.lastRefresh,
              fallbackSource: 'local-cache',
              fallbackMessage: error,
            )
          : null,
    );
  }

  @override
  Future<List<TransactionRecord>> getTransactions() async {
    final copy = [..._state.transactions]
      ..sort((a, b) => b.date.compareTo(a.date));
    return List.unmodifiable(copy);
  }

  @override
  Future<void> addTransaction(TransactionRecord transaction) async {
    await _serializeOperation(
      () => _replaceLedgerDocumentNow(buildLedgerWithTransaction(transaction)),
    );
  }

  @override
  Future<AssetProfile?> getAssetProfile(String assetTicker) async {
    return _state.assetProfiles[assetTicker.toUpperCase()];
  }

  @override
  Future<AssetProfile> saveAssetProfile({
    required String assetTicker,
    required String? nameOverride,
    required String? sectorOverride,
    required String memo,
  }) {
    return _serializeOperation(() async {
      final candidate = buildLedgerWithProfileEdits(
        assetTicker: assetTicker,
        nameOverride: nameOverride,
        sectorOverride: sectorOverride,
        memo: memo,
      );
      await _replaceLedgerDocumentNow(candidate);
      return _state.assetProfiles[assetTicker.toUpperCase()]!;
    });
  }

  @override
  Future<List<TradeJournalEntry>> getEntries() async {
    final copy = [..._state.journalEntries]
      ..sort((a, b) => b.date.compareTo(a.date));
    return List.unmodifiable(copy);
  }

  @override
  Future<void> saveEntry(TradeJournalEntry entry) async {
    await _serializeOperation(
      () => _replaceLedgerDocumentNow(buildLedgerWithEntry(entry)),
    );
  }

  Map<String, dynamic> exportLedgerDocument() {
    return _ledgerDocument(
      assets: _state.assets,
      transactions: _state.transactions,
      journalEntries: _state.journalEntries,
      cashBalances: _state.cashBalances,
      assetProfiles: _state.assetProfiles,
    );
  }

  Map<String, dynamic> buildLedgerWithTransaction(
    TransactionRecord transaction,
  ) {
    if (_state.transactions.any((item) => item.id == transaction.id)) {
      throw StateError('Transaction ID "${transaction.id}" already exists.');
    }
    final projectedTransactions = [..._state.transactions, transaction];
    _projectPortfolio(transactions: projectedTransactions);
    final assets = Map<String, Asset>.of(_state.assets);
    assets[transaction.asset.ticker] = transaction.asset;
    return _ledgerDocument(
      assets: assets,
      transactions: projectedTransactions,
      journalEntries: _state.journalEntries,
      cashBalances: _state.cashBalances,
      assetProfiles: _state.assetProfiles,
    );
  }

  Map<String, dynamic> buildLedgerWithEntry(TradeJournalEntry entry) {
    final entries = [..._state.journalEntries];
    final index = entries.indexWhere((item) => item.id == entry.id);
    if (index >= 0) {
      entries[index] = entry;
    } else {
      entries.add(entry);
    }
    final assets = Map<String, Asset>.of(_state.assets);
    assets[entry.asset.ticker] = entry.asset;
    return _ledgerDocument(
      assets: assets,
      transactions: _state.transactions,
      journalEntries: entries,
      cashBalances: _state.cashBalances,
      assetProfiles: _state.assetProfiles,
    );
  }

  Map<String, dynamic> buildLedgerWithProfileEdits({
    required String assetTicker,
    required String? nameOverride,
    required String? sectorOverride,
    required String memo,
  }) {
    final asset = _state.assets[assetTicker];
    if (asset == null) {
      throw StateError('Asset ticker "$assetTicker" does not exist.');
    }
    final normalizedName = _normalizedOverride(nameOverride);
    final normalizedSector = _normalizedOverride(sectorOverride);
    final profiles = Map<String, AssetProfile>.of(_state.assetProfiles);
    final key = assetTicker.toUpperCase();
    final existing = profiles[key];
    profiles[key] = existing == null
        ? AssetProfile.create(
            assetTicker: asset.ticker,
            nameOverride: normalizedName,
            sectorOverride: normalizedSector,
            memo: memo,
          )
        : existing.withEdits(
            nameOverride: normalizedName,
            sectorOverride: normalizedSector,
            memo: memo,
          );
    return _ledgerDocument(
      assets: _state.assets,
      transactions: _state.transactions,
      journalEntries: _state.journalEntries,
      cashBalances: _state.cashBalances,
      assetProfiles: profiles,
    );
  }

  Future<void> replaceLedgerDocument(Map<String, dynamic> document) async {
    await _serializeOperation(() => _replaceLedgerDocumentNow(document));
  }

  Future<void> _replaceLedgerDocumentNow(Map<String, dynamic> document) async {
    final candidate = _stateWithLedgerDocument(document);
    PortfolioAccounting.project(
      openingHoldings: const [],
      openingCashBalances: candidate.cashBalances,
      transactions: candidate.transactions,
      latestPrices: {
        ..._latestTradePrices(candidate.transactions),
        ...candidate.marketPrices,
      },
      latestDayChanges: candidate.marketDayChanges,
      baseCurrency: _baseCurrency,
      exchangeRates: candidate.exchangeRates,
      calculatedAt: candidate.lastRefresh,
    );
    await _persistState(candidate);
    _state = candidate;
  }

  Map<String, dynamic> _ledgerDocument({
    required Map<String, Asset> assets,
    required List<TransactionRecord> transactions,
    required List<TradeJournalEntry> journalEntries,
    required Map<String, double> cashBalances,
    required Map<String, AssetProfile> assetProfiles,
  }) {
    final sortedAssets = assets.values.toList()
      ..sort((a, b) => a.ticker.compareTo(b.ticker));
    final sortedProfiles = assetProfiles.values.toList()
      ..sort((a, b) => a.assetTicker.compareTo(b.assetTicker));
    return {
      'ledgerSchemaVersion': _ledgerSchemaVersion,
      'calculationPolicyVersion': PortfolioAccounting.policyVersion,
      'baseCurrency': _baseCurrency,
      'cashBalances': cashBalances,
      'cashBalancesAreOpeningBalances': true,
      'assets': [for (final asset in sortedAssets) asset.toJson()],
      'transactions': [
        for (final transaction in transactions) transaction.toJson(),
      ],
      'journalEntries': [for (final entry in journalEntries) entry.toJson()],
      'assetProfiles': [for (final profile in sortedProfiles) profile.toJson()],
    };
  }

  _RepositoryState _stateWithLedgerDocument(Map<String, dynamic> document) {
    final ledgerSchemaVersion = document['ledgerSchemaVersion'];
    if (ledgerSchemaVersion is! int ||
        (ledgerSchemaVersion != _ledgerSchemaVersion &&
            ledgerSchemaVersion != _legacyLedgerSchemaVersion)) {
      throw FormatException(
        'Unsupported server ledger schema $ledgerSchemaVersion.',
      );
    }
    if (ledgerSchemaVersion == _legacyLedgerSchemaVersion &&
        document.containsKey('assetProfiles')) {
      throw const FormatException(
        'Legacy server ledgers cannot contain asset profiles.',
      );
    }
    if (document['calculationPolicyVersion'] !=
        PortfolioAccounting.policyVersion) {
      throw const FormatException(
        'The server ledger uses an incompatible calculation policy.',
      );
    }
    if (document['baseCurrency'] != _baseCurrency ||
        document['cashBalancesAreOpeningBalances'] != true) {
      throw const FormatException(
        'The server ledger has incompatible cash-balance metadata.',
      );
    }

    final assets = <String, Asset>{};
    for (final assetJson in _requiredMapList(document, 'assets')) {
      final asset = Asset.fromJson(assetJson);
      if (assets.containsKey(asset.ticker)) {
        throw FormatException(
          'The server ledger contains duplicate asset ticker '
          '"${asset.ticker}".',
        );
      }
      assets[asset.ticker] = asset;
    }
    final transactions = _requiredMapList(
      document,
      'transactions',
    ).map(TransactionRecord.fromJson).toList();
    final transactionIds = <String>{};
    for (final transaction in transactions) {
      if (!transactionIds.add(transaction.id)) {
        throw FormatException(
          'The server ledger contains duplicate transaction ID '
          '"${transaction.id}".',
        );
      }
    }
    final journalEntries = _requiredMapList(
      document,
      'journalEntries',
    ).map(TradeJournalEntry.fromJson).toList();
    final journalIds = <String>{};
    for (final entry in journalEntries) {
      if (!journalIds.add(entry.id)) {
        throw FormatException(
          'The server ledger contains duplicate journal ID "${entry.id}".',
        );
      }
      final transactionId = entry.transactionId;
      if (transactionId != null && !transactionIds.contains(transactionId)) {
        throw FormatException(
          'Journal entry "${entry.id}" references a missing transaction.',
        );
      }
    }
    final cashBalances = _requiredCashBalances(document);
    final assetProfiles = ledgerSchemaVersion == _ledgerSchemaVersion
        ? _assetProfilesFromLedger(document, assets)
        : <String, AssetProfile>{};

    return _RepositoryState(
      assets: assets,
      assetProfiles: assetProfiles,
      holdings: const [],
      transactions: transactions,
      journalEntries: journalEntries,
      marketIndicators: _state.marketIndicators,
      cashBalances: cashBalances,
      exchangeRates: _state.exchangeRates,
      marketPrices: _state.marketPrices,
      marketDayChanges: _state.marketDayChanges,
      lastRefresh: _state.lastRefresh,
      exchangeRatesRefreshedAt: _state.exchangeRatesRefreshedAt,
      exchangeRatesSource: _state.exchangeRatesSource,
      exchangeRatesStatus: _state.exchangeRatesStatus,
      exchangeRatesMessage: _state.exchangeRatesMessage,
      localStoreId: _state.localStoreId,
      createdAt: _state.createdAt,
      updatedAt: _state.updatedAt,
      revision: _state.revision,
    );
  }

  List<Map<String, dynamic>> _requiredMapList(
    Map<String, dynamic> document,
    String key,
  ) {
    final value = document[key];
    if (value is! List<dynamic>) {
      throw FormatException('The server ledger field "$key" must be a list.');
    }
    final result = <Map<String, dynamic>>[];
    for (final item in value) {
      if (item is! Map<String, dynamic>) {
        throw FormatException(
          'The server ledger field "$key" contains a malformed record.',
        );
      }
      result.add(item);
    }
    return result;
  }

  Map<String, double> _requiredCashBalances(Map<String, dynamic> document) {
    final value = document['cashBalances'];
    if (value is! Map<String, dynamic> || value.isEmpty) {
      throw const FormatException(
        'The server ledger does not contain opening cash balances.',
      );
    }
    final result = <String, double>{};
    for (final entry in value.entries) {
      final number = entry.value;
      if (entry.key.trim().isEmpty ||
          number is! num ||
          !number.toDouble().isFinite) {
        throw const FormatException(
          'The server ledger contains a malformed cash balance.',
        );
      }
      result[entry.key.toUpperCase()] = number.toDouble();
    }
    return result;
  }

  Map<String, AssetProfile> _assetProfilesFromLedger(
    Map<String, dynamic> document,
    Map<String, Asset> assets,
  ) {
    final profiles = <String, AssetProfile>{};
    final ids = <String>{};
    for (final profileJson in _requiredMapList(document, 'assetProfiles')) {
      final profile = AssetProfile.fromJson(profileJson);
      final key = profile.assetTicker.toUpperCase();
      if (!ids.add(profile.id)) {
        throw FormatException(
          'The server ledger contains duplicate asset profile ID '
          '"${profile.id}".',
        );
      }
      if (profiles.containsKey(key)) {
        throw FormatException(
          'The server ledger contains duplicate asset profile ticker '
          '"${profile.assetTicker}".',
        );
      }
      if (!assets.containsKey(profile.assetTicker)) {
        throw FormatException(
          'Asset profile "${profile.id}" references a missing asset.',
        );
      }
      profiles[key] = profile;
    }
    return profiles;
  }

  static String? _normalizedOverride(String? value) {
    final normalized = value?.trim();
    if (normalized == null || normalized.isEmpty) return null;
    if (normalized != value) {
      throw const FormatException(
        'Asset profile overrides cannot have surrounding whitespace.',
      );
    }
    return value;
  }

  PortfolioAccountingResult _projectPortfolio({
    List<TransactionRecord>? transactions,
  }) {
    return PortfolioAccounting.project(
      openingHoldings: const [],
      openingCashBalances: _state.cashBalances,
      transactions: transactions ?? _state.transactions,
      latestPrices: _latestPrices(),
      latestDayChanges: _latestDayChanges(),
      baseCurrency: _baseCurrency,
      exchangeRates: _state.exchangeRates,
      calculatedAt: _state.lastRefresh,
    );
  }

  Map<String, double> _latestPrices() {
    return {
      ..._latestTradePrices(_state.transactions),
      for (final holding in _state.holdings)
        holding.asset.ticker: holding.latestPrice,
      ..._state.marketPrices,
    };
  }

  Map<String, double> _latestTradePrices(
    Iterable<TransactionRecord> transactions,
  ) {
    final ordered =
        transactions
            .where(
              (transaction) =>
                  transaction.type == TransactionType.buy ||
                  transaction.type == TransactionType.sell,
            )
            .toList()
          ..sort((a, b) {
            final dateComparison = a.date.compareTo(b.date);
            if (dateComparison != 0) return dateComparison;
            return a.id.compareTo(b.id);
          });
    return {
      for (final transaction in ordered)
        transaction.asset.ticker: transaction.price,
    };
  }

  Map<String, double> _latestDayChanges() {
    return {
      for (final holding in _state.holdings)
        if (holding.dayChangePercent != null)
          holding.asset.ticker: holding.dayChangePercent!,
      ..._state.marketDayChanges,
    };
  }

  Iterable<Asset> _quoteAssets(Set<MarketDataCategory> categories) sync* {
    final seen = <String>{};
    for (final holding in _projectPortfolio().holdings) {
      final asset = holding.asset;
      if (!_categorySelected(asset, categories)) continue;
      if (seen.add(asset.ticker)) yield asset;
    }
  }

  bool _categorySelected(Asset asset, Set<MarketDataCategory> categories) {
    return switch (asset.type) {
      AssetType.crypto => categories.contains(MarketDataCategory.crypto),
      AssetType.stock ||
      AssetType.etf ||
      AssetType.other => categories.contains(MarketDataCategory.securities),
      AssetType.cash => false,
    };
  }

  void _applyQuotes(Map<String, MarketQuote> quotes) {
    if (quotes.isEmpty) return;

    for (final asset in _state.assets.values) {
      final quote = _quoteFor(asset.ticker, quotes);
      if (quote == null) continue;
      _state.marketPrices[asset.ticker] = quote.price;
      final dayChangePercent = _acceptedDailyChange(quote.dayChangePercent);
      if (dayChangePercent == null) {
        _state.marketDayChanges.remove(asset.ticker);
      } else {
        _state.marketDayChanges[asset.ticker] = dayChangePercent;
      }
    }

    for (var index = 0; index < _state.holdings.length; index++) {
      final holding = _state.holdings[index];
      final quote = _quoteFor(holding.asset.ticker, quotes);
      if (quote == null) continue;
      final dayChangePercent = _acceptedDailyChange(quote.dayChangePercent);
      _state.holdings[index] = holding.copyWith(
        latestPrice: quote.price,
        dayChangePercent: dayChangePercent,
        clearDayChangePercent: dayChangePercent == null,
      );
    }
  }

  MarketQuote? _quoteFor(String ticker, Map<String, MarketQuote> quotes) {
    final normalized = ticker.toUpperCase();
    return quotes[normalized] ?? quotes[upbitMarketForSymbol(normalized)];
  }

  int _updatedQuoteAssetCount(
    Iterable<Asset> assets,
    Map<String, MarketQuote> quotes,
  ) {
    var count = 0;
    for (final asset in assets) {
      if (_quoteFor(asset.ticker, quotes) != null) count += 1;
    }
    return count;
  }

  void _applyExchangeRates(MarketDataSnapshot snapshot) {
    _state.exchangeRates.addAll(snapshot.exchangeRates);
    final hasUsdRate =
        snapshot.exchangeRates['USD']?.isFinite == true &&
        (snapshot.exchangeRates['USD'] ?? 0) > 0;
    if (hasUsdRate) {
      _state.exchangeRatesRefreshedAt =
          snapshot.exchangeRatesFreshness.asOf ?? DateTime.now().toUtc();
      _state.exchangeRatesSource =
          snapshot.exchangeRatesFreshness.source ?? 'local-cache';
      _state.exchangeRatesStatus = DataFreshnessStatus.fresh;
      _state.exchangeRatesMessage = null;
      return;
    }
    if (_requiresUsdRate()) {
      _state.exchangeRatesStatus = DataFreshnessStatus.stale;
      _state.exchangeRatesMessage =
          snapshot.exchangeRatesFreshness.message ??
          'USD/KRW refresh unavailable; using the previous exchange rate.';
      _state.exchangeRatesSource =
          snapshot.exchangeRatesFreshness.source ?? _state.exchangeRatesSource;
    }
  }

  void _applyMarketIndicators(Iterable<MarketIndicator> indicators) {
    final updates = {
      for (final indicator in indicators) indicator.id: indicator,
    };
    if (updates.isEmpty) return;
    final merged = {
      for (final indicator in _state.marketIndicators) indicator.id: indicator,
      ...updates,
    };
    _state.marketIndicators
      ..clear()
      ..addAll(merged.values);
  }

  bool _requiresUsdRate() {
    final projection = _projectPortfolio();
    return projection.cashBalances.entries.any(
          (entry) =>
              entry.key.toUpperCase() == 'USD' && entry.value.abs() > 0.000001,
        ) ||
        projection.holdings.any(
          (holding) => holding.asset.currency.toUpperCase() == 'USD',
        );
  }

  Future<void> _persist() async {
    await _persistState(_state);
  }

  Future<void> _persistState(_RepositoryState state) async {
    await _storageFile.parent.create(recursive: true);
    state.markPersisting();
    final encoder = const JsonEncoder.withIndent('  ');
    final temporaryFile = File('${_storageFile.path}.tmp');
    await temporaryFile.writeAsString(
      '${encoder.convert(state.toJson())}\n',
      flush: true,
    );
    if (await _storageFile.exists()) {
      final previousFile = File('${_storageFile.path}.previous');
      if (await previousFile.exists()) await previousFile.delete();
      await _storageFile.copy(previousFile.path);
      try {
        await temporaryFile.rename(_storageFile.path);
        return;
      } on FileSystemException {
        await _storageFile.delete();
        try {
          await temporaryFile.rename(_storageFile.path);
          return;
        } on FileSystemException {
          if (!await _storageFile.exists() && await previousFile.exists()) {
            await previousFile.copy(_storageFile.path);
          }
          rethrow;
        }
      }
    }
    await temporaryFile.rename(_storageFile.path);
  }

  Future<T> _serializeOperation<T>(Future<T> Function() operation) {
    final completer = Completer<T>();
    _operationTail = _operationTail.then((_) async {
      try {
        completer.complete(await operation());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }
}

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
  DateTime exchangeRatesRefreshedAt;
  String? exchangeRatesSource;
  DataFreshnessStatus exchangeRatesStatus;
  String? exchangeRatesMessage;
  final bool hasPendingMigration;

  static Future<_RepositoryState> empty() async {
    return _RepositoryState(
      assets: const {},
      assetProfiles: const {},
      holdings: const [],
      transactions: const [],
      journalEntries: const [],
      marketIndicators: _defaultMarketIndicators(),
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
    final marketPrices = _marketPricesFromJson(json, assets);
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
    return _RepositoryState(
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

  static Map<String, Asset> _collectAssets({
    required Map<String, Asset> assets,
    required List<Holding> holdings,
    required List<TransactionRecord> transactions,
    required List<TradeJournalEntry> journalEntries,
  }) {
    final collected = Map<String, Asset>.of(assets);
    for (final holding in holdings) {
      collected[holding.asset.ticker] = holding.asset;
    }
    for (final transaction in transactions) {
      collected[transaction.asset.ticker] = transaction.asset;
      final linkedAsset = transaction.linkedAsset;
      if (linkedAsset != null) {
        collected[linkedAsset.ticker] = linkedAsset;
      }
    }
    for (final entry in journalEntries) {
      collected[entry.asset.ticker] = entry.asset;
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

  static List<MarketIndicator> _defaultMarketIndicators() {
    return const [];
  }

  static _MarketPriceNormalization _marketPricesFromJson(
    Map<String, dynamic> json,
    Map<String, Asset> assets,
  ) {
    final prices = _doubleMap(json['marketPrices']);
    final normalizedPrices = <String, double>{};
    var didNormalize = false;
    for (final entry in prices.entries) {
      final normalized = _normalizeMarketPrice(entry.key, entry.value, assets);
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

  static _ExchangeRateNormalization _exchangeRatesFromJson(
    Map<String, dynamic> json, {
    required Iterable<Asset> assets,
    required Iterable<Holding> holdings,
    required Iterable<TransactionRecord> transactions,
    required Map<String, double> cashBalances,
  }) {
    final normalized = ExchangeRateHelper.normalize(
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

    return _ExchangeRateNormalization(
      rates: normalized.rates,
      didBackfill: normalized.didBackfill,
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

class _ExchangeRateNormalization {
  const _ExchangeRateNormalization({
    required this.rates,
    required this.didBackfill,
  });

  final Map<String, double> rates;
  final bool didBackfill;
}

class _MarketPriceNormalization {
  const _MarketPriceNormalization({
    required this.prices,
    required this.didNormalize,
  });

  final Map<String, double> prices;
  final bool didNormalize;
}
