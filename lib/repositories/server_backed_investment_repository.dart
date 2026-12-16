import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../accounting/performance_history.dart';
import '../models/models.dart';
import '../services/broker_import.dart';
import '../services/market_data_service.dart';
import '../services/portfolio_server_client.dart';
import '../services/serial_operation_queue.dart';
import 'durable_json_file.dart';
import 'investment_repository.dart';
import 'ledger_backup.dart';
import 'ledger_codec.dart';
import 'local_json_investment_repository.dart';

class ServerBackedInvestmentRepository extends InvestmentRepository {
  ServerBackedInvestmentRepository._({
    required this._client,
    required this._cache,
    required this._metadataFile,
    required this._metadata,
    required this._serverAvailable,
    this.metadataWriteCheckpoint,
    required this.minimumServerRevision,
  });

  static const cacheFileName = 'server_cache_v1.json';
  static const metadataFileName = 'server_cache_metadata_v1.json';

  final PortfolioServerApi _client;
  final LocalJsonInvestmentRepository _cache;
  final File _metadataFile;
  _ServerCacheMetadata _metadata;
  bool _serverAvailable;
  bool _cacheDurabilityWarning = false;
  bool _brokerSyncInFlight = false;
  bool _closed = false;
  final JsonWriteCheckpoint? metadataWriteCheckpoint;
  final int minimumServerRevision;
  final _operations = SerialOperationQueue();

  static Future<ServerBackedInvestmentRepository> open({
    required PortfolioServerApi client,
    bool allowOffline = true,
    Directory? cacheDirectory,
    File? cacheFile,
    File? metadataFile,
    MarketDataService? marketDataService,
    JsonWriteCheckpoint? cacheWriteCheckpoint,
    JsonWriteCheckpoint? metadataWriteCheckpoint,
  }) async {
    final resolvedCacheFile =
        cacheFile ??
        (cacheDirectory != null
            ? File.fromUri(cacheDirectory.uri.resolve(cacheFileName))
            : await LocalJsonInvestmentRepository.defaultStorageFile(
                fileName: cacheFileName,
              ));
    var resolvedMetadataFile =
        metadataFile ??
        File.fromUri(resolvedCacheFile.uri.resolve(metadataFileName));
    var selectedCacheFile = resolvedCacheFile;
    if (cacheFile == null && metadataFile == null) {
      // Preserve existing cache and rollback evidence for its original URL.
      // Each other URL gets its own cache pair.
      final legacy = await DurableJsonFile.candidates(
        resolvedMetadataFile,
        _ServerCacheMetadata.fromJson,
      );
      final url = client.baseUrl.toString();
      if (legacy.isEmpty || legacy.first.value.serverUrl != url) {
        final key = sha256.convert(utf8.encode(url));
        final directory = resolvedCacheFile.uri.resolve('server_cache/$key/');
        selectedCacheFile = File.fromUri(directory.resolve(cacheFileName));
        resolvedMetadataFile = File.fromUri(
          directory.resolve(metadataFileName),
        );
      }
    }
    final recovery = await _recoverCachePair(
      selectedCacheFile,
      resolvedMetadataFile,
    );
    final savedMetadata = recovery.metadata;
    final guard = recovery.guard;
    PortfolioServerState? remote;
    PortfolioServerException? offlineError;
    try {
      remote = await client.fetchState();
      if (remote == null) {
        throw const PortfolioServerException(
          'The server portfolio has not been initialized. Run the one-time local-ledger upload first.',
          statusCode: HttpStatus.notFound,
        );
      }
      _verifyServerIdentity(guard, remote, client.baseUrl);
      _verifyRevisionIsCurrent(
        savedRevision: guard?.revision,
        remoteRevision: remote.revision,
      );
    } on PortfolioServerException catch (error) {
      if (!allowOffline || !error.canUseOfflineCache) rethrow;
      offlineError = error;
    }
    if (remote == null && savedMetadata == null) throw offlineError!;
    LocalJsonInvestmentRepository cache;
    try {
      cache = await LocalJsonInvestmentRepository.open(
        storageFile: selectedCacheFile,
        marketDataService: marketDataService,
        writeCheckpoint: cacheWriteCheckpoint,
      );
    } on FormatException {
      if (remote == null) rethrow;
      // A cache is replaceable. Validate the authoritative ledger in a separate
      // store before touching damaged originals, then preserve them on promotion.
      final staging = File(
        '${selectedCacheFile.path}.rehydrating.${DateTime.now().microsecondsSinceEpoch}',
      );
      final temporary = await LocalJsonInvestmentRepository.open(
        storageFile: staging,
      );
      try {
        await temporary.replaceLedgerDocument(remote.ledger);
        await DurableJsonFile.promote(selectedCacheFile, staging);
      } finally {
        temporary.close();
        for (final suffix in ['', '.previous', '.tmp']) {
          final artifact = File('${staging.path}$suffix');
          if (await artifact.exists()) await artifact.delete();
        }
      }
      cache = await LocalJsonInvestmentRepository.open(
        storageFile: selectedCacheFile,
        marketDataService: marketDataService,
        writeCheckpoint: cacheWriteCheckpoint,
      );
    }
    try {
      if (remote == null) {
        if (savedMetadata == null ||
            savedMetadata.serverUrl != client.baseUrl.toString() ||
            !savedMetadata.matchesLedger(cache.exportLedgerDocument())) {
          throw offlineError!;
        }
        return ServerBackedInvestmentRepository._(
          client: client,
          cache: cache,
          metadataFile: resolvedMetadataFile,
          metadata: savedMetadata,
          serverAvailable: false,
          metadataWriteCheckpoint: metadataWriteCheckpoint,
          minimumServerRevision: guard?.revision ?? savedMetadata.revision,
        );
      }
      await cache.replaceLedgerDocument(remote.ledger);
      final metadata = _ServerCacheMetadata.fromServer(
        client.baseUrl,
        remote,
        cachedLedger: cache.exportLedgerDocument(),
      );
      await metadata.write(
        resolvedMetadataFile,
        checkpoint: metadataWriteCheckpoint,
      );
      return ServerBackedInvestmentRepository._(
        client: client,
        cache: cache,
        metadataFile: resolvedMetadataFile,
        metadata: metadata,
        serverAvailable: true,
        metadataWriteCheckpoint: metadataWriteCheckpoint,
        minimumServerRevision: remote.revision,
      );
    } catch (_) {
      cache.close();
      rethrow;
    }
  }

  @override
  List<Asset> get allAssets => _cache.allAssets;

  @override
  Future<List<Asset>> searchMarketAssets(String query) =>
      _cache.searchMarketAssets(query);

  @override
  void close() {
    _closed = true;
    _cache.close();
    final client = _client;
    if (client is HttpPortfolioServerClient) client.close();
  }

  @override
  RepositoryStorageStatus get storageStatus {
    if (_serverAvailable) {
      return RepositoryStorageStatus(
        label: _cacheDurabilityWarning
            ? 'Server saved; cache needs refresh'
            : 'Server',
        isServerBacked: true,
      );
    }
    return const RepositoryStorageStatus(
      label: 'Offline server cache',
      isServerBacked: true,
      isReadOnlyCache: true,
    );
  }

  @override
  Future<PortfolioSnapshot> getSnapshot() => _cache.getSnapshot();

  @override
  Future<List<MarketIndicator>> getMarketIndicators() {
    return _cache.getMarketIndicators();
  }

  @override
  Future<List<TransactionRecord>> getTransactions() {
    return _cache.getTransactions();
  }

  @override
  Future<AssetProfile?> getAssetProfile(String assetTicker) {
    return _cache.getAssetProfile(assetTicker);
  }

  @override
  Future<List<TradeJournalEntry>> getEntries() => _cache.getEntries();

  @override
  Future<PortfolioSnapshot> refresh() {
    return _serializeOperation(() async {
      await _refreshServerState();
      return _cache.refresh();
    });
  }

  @override
  Future<bool> reconnect() => _serializeOperation(
    () async => _serverAvailable || await _refreshServerState(),
  );

  Future<bool> _refreshServerState() async {
    try {
      final remote = await _client.fetchState();
      if (remote == null) {
        throw const PortfolioServerException(
          'The server portfolio is no longer available.',
          statusCode: HttpStatus.notFound,
        );
      }
      await _applyRemoteState(remote, minimumRevision: _metadata.revision);
      return true;
    } on PortfolioServerException catch (error) {
      if (!error.canUseOfflineCache) rethrow;
      _serverAvailable = false;
      return false;
    }
  }

  @override
  Future<PortfolioSnapshot> refreshMarketData({
    Set<MarketDataCategory> categories = allMarketDataCategories,
  }) {
    return _serializeOperation(
      () => _cache.refreshMarketData(categories: categories),
    );
  }

  @override
  Future<PerformanceHistory?> getPerformanceHistory(
    PortfolioSnapshot live, {
    required DateTime now,
    bool retry = false,
  }) async {
    if (!_serverAvailable) return null;
    final history = await _cache.getPerformanceHistory(
      live,
      now: now,
      retry: retry,
    );
    return _serverAvailable ? history : null;
  }

  @override
  Future<MarketMap?> fetchMarketMap(String market) async {
    if (!_serverAvailable) return null;
    final map = await _cache.fetchMarketMap(market);
    return _serverAvailable ? map : null;
  }

  @override
  Future<AssetPriceHistory> fetchAssetPriceHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) {
    if (!_serverAvailable) {
      return Future.value(
        AssetPriceHistory.unavailable(
          asset: asset,
          range: range,
          source: 'offline-cache',
          message: 'Connect to the portfolio server to load price history.',
        ),
      );
    }
    return _cache.fetchAssetPriceHistory(
      asset,
      range: range,
      interval: interval,
    );
  }

  @override
  Future<AssetPriceHistory> fetchIndicatorHistory(
    MarketIndicator indicator, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
  }) async {
    if (!_serverAvailable) {
      return AssetPriceHistory.unavailable(
        asset: indicator.historyAsset,
        range: range,
        source: 'offline-cache',
        message: 'Connect to the portfolio server to load price history.',
      );
    }
    return _cache.fetchIndicatorHistory(indicator, range: range);
  }

  @override
  Future<void> addTransaction(TransactionRecord transaction) {
    return _serializeOperation(() async {
      final candidate = _cache.buildLedgerWithTransaction(transaction);
      await _replaceRemoteState(
        candidate,
        collectionName: 'transactions',
        recordId: transaction.id,
      );
    });
  }

  @override
  Future<BrokerSyncOutcome?> syncBrokers() async {
    if (_closed || !_serverAvailable || _brokerSyncInFlight) return null;
    _brokerSyncInFlight = true;
    try {
      final existing = await _cache.getTransactions();
      if (_closed ||
          !_serverAvailable ||
          !existing.any((transaction) => transaction.broker != null)) {
        return null;
      }
      final client = _client;
      if (client is! PortfolioServerBrokerApi) {
        throw const BrokerImportException('Broker sync is unavailable.');
      }
      final histories = await (client as PortfolioServerBrokerApi)
          .fetchBrokerRecords();
      return await _serializeOperation(() => _mergeBrokerHistory(histories));
    } finally {
      _brokerSyncInFlight = false;
    }
  }

  Future<BrokerSyncOutcome?> _mergeBrokerHistory(
    Map<Broker, BrokerHistory> histories,
  ) async {
    if (_closed || !_serverAvailable) return null;
    final current = _cache.exportLedgerDocument();
    final existing = [
      for (final row
          in (current['transactions'] as List).cast<Map<String, dynamic>>())
        TransactionRecord.fromJson(row),
    ];
    final existingBrokers = existing
        .map((transaction) => transaction.broker)
        .whereType<Broker>()
        .toSet();
    if (existingBrokers.isEmpty) return null;
    for (final broker in existingBrokers.difference(histories.keys.toSet())) {
      throw BrokerImportException(
        'Broker history unavailable for ${broker.label}.',
      );
    }
    final catalog = _cache.allAssets;
    final imported = BrokerImport(
      records: histories[Broker.toss]?.records ?? const [],
      kisRecords: histories[Broker.kis]?.records ?? const [],
      catalog: catalog,
      tradeDatesAvailable: histories[Broker.toss]?.tradeDatesAvailable ?? true,
    );
    final transactions = imported.mergeWith(existing);
    final referencedTickers = {
      for (final asset in catalog) asset.ticker,
      for (final transaction in transactions) ...[
        transaction.asset.ticker,
        if (transaction.linkedAsset case final linked?) linked.ticker,
      ],
    };
    final assets =
        imported.assets
            .where((asset) => referencedTickers.contains(asset.ticker))
            .toList()
          ..sort((a, b) => a.ticker.compareTo(b.ticker));
    final candidate = <String, dynamic>{
      ...current,
      'assets': [for (final asset in assets) asset.toJson()],
      'transactions': [
        for (final transaction in transactions) transaction.toJson(),
      ],
    };
    final Map<String, dynamic> validated;
    try {
      validated = LedgerBackup.validateLedger(candidate);
    } on LedgerTransactionFormatException catch (error) {
      throw _brokerValidationError(
        transactions,
        error.transactionId,
        error.message,
      );
    } on PortfolioAccountingException catch (error) {
      throw _brokerValidationError(
        transactions,
        error.transactionId,
        error.message,
      );
    }

    final changed =
        _brokerLedgerComparison(validated) != _brokerLedgerComparison(current);
    if (changed) {
      await _replaceRemoteState(
        validated,
        collectionName: 'broker-import',
        recordId: ledgerSha256(validated),
      );
    }
    final snapshot = await _cache.getSnapshot();
    final holdingsMismatches = compareBrokerHoldings(
      snapshot.holdings,
      histories.values.expand((history) => history.holdings),
    );
    return (
      changed: changed,
      holdingsMismatches: holdingsMismatches,
      unpairedExchanges: imported.unpairedExchanges,
      tradeDateIssues: imported.tradeDateIssues,
    );
  }

  static String _brokerLedgerComparison(Map<String, dynamic> ledger) {
    // Only the relative order of broker buys at the same timestamp
    // affects replay. Historical manual edits may be appended out of order.
    final transactions = <String, Map<String, dynamic>>{};
    final brokerBuysByDate = <String, List<String>>{};
    for (final row
        in (ledger['transactions'] as List).cast<Map<String, dynamic>>()) {
      final id = row['id'] as String;
      transactions[id] = row;
      if (row['type'] == TransactionType.buy.name &&
          Broker.fromTransactionId(id) != null) {
        (brokerBuysByDate[row['date'] as String] ??= []).add(id);
      }
    }
    return canonicalJson({
      ...ledger,
      'transactions': transactions,
      'brokerBuysByDate': brokerBuysByDate,
    });
  }

  static BrokerImportException _brokerValidationError(
    List<TransactionRecord> transactions,
    String? id,
    String message,
  ) {
    for (final transaction in transactions) {
      if (transaction.id == id) {
        final detail = message.replaceFirst('Transaction $id ', '');
        return BrokerImportException.transaction(
          transaction.date,
          transaction.asset.ticker,
          detail,
        );
      }
    }
    return BrokerImportException(message);
  }

  @override
  Future<void> saveEntry(TradeJournalEntry entry) {
    return _serializeOperation(() async {
      final candidate = _cache.buildLedgerWithEntry(entry);
      await _replaceRemoteState(
        candidate,
        collectionName: 'journalEntries',
        recordId: entry.id,
      );
    });
  }

  @override
  Future<List<Note>> getNotes() => _cache.getNotes();

  @override
  Future<void> saveNote(Note note, {Iterable<Asset> linkedAssets = const []}) =>
      _serializeOperation(
        () => _replaceRemoteState(
          LedgerCodec.decode(
            _cache.buildLedgerWithNote(note, linkedAssets: linkedAssets),
          ),
          collectionName: 'notes',
          recordId: note.id,
        ),
      );

  @override
  Future<void> deleteNote(String id) => _serializeOperation(
    () => _replaceRemoteState(
      _cache.buildLedgerWithoutNote(id),
      collectionName: 'notes',
      recordId: id,
    ),
  );

  @override
  Future<AssetProfile> saveAssetProfile({
    required String assetTicker,
    required String? nameOverride,
    required String? sectorOverride,
    required String memo,
  }) {
    return _serializeOperation(() async {
      final candidate = _cache.buildLedgerWithProfileEdits(
        assetTicker: assetTicker,
        nameOverride: nameOverride,
        sectorOverride: sectorOverride,
        memo: memo,
      );
      final records = candidate['assetProfiles'] as List<dynamic>;
      final profileJson = records.cast<Map<String, dynamic>>().firstWhere(
        (item) => item['assetTicker'] == assetTicker,
      );
      await _replaceRemoteState(
        candidate,
        collectionName: 'assetProfiles',
        recordId: profileJson['id'] as String,
      );
      final profile = await _cache.getAssetProfile(assetTicker);
      if (profile == null) {
        throw StateError('The saved asset profile is missing from the cache.');
      }
      return profile;
    });
  }

  Future<void> _replaceRemoteState(
    Map<String, dynamic> candidate, {
    required String collectionName,
    required String recordId,
  }) async {
    if (!_serverAvailable) {
      throw const PortfolioServerTransportException(
        'The portfolio server is offline. Refresh the connection before writing.',
      );
    }
    final expectedRevision = _metadata.revision;
    final idempotencyKey = _idempotencyKey(
      collectionName,
      recordId,
      expectedRevision,
    );
    try {
      final remote = await _client.replaceState(
        expectedRevision: expectedRevision,
        ledger: candidate,
        idempotencyKey: idempotencyKey,
      );
      await _applyRemoteState(remote, minimumRevision: expectedRevision + 1);
    } on PortfolioServerConflictException {
      await _reloadAfterConflict();
      rethrow;
    } on PortfolioServerTransportException {
      if (await _reconcileUncertainWrite(
        candidate: candidate,
        collectionName: collectionName,
        recordId: recordId,
        expectedRevision: expectedRevision,
      )) {
        return;
      }
      _serverAvailable = false;
      rethrow;
    } on PortfolioServerException {
      _serverAvailable = false;
      rethrow;
    }
  }

  Future<void> _reloadAfterConflict() async {
    final remote = await _client.fetchState();
    if (remote == null) return;
    await _applyRemoteState(remote, minimumRevision: _metadata.revision);
  }

  Future<bool> _reconcileUncertainWrite({
    required Map<String, dynamic> candidate,
    required String collectionName,
    required String recordId,
    required int expectedRevision,
  }) async {
    try {
      final remote = await _client.fetchState();
      if (remote == null || remote.revision <= expectedRevision) return false;
      if (collectionName == 'broker-import') {
        if (ledgerSha256(candidate) !=
            ledgerSha256(LedgerCodec.decode(remote.ledger))) {
          return false;
        }
        await _applyRemoteState(remote, minimumRevision: expectedRevision + 1);
        return true;
      }
      final expectedRecord = _recordById(candidate, collectionName, recordId);
      final remoteLedger = collectionName == 'notes'
          ? LedgerCodec.decode(remote.ledger)
          : remote.ledger;
      final remoteRecord = _recordById(remoteLedger, collectionName, recordId);
      if ((expectedRecord == null && collectionName != 'notes') ||
          canonicalJson(expectedRecord) != canonicalJson(remoteRecord)) {
        return false;
      }
      if (collectionName == 'notes') {
        final cachedTickers = {for (final asset in allAssets) asset.ticker};
        final remoteAssets = {
          for (final asset
              in (remoteLedger['assets'] as List).cast<Map<String, dynamic>>())
            asset['ticker']: asset,
        };
        for (final asset
            in (candidate['assets'] as List).cast<Map<String, dynamic>>()) {
          final ticker = asset['ticker'];
          if (!cachedTickers.contains(ticker) &&
              canonicalJson(asset) != canonicalJson(remoteAssets[ticker])) {
            return false;
          }
        }
      }
      await _applyRemoteState(remote, minimumRevision: expectedRevision + 1);
      return true;
    } on PortfolioServerException {
      return false;
    } on FormatException {
      return false;
    }
  }

  Future<void> _applyRemoteState(
    PortfolioServerState remote, {
    required int minimumRevision,
  }) async {
    _verifyServerIdentity(_metadata, remote, _client.baseUrl);
    if (remote.revision < minimumRevision ||
        remote.revision < minimumServerRevision) {
      throw const PortfolioServerException(
        'The server returned an out-of-order portfolio revision.',
      );
    }
    try {
      await _cache.replaceLedgerDocument(remote.ledger);
    } on IOException {
      _serverAvailable = false;
      rethrow;
    }
    final metadata = _ServerCacheMetadata.fromServer(
      _client.baseUrl,
      remote,
      cachedLedger: _cache.exportLedgerDocument(),
    );
    // A validated server response establishes a committed revision even if
    // offline metadata cannot be persisted. Never retry with the older revision.
    _metadata = metadata;
    _serverAvailable = true;
    try {
      await metadata.write(_metadataFile, checkpoint: metadataWriteCheckpoint);
      _cacheDurabilityWarning = false;
    } on IOException {
      _cacheDurabilityWarning = true;
    }
  }

  Future<T> _serializeOperation<T>(Future<T> Function() operation) =>
      _operations.run(operation);

  static Future<({_ServerCacheMetadata? metadata, _ServerCacheMetadata? guard})>
  _recoverCachePair(File cacheFile, File metadataFile) async {
    final metadata = await DurableJsonFile.candidates(
      metadataFile,
      _ServerCacheMetadata.fromJson,
    );
    final caches = await DurableJsonFile.candidates(
      cacheFile,
      LocalJsonInvestmentRepository.canonicalLedgerFromStorageDocument,
    );
    if (metadata.isEmpty) return (metadata: null, guard: null);
    final identity = metadata.first.value;
    final orderedMetadata =
        metadata.where((entry) => entry.value.sameIdentity(identity)).toList()
          ..sort((a, b) => b.value.revision.compareTo(a.value.revision));
    final guard = orderedMetadata.first.value;
    for (final entry in orderedMetadata) {
      for (final cache in caches) {
        if (!entry.value.matchesLedger(cache.value)) continue;
        await DurableJsonFile.promote(cacheFile, cache.file);
        // Never erase newer revision evidence while selecting an older offline
        // pair. Its metadata remains in place for the next online rollback check.
        if (entry.value.revision >= guard.revision) {
          await DurableJsonFile.promote(metadataFile, entry.file);
        }
        return (metadata: entry.value, guard: guard);
      }
    }
    return (metadata: null, guard: guard);
  }

  static void _verifyServerIdentity(
    _ServerCacheMetadata? metadata,
    PortfolioServerState state,
    Uri baseUrl,
  ) {
    if (metadata == null) return;
    if (metadata.serverUrl != baseUrl.toString() ||
        metadata.serverId != state.serverId ||
        metadata.portfolioId != state.portfolioId) {
      throw const PortfolioServerException(
        'The server identity does not match this local cache.',
      );
    }
  }

  static void _verifyRevisionIsCurrent({
    required int? savedRevision,
    required int remoteRevision,
  }) {
    if (savedRevision != null && remoteRevision < savedRevision) {
      throw const PortfolioServerException(
        'The server revision is older than this device cache.',
      );
    }
  }

  static Map<String, dynamic>? _recordById(
    Map<String, dynamic> ledger,
    String collectionName,
    String recordId,
  ) {
    final collection = ledger[collectionName];
    if (collection is! List<dynamic>) return null;
    for (final item in collection) {
      if (item is Map<String, dynamic> && item['id'] == recordId) return item;
    }
    return null;
  }

  static String _idempotencyKey(
    String kind,
    String recordId,
    int expectedRevision,
  ) {
    final idBytes = utf8.encode(recordId);
    final encodedId = kind == 'notes'
        ? sha256.convert(idBytes).toString()
        : base64Url.encode(idBytes);
    final key = '$kind-r$expectedRevision-$encodedId';
    if (key.length > 200) {
      throw ArgumentError.value(
        recordId,
        'recordId',
        'The record ID is too long for a safe server request.',
      );
    }
    return key;
  }
}

class _ServerCacheMetadata {
  const _ServerCacheMetadata({
    required this.serverUrl,
    required this.serverId,
    required this.portfolioId,
    required this.revision,
    required this.updatedAt,
    required this.ledgerDigest,
  });

  factory _ServerCacheMetadata.fromServer(
    Uri baseUrl,
    PortfolioServerState state, {
    required Map<String, dynamic> cachedLedger,
  }) {
    return _ServerCacheMetadata(
      serverUrl: baseUrl.toString(),
      serverId: state.serverId,
      portfolioId: state.portfolioId,
      revision: state.revision,
      updatedAt: state.updatedAt,
      ledgerDigest: ledgerSha256(cachedLedger),
    );
  }

  final String serverUrl;
  final String serverId;
  final String portfolioId;
  final int revision;
  final DateTime updatedAt;
  final String ledgerDigest;

  factory _ServerCacheMetadata.fromJson(Map<String, dynamic> json) {
    final updatedAt = DateTime.tryParse(json['updatedAt']?.toString() ?? '');
    final revision = json['revision'];
    if ([
          'serverUrl',
          'serverId',
          'portfolioId',
          'ledgerDigest',
        ].any((key) => json[key] is! String || (json[key] as String).isEmpty) ||
        revision is! int ||
        revision < 1 ||
        updatedAt == null) {
      throw const FormatException('Malformed server cache metadata.');
    }
    return _ServerCacheMetadata(
      serverUrl: json['serverUrl'] as String,
      serverId: json['serverId'] as String,
      portfolioId: json['portfolioId'] as String,
      revision: revision,
      updatedAt: updatedAt.toUtc(),
      ledgerDigest: json['ledgerDigest'] as String,
    );
  }

  bool sameIdentity(_ServerCacheMetadata other) =>
      serverUrl == other.serverUrl &&
      serverId == other.serverId &&
      portfolioId == other.portfolioId;

  bool matchesLedger(Map<String, dynamic> ledger) {
    if (ledgerDigest == ledgerSha256(ledger)) return true;
    // Old metadata hashed the same empty-notes cache as a version 2 ledger.
    if (ledger['notes'] case final List<dynamic> notes when notes.isEmpty) {
      final legacy = Map<String, dynamic>.of(ledger)
        ..['ledgerSchemaVersion'] = 2
        ..remove('notes');
      return ledgerDigest == ledgerSha256(legacy);
    }
    return false;
  }

  Future<void> write(File file, {JsonWriteCheckpoint? checkpoint}) =>
      DurableJsonFile.write(file, {
        'serverUrl': serverUrl,
        'serverId': serverId,
        'portfolioId': portfolioId,
        'revision': revision,
        'updatedAt': updatedAt.toIso8601String(),
        'ledgerDigest': ledgerDigest,
      }, checkpoint: checkpoint);
}
