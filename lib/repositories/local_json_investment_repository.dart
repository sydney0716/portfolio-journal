import 'dart:async';
import 'dart:io';

import '../accounting/performance_history.dart';
import '../models/models.dart';
import '../models/performance_market_history.dart';
import '../services/market_data_service.dart';
import '../services/serial_operation_queue.dart';
import 'durable_json_file.dart';
import 'investment_repository.dart';
import 'ledger_codec.dart';

part 'local_json_state.dart';

class LocalJsonInvestmentRepository extends InvestmentRepository {
  LocalJsonInvestmentRepository._({
    required this._storageFile,
    required this._state,
    required this._marketDataService,
    this.writeCheckpoint,
  });

  static const _schemaVersion = 5;
  static const _ledgerSchemaVersion = LedgerCodec.currentVersion;
  static const _baseCurrency = 'KRW';
  static const _storageFileName = 'investment_data_v1.json';
  static const _appDataDirectoryName = 'portfolio_journal';
  static const _macOSBundleDirectoryName = 'com.portfoliojournal.app';
  static const _androidApplicationId = 'com.portfoliojournal.app';
  static const _fallbackExchangeRates = {'KRW': 1.0, 'USD': 1375.0};

  final File _storageFile;
  _RepositoryState _state;
  final MarketDataService _marketDataService;
  final JsonWriteCheckpoint? writeCheckpoint;
  final _operations = SerialOperationQueue();

  ({
    DateTime day,
    DateTime start,
    Set<(String, AssetType, String, String)> assets,
    Future<PerformanceMarketHistory> data,
  })?
  _performanceMarket;

  static Future<LocalJsonInvestmentRepository> open({
    File? storageFile,
    MarketDataService? marketDataService,
    JsonWriteCheckpoint? writeCheckpoint,
  }) async {
    final file = storageFile ?? await defaultStorageFile();
    final state = await DurableJsonFile.read(file, _RepositoryState.fromJson);
    if (state != null) {
      final repository = LocalJsonInvestmentRepository._(
        storageFile: file,
        state: state,
        marketDataService: marketDataService ?? CompositeMarketDataService(),
        writeCheckpoint: writeCheckpoint,
      );
      if (state.needsExchangeRateWrite) {
        await repository._persist();
      }
      return repository;
    }

    final repository = LocalJsonInvestmentRepository._(
      storageFile: file,
      state: _RepositoryState.empty(),
      marketDataService: marketDataService ?? CompositeMarketDataService(),
      writeCheckpoint: writeCheckpoint,
    );
    await repository._persist();
    return repository;
  }

  static Future<File> defaultStorageFile({
    String fileName = _storageFileName,
  }) async {
    return File(
      [_defaultAppSupportPath(), fileName].join(Platform.pathSeparator),
    );
  }

  static String _defaultAppSupportPath() {
    final override = Platform.environment['PORTFOLIO_JOURNAL_LOCAL_DATA_DIR']
        ?.trim();
    if (override != null && override.isNotEmpty) {
      return override;
    }

    if (Platform.isMacOS) {
      final home = Platform.environment['HOME']?.trim();
      if (home == null || home.isEmpty) {
        throw StateError(
          'Set PORTFOLIO_JOURNAL_LOCAL_DATA_DIR; HOME is not available.',
        );
      }
      return [
        home,
        'Library',
        'Application Support',
        _macOSBundleDirectoryName,
        _appDataDirectoryName,
      ].join(Platform.pathSeparator);
    }

    if (Platform.isAndroid) {
      return '/data/data/$_androidApplicationId/files/$_appDataDirectoryName';
    }

    throw StateError(
      'Set PORTFOLIO_JOURNAL_LOCAL_DATA_DIR; unsupported platform ${Platform.operatingSystem}.',
    );
  }

  @override
  void close() => _marketDataService.close();

  @override
  List<Asset> get allAssets {
    final assets = _state.assets.values.toList()
      ..sort((a, b) => a.ticker.compareTo(b.ticker));
    return List.unmodifiable(assets);
  }

  @override
  Future<List<Asset>> searchMarketAssets(String query) =>
      _marketDataService.searchAssets(query);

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
      netIncomeByCurrency: projection.netIncomeByCurrency,
      calculationPolicyVersion: PortfolioAccounting.policyVersion,
      priceFreshness: priceFreshness ?? _state.priceFreshness,
      fxFreshness: _state.exchangeRatesFreshness,
      refreshOutcome: refreshOutcome,
    );
  }

  @override
  Future<PerformanceHistory?> getPerformanceHistory(
    PortfolioSnapshot live, {
    required DateTime now,
    bool retry = false,
  }) async {
    final state = _state;
    final today = koreanDay(now);
    final transactions = state.transactions
        .where((tx) => !koreanDay(tx.date).isAfter(today))
        .toList();
    if (transactions.isEmpty) return null;
    final start = transactions
        .map((tx) => koreanDay(tx.date))
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final assets = {
      for (final tx in transactions)
        if ((tx.asset.type == AssetType.stock ||
                tx.asset.type == AssetType.etf) &&
            (tx.asset.isKoreanListing ||
                tx.asset.market.trim().toUpperCase() == 'US'))
          tx.asset.ticker: tx.asset,
    };
    final identities = {
      for (final asset in assets.values)
        (asset.ticker, asset.type, asset.market, asset.currency),
    };
    var cached = _performanceMarket;
    if (retry ||
        cached == null ||
        cached.day != today ||
        cached.start.isAfter(start) ||
        !cached.assets.containsAll(identities)) {
      cached = (
        day: today,
        start: start,
        assets: identities,
        data: _marketDataService.fetchPerformanceMarketHistory(
          assets.values.toList(),
          start: start,
        ),
      );
      _performanceMarket = cached;
    }
    return PerformanceHistory.calculate(
      transactions: transactions,
      openingCash: state.cashBalances,
      live: live,
      market: await cached.data,
      today: today,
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
    return _serializeOperation(() async {
      try {
        return await _refreshMarketDataNow(categories: categories);
      } finally {
        _performanceMarket = null;
      }
    });
  }

  @override
  Future<MarketMap?> fetchMarketMap(String market) =>
      _marketDataService.fetchMarketMap(market);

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

  @override
  Future<AssetPriceHistory> fetchIndicatorHistory(
    MarketIndicator indicator, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
  }) => _marketDataService.fetchIndicatorHistory(indicator, range: range);

  Future<PortfolioSnapshot> _refreshMarketDataNow({
    required Set<MarketDataCategory> categories,
  }) async {
    final MarketDataSnapshot snapshot;
    final attemptedAt = DateTime.now().toUtc();
    final projection = _projectPortfolio();
    final quoteAssets = _quoteAssets(categories, projection).toList();
    final pricesRequested =
        categories.contains(MarketDataCategory.crypto) ||
        categories.contains(MarketDataCategory.securities);
    final exchangeRatesRequested =
        categories.contains(MarketDataCategory.fx) &&
        _requiresUsdRate(projection);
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
    final failedCount = snapshot.providerFailures.length;
    final status = failedCount > 0
        ? (updatedQuoteCount > 0
              ? DataFreshnessStatus.partial
              : DataFreshnessStatus.failed)
        : quoteAssets.isNotEmpty && updatedQuoteCount == 0
        ? DataFreshnessStatus.unavailable
        : skippedCount > 0
        ? DataFreshnessStatus.partial
        : DataFreshnessStatus.fresh;
    final message = failedCount > 0
        ? 'Some market providers failed; available results were kept.'
        : status == DataFreshnessStatus.unavailable
        ? 'Latest prices are unavailable for the current holdings.'
        : skippedQuoteCount > 0
        ? 'Some holdings are unsupported by the current market provider.'
        : snapshot.exchangeRatesFreshness.message;
    final candidate = _RepositoryState.fromJson(_state.toJson());
    _applyQuotes(candidate, snapshot.quotes);
    _applyMarketIndicators(candidate, snapshot.marketIndicators);
    if (exchangeRatesRequested) {
      _applyExchangeRates(candidate, snapshot);
    }
    if (updatedQuoteCount > 0) {
      candidate.lastRefresh = refreshedAt;
    }
    if (pricesRequested) {
      final observations = [
        for (final asset in quoteAssets)
          _quoteFor(asset, snapshot.quotes)?.marketTime,
      ];
      final knownTimes = observations.whereType<DateTime>().toList()..sort();
      final unknownTime = observations.any((time) => time == null);
      candidate.priceFreshness = DataFreshness(
        asOf: unknownTime || knownTimes.isEmpty ? null : knownTimes.first,
        source: snapshot.source,
        status: status == DataFreshnessStatus.fresh && unknownTime
            ? DataFreshnessStatus.unavailable
            : status,
        message: unknownTime
            ? 'Provider observation time is unknown.'
            : message,
        updatedCount: updatedQuoteCount,
        failedCount: failedCount,
        skippedCount: skippedCount,
      );
    }
    await _persistState(candidate);
    _state = candidate;
    final refreshOutcome = RefreshOutcome(
      status: status,
      attemptedAt: refreshedAt,
      source: snapshot.source,
      message: message,
      updatedCount: updatedQuoteCount,
      failedCount: failedCount,
      skippedCount: skippedCount,
    );
    final priceFreshness = pricesRequested ? candidate.priceFreshness : null;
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

  @override
  Future<List<Note>> getNotes() async {
    final notes = [..._state.notes]..sort((a, b) => b.date.compareTo(a.date));
    return List.unmodifiable(notes);
  }

  @override
  Future<void> saveNote(Note note, {Iterable<Asset> linkedAssets = const []}) =>
      _serializeOperation(
        () => _replaceLedgerDocumentNow(
          buildLedgerWithNote(note, linkedAssets: linkedAssets),
        ),
      );

  @override
  Future<void> deleteNote(String id) => _serializeOperation(
    () => _replaceLedgerDocumentNow(buildLedgerWithoutNote(id)),
  );

  Map<String, dynamic> buildLedgerWithNote(
    Note note, {
    Iterable<Asset> linkedAssets = const [],
  }) {
    final assets = {
      for (final asset in _state.assets.values)
        asset.ticker.toUpperCase(): asset,
    };
    final noteAsset = note.asset;
    final canonical = noteAsset == null
        ? null
        : assets.putIfAbsent(noteAsset.ticker.toUpperCase(), () => noteAsset);
    for (final asset in linkedAssets) {
      assets.putIfAbsent(asset.ticker.toUpperCase(), () => asset);
    }
    final notes = {for (final item in _state.notes) item.id: item.toJson()};
    notes[note.id] = {...note.toJson(), 'asset': ?canonical?.toJson()};
    return {
      ...exportLedgerDocument(),
      'assets': [for (final asset in assets.values) asset.toJson()],
      'notes': notes.values.toList(),
    };
  }

  Map<String, dynamic> buildLedgerWithoutNote(String id) => {
    ...exportLedgerDocument(),
    'notes': [
      for (final note in _state.notes)
        if (note.id != id) note.toJson(),
    ],
  };

  Map<String, dynamic> exportLedgerDocument() {
    return _ledgerDocument(
      assets: _state.assets,
      transactions: _state.transactions,
      journalEntries: _state.journalEntries,
      notes: _state.notes,
      cashBalances: _state.cashBalances,
      assetProfiles: _state.assetProfiles,
    );
  }

  /// Validates a storage candidate without opening or changing its files. Used
  /// to pair interrupted server-cache writes with their matching metadata.
  static Map<String, dynamic> canonicalLedgerFromStorageDocument(
    Map<String, dynamic> document,
  ) {
    final state = _RepositoryState.fromJson(document);
    PortfolioAccounting.project(
      openingHoldings: const [],
      openingCashBalances: state.cashBalances,
      transactions: state.transactions,
      exchangeRates: state.exchangeRates,
    );
    return _ledgerDocument(
      assets: state.assets,
      transactions: state.transactions,
      journalEntries: state.journalEntries,
      notes: state.notes,
      cashBalances: state.cashBalances,
      assetProfiles: state.assetProfiles,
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
    assets.putIfAbsent(transaction.asset.ticker, () => transaction.asset);
    final linked = transaction.linkedAsset;
    if (linked != null) assets.putIfAbsent(linked.ticker, () => linked);
    return _ledgerDocument(
      assets: assets,
      transactions: projectedTransactions,
      journalEntries: _state.journalEntries,
      notes: _state.notes,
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
    assets.putIfAbsent(entry.asset.ticker, () => entry.asset);
    return _ledgerDocument(
      assets: assets,
      transactions: _state.transactions,
      journalEntries: entries,
      notes: _state.notes,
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
      notes: _state.notes,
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
      latestPrices: candidate.marketPrices,
      latestDayChanges: candidate.marketDayChanges,
      baseCurrency: _baseCurrency,
      exchangeRates: candidate.exchangeRates,
    );
    await _persistState(candidate);
    _state = candidate;
  }

  static Map<String, dynamic> _ledgerDocument({
    required Map<String, Asset> assets,
    required List<TransactionRecord> transactions,
    required List<TradeJournalEntry> journalEntries,
    required List<Note> notes,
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
      'cashBalances': Map<String, double>.of(cashBalances),
      'cashBalancesAreOpeningBalances': true,
      'assets': [for (final asset in sortedAssets) asset.toJson()],
      'transactions': [
        for (final transaction in transactions) transaction.toJson(),
      ],
      'journalEntries': [for (final entry in journalEntries) entry.toJson()],
      'notes': [for (final note in notes) note.toJson()],
      'assetProfiles': [for (final profile in sortedProfiles) profile.toJson()],
    };
  }

  _RepositoryState _stateWithLedgerDocument(Map<String, dynamic> document) {
    final canonical = LedgerCodec.decode(document);
    final assets = {
      for (final value in canonical['assets'] as List<dynamic>)
        (value as Map<String, dynamic>)['ticker'] as String: Asset.fromJson(
          value,
        ),
    };
    final transactions = (canonical['transactions'] as List<dynamic>)
        .map((row) => TransactionRecord.fromJson(row as Map<String, dynamic>))
        .toList();
    final journalEntries = (canonical['journalEntries'] as List<dynamic>)
        .map((row) => TradeJournalEntry.fromJson(row as Map<String, dynamic>))
        .toList();
    final cashBalances = Map<String, double>.from(
      canonical['cashBalances'] as Map,
    );
    final assetProfiles = {
      for (final value in canonical['assetProfiles'] as List<dynamic>? ?? [])
        (value as Map<String, dynamic>)['assetTicker'].toString().toUpperCase():
            AssetProfile.fromJson(value),
    };

    return _RepositoryState(
      assets: assets,
      assetProfiles: assetProfiles,
      holdings: const [],
      transactions: transactions,
      journalEntries: journalEntries,
      notes: (canonical['notes'] as List<dynamic>)
          .map((row) => Note.fromJson(row as Map<String, dynamic>))
          .toList(),
      marketIndicators: _state.marketIndicators,
      cashBalances: cashBalances,
      exchangeRates: _state.exchangeRates,
      marketPrices: _state.marketPrices,
      marketDayChanges: _state.marketDayChanges,
      lastRefresh: _state.lastRefresh,
      priceFreshness: _state.priceFreshness,
      exchangeRatesFreshness: _state.exchangeRatesFreshness,
      localStoreId: _state.localStoreId,
      createdAt: _state.createdAt,
      updatedAt: _state.updatedAt,
      revision: _state.revision,
    );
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
    );
  }

  Map<String, double> _latestPrices() {
    return {
      for (final holding in _state.holdings)
        holding.asset.ticker: holding.latestPrice,
      ..._state.marketPrices,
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

  Iterable<Asset> _quoteAssets(
    Set<MarketDataCategory> categories,
    PortfolioAccountingResult projection,
  ) sync* {
    final seen = <String>{};
    for (final holding in projection.holdings) {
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

  void _applyQuotes(_RepositoryState state, Map<String, MarketQuote> quotes) {
    if (quotes.isEmpty) return;

    for (final asset in state.assets.values) {
      final quote = _quoteFor(asset, quotes);
      if (quote == null) continue;
      state.marketPrices[asset.ticker] = quote.price;
      final dayChangePercent = _acceptedDailyChange(quote.dayChangePercent);
      if (dayChangePercent == null) {
        state.marketDayChanges.remove(asset.ticker);
      } else {
        state.marketDayChanges[asset.ticker] = dayChangePercent;
      }
    }

    for (var index = 0; index < state.holdings.length; index++) {
      final holding = state.holdings[index];
      final quote = _quoteFor(holding.asset, quotes);
      if (quote == null) continue;
      final dayChangePercent = _acceptedDailyChange(quote.dayChangePercent);
      state.holdings[index] = holding.copyWith(
        latestPrice: quote.price,
        dayChangePercent: dayChangePercent,
        clearDayChangePercent: dayChangePercent == null,
      );
    }
  }

  MarketQuote? _quoteFor(Asset asset, Map<String, MarketQuote> quotes) {
    final normalized = asset.ticker.toUpperCase();
    final quote =
        quotes[normalized] ?? quotes[upbitMarketForSymbol(normalized)];
    if (quote == null ||
        !quote.price.isFinite ||
        quote.price <= 0 ||
        quote.currency.toUpperCase() != asset.currency.toUpperCase()) {
      return null;
    }
    return quote;
  }

  int _updatedQuoteAssetCount(
    Iterable<Asset> assets,
    Map<String, MarketQuote> quotes,
  ) {
    var count = 0;
    for (final asset in assets) {
      if (_quoteFor(asset, quotes) != null) count += 1;
    }
    return count;
  }

  void _applyExchangeRates(
    _RepositoryState state,
    MarketDataSnapshot snapshot,
  ) {
    final rates = ExchangeRateHelper.normalize(
      baseCurrency: _baseCurrency,
      exchangeRates: {...state.exchangeRates, ...snapshot.exchangeRates},
    ).rates;
    state.exchangeRates
      ..clear()
      ..addAll(rates);
    final hasUsdRate =
        snapshot.exchangeRates['USD']?.isFinite == true &&
        (snapshot.exchangeRates['USD'] ?? 0) > 0;
    final freshness = snapshot.exchangeRatesFreshness;
    final previous = state.exchangeRatesFreshness;
    state.exchangeRatesFreshness = hasUsdRate
        ? freshness
        : DataFreshness(
            asOf: previous.asOf,
            fetchedAt: previous.fetchedAt,
            source: freshness.source ?? previous.source,
            status: DataFreshnessStatus.stale,
            message:
                freshness.message ??
                'USD/KRW refresh unavailable; using the previous exchange rate.',
          );
  }

  void _applyMarketIndicators(
    _RepositoryState state,
    Iterable<MarketIndicator> indicators,
  ) {
    final updates = {
      for (final indicator in indicators) indicator.id: indicator,
    };
    if (updates.isEmpty) return;
    final merged = {
      for (final indicator in state.marketIndicators) indicator.id: indicator,
      ...updates,
    };
    state.marketIndicators
      ..clear()
      ..addAll(merged.values);
  }

  bool _requiresUsdRate(PortfolioAccountingResult projection) {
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
    state.markPersisting();
    await DurableJsonFile.write(
      _storageFile,
      state.toJson(),
      checkpoint: writeCheckpoint,
    );
  }

  Future<T> _serializeOperation<T>(Future<T> Function() operation) =>
      _operations.run(operation);
}
