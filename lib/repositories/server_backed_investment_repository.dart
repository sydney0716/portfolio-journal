import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/models.dart';
import '../services/market_data_service.dart';
import '../services/portfolio_server_client.dart';
import 'investment_repository.dart';
import 'local_json_investment_repository.dart';

class ServerBackedInvestmentRepository
    implements
        InvestmentRepository,
        MarketDataRefreshRepository,
        AssetPriceHistoryRepository,
        RepositoryStorageStatusProvider {
  ServerBackedInvestmentRepository._({
    required this._client,
    required this._cache,
    required this._metadataFile,
    required this._metadata,
    required this._serverAvailable,
  });

  static const cacheFileName = 'server_cache_v1.json';
  static const metadataFileName = 'server_cache_metadata_v1.json';

  final PortfolioServerApi _client;
  final LocalJsonInvestmentRepository _cache;
  final File _metadataFile;
  _ServerCacheMetadata _metadata;
  bool _serverAvailable;
  Future<void> _operationTail = Future.value();

  static Future<ServerBackedInvestmentRepository> open({
    required PortfolioServerApi client,
    File? cacheFile,
    File? metadataFile,
    MarketDataService? marketDataService,
  }) async {
    final resolvedCacheFile =
        cacheFile ??
        await LocalJsonInvestmentRepository.defaultStorageFile(
          fileName: cacheFileName,
        );
    final resolvedMetadataFile =
        metadataFile ??
        File(
          '${resolvedCacheFile.parent.path}'
          '${Platform.pathSeparator}$metadataFileName',
        );
    final cacheExisted = await resolvedCacheFile.exists();
    final savedMetadata = await _ServerCacheMetadata.read(resolvedMetadataFile);
    final cache = await LocalJsonInvestmentRepository.open(
      storageFile: resolvedCacheFile,
      marketDataService: marketDataService,
    );
    final cacheMatchesServer =
        cacheExisted &&
        savedMetadata != null &&
        savedMetadata.serverUrl == client.baseUrl.toString() &&
        savedMetadata.ledgerDigest ==
            _ledgerDigest(cache.exportLedgerDocument());

    try {
      final remote = await client.fetchState();
      if (remote == null) {
        throw const PortfolioServerException(
          'The server portfolio has not been initialized. '
          'Run the one-time local-ledger upload first.',
          statusCode: HttpStatus.notFound,
        );
      }
      _verifyServerIdentity(savedMetadata, remote, client.baseUrl);
      _verifyRevisionIsCurrent(
        savedRevision: savedMetadata?.revision,
        remoteRevision: remote.revision,
      );
      await cache.replaceLedgerDocument(remote.ledger);
      final metadata = _ServerCacheMetadata.fromServer(
        client.baseUrl,
        remote,
        cachedLedger: cache.exportLedgerDocument(),
      );
      await metadata.write(resolvedMetadataFile);
      return ServerBackedInvestmentRepository._(
        client: client,
        cache: cache,
        metadataFile: resolvedMetadataFile,
        metadata: metadata,
        serverAvailable: true,
      );
    } on PortfolioServerException catch (error) {
      if (!cacheMatchesServer || !_canUseOfflineCache(error)) rethrow;
      return ServerBackedInvestmentRepository._(
        client: client,
        cache: cache,
        metadataFile: resolvedMetadataFile,
        metadata: savedMetadata,
        serverAvailable: false,
      );
    }
  }

  @override
  List<Asset> get allAssets => _cache.allAssets;

  @override
  RepositoryStorageStatus get storageStatus {
    if (_serverAvailable) {
      return const RepositoryStorageStatus(
        label: 'Server + local cache',
        detail: 'The server ledger is the source of truth.',
        isServerBacked: true,
      );
    }
    return const RepositoryStorageStatus(
      label: 'Offline server cache',
      detail:
          'Saved server data is readable; new ledger writes need the server.',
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
      try {
        final remote = await _client.fetchState();
        if (remote == null) {
          throw const PortfolioServerException(
            'The server portfolio is no longer available.',
            statusCode: HttpStatus.notFound,
          );
        }
        await _applyRemoteState(remote, minimumRevision: _metadata.revision);
      } on PortfolioServerException catch (error) {
        if (!_canUseOfflineCache(error)) rethrow;
        _serverAvailable = false;
      }
      return _cache.refresh();
    });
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
      final expectedRecord = _recordById(candidate, collectionName, recordId);
      final remoteRecord = _recordById(remote.ledger, collectionName, recordId);
      if (expectedRecord == null ||
          remoteRecord == null ||
          jsonEncode(expectedRecord) != jsonEncode(remoteRecord)) {
        return false;
      }
      await _applyRemoteState(remote, minimumRevision: expectedRevision + 1);
      return true;
    } on PortfolioServerException {
      return false;
    }
  }

  Future<void> _applyRemoteState(
    PortfolioServerState remote, {
    required int minimumRevision,
  }) async {
    _verifyServerIdentity(_metadata, remote, _client.baseUrl);
    if (remote.revision < minimumRevision) {
      throw const PortfolioServerException(
        'The server returned an out-of-order portfolio revision.',
      );
    }
    await _cache.replaceLedgerDocument(remote.ledger);
    final metadata = _ServerCacheMetadata.fromServer(
      _client.baseUrl,
      remote,
      cachedLedger: _cache.exportLedgerDocument(),
    );
    await metadata.write(_metadataFile);
    _metadata = metadata;
    _serverAvailable = true;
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

  static bool _canUseOfflineCache(PortfolioServerException error) {
    return error is PortfolioServerTransportException ||
        (error.statusCode ?? 0) >= 500;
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
    final encodedId = base64Url.encode(utf8.encode(recordId));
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
      ledgerDigest: _ledgerDigest(cachedLedger),
    );
  }

  final String serverUrl;
  final String serverId;
  final String portfolioId;
  final int revision;
  final DateTime updatedAt;
  final String ledgerDigest;

  static Future<_ServerCacheMetadata?> read(File file) async {
    if (!await file.exists()) return null;
    try {
      final json =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final updatedAt = DateTime.tryParse(json['updatedAt']?.toString() ?? '');
      final revision = json['revision'];
      if (json['serverUrl'] is! String ||
          json['serverId'] is! String ||
          json['portfolioId'] is! String ||
          json['ledgerDigest'] is! String ||
          revision is! int ||
          revision < 1 ||
          updatedAt == null) {
        return null;
      }
      return _ServerCacheMetadata(
        serverUrl: json['serverUrl'] as String,
        serverId: json['serverId'] as String,
        portfolioId: json['portfolioId'] as String,
        revision: revision,
        updatedAt: updatedAt.toUtc(),
        ledgerDigest: json['ledgerDigest'] as String,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<void> write(File file) async {
    await file.parent.create(recursive: true);
    final temporaryFile = File('${file.path}.tmp');
    await temporaryFile.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert({'serverUrl': serverUrl, 'serverId': serverId, 'portfolioId': portfolioId, 'revision': revision, 'updatedAt': updatedAt.toIso8601String(), 'ledgerDigest': ledgerDigest})}\n',
      flush: true,
    );
    if (await file.exists()) {
      final previousFile = File('${file.path}.previous');
      if (await previousFile.exists()) await previousFile.delete();
      await file.copy(previousFile.path);
      try {
        await temporaryFile.rename(file.path);
        return;
      } on FileSystemException {
        await file.delete();
      }
    }
    await temporaryFile.rename(file.path);
  }
}

String _ledgerDigest(Map<String, dynamic> ledger) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(jsonEncode(ledger))) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}
