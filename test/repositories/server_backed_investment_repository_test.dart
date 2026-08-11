import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/local_json_investment_repository.dart';
import 'package:portfolio_journal/repositories/server_backed_investment_repository.dart';
import 'package:portfolio_journal/services/market_data_service.dart';
import 'package:portfolio_journal/services/portfolio_server_client.dart';

void main() {
  late Directory directory;
  late File sourceFile;
  late File cacheFile;
  late File metadataFile;
  late Map<String, dynamic> initialLedger;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'server_repository_test_',
    );
    sourceFile = File('${directory.path}/source.json');
    cacheFile = File('${directory.path}/server-cache.json');
    metadataFile = File('${directory.path}/server-cache-metadata.json');
    final source = await LocalJsonInvestmentRepository.open(
      storageFile: sourceFile,
      marketDataService: _NoMarketDataService(),
    );
    await source.addTransaction(_buy(id: 'remote-buy'));
    initialLedger = source.exportLedgerDocument();
  });

  tearDown(() async {
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  });

  test('hydrates a separate local cache from the server', () async {
    final api = _FakePortfolioServerApi(initialLedger);

    final repository = await ServerBackedInvestmentRepository.open(
      client: api,
      cacheFile: cacheFile,
      metadataFile: metadataFile,
      marketDataService: _NoMarketDataService(),
    );

    expect((await repository.getTransactions()).single.id, 'remote-buy');
    expect(repository.storageStatus.label, 'Server + local cache');
    expect(await cacheFile.exists(), isTrue);
    expect(await metadataFile.exists(), isTrue);
  });

  test(
    'automatic market refresh does not synchronize the server ledger',
    () async {
      final api = _FakePortfolioServerApi(initialLedger);
      final repository = await ServerBackedInvestmentRepository.open(
        client: api,
        cacheFile: cacheFile,
        metadataFile: metadataFile,
        marketDataService: _NoMarketDataService(),
      );
      expect(api.fetchCount, 1);

      await repository.refreshMarketData(
        categories: const {MarketDataCategory.crypto},
      );

      expect(api.fetchCount, 1);
    },
  );

  test('remote failure leaves the synchronized cache unchanged', () async {
    final api = _FakePortfolioServerApi(initialLedger);
    final repository = await ServerBackedInvestmentRepository.open(
      client: api,
      cacheFile: cacheFile,
      metadataFile: metadataFile,
      marketDataService: _NoMarketDataService(),
    );
    api.writeError = const PortfolioServerException('Server rejected write.');

    await expectLater(
      repository.addTransaction(_buy(id: 'rejected-buy')),
      throwsA(isA<PortfolioServerException>()),
    );

    expect((await repository.getTransactions()).map((item) => item.id), [
      'remote-buy',
    ]);
    expect(repository.storageStatus.isReadOnlyCache, isTrue);
  });

  test(
    'uses a matching cache for offline reads but not offline writes',
    () async {
      final onlineApi = _FakePortfolioServerApi(initialLedger);
      await ServerBackedInvestmentRepository.open(
        client: onlineApi,
        cacheFile: cacheFile,
        metadataFile: metadataFile,
        marketDataService: _NoMarketDataService(),
      );
      final offlineApi = _FakePortfolioServerApi(initialLedger)
        ..fetchError = const PortfolioServerTransportException('Offline.');

      final repository = await ServerBackedInvestmentRepository.open(
        client: offlineApi,
        cacheFile: cacheFile,
        metadataFile: metadataFile,
        marketDataService: _NoMarketDataService(),
      );

      expect((await repository.getTransactions()).single.id, 'remote-buy');
      expect(repository.storageStatus.isReadOnlyCache, isTrue);
      offlineApi.writeError = const PortfolioServerException('Offline.');
      await expectLater(
        repository.addTransaction(_buy(id: 'offline-buy')),
        throwsA(isA<PortfolioServerException>()),
      );
      expect(await repository.getTransactions(), hasLength(1));
    },
  );

  test('serializes successful writes and advances server revisions', () async {
    final api = _FakePortfolioServerApi(initialLedger);
    final repository = await ServerBackedInvestmentRepository.open(
      client: api,
      cacheFile: cacheFile,
      metadataFile: metadataFile,
      marketDataService: _NoMarketDataService(),
    );

    await Future.wait([
      repository.addTransaction(_buy(id: 'second-buy')),
      repository.addTransaction(_buy(id: 'third-buy')),
    ]);

    expect(await repository.getTransactions(), hasLength(3));
    expect(api.state!.revision, 3);
    expect(api.expectedRevisions, [1, 2]);
  });

  test('uses a new idempotency key for each journal revision', () async {
    final api = _FakePortfolioServerApi(initialLedger);
    final repository = await ServerBackedInvestmentRepository.open(
      client: api,
      cacheFile: cacheFile,
      metadataFile: metadataFile,
      marketDataService: _NoMarketDataService(),
    );

    await repository.saveEntry(_journal(memo: 'First note'));
    await repository.saveEntry(_journal(memo: 'Updated note'));

    expect(api.state!.revision, 3);
    expect(api.idempotencyKeys, hasLength(2));
    expect(api.idempotencyKeys[0], isNot(api.idempotencyKeys[1]));
    expect((await repository.getEntries()).single.memo, 'Updated note');
  });

  test(
    'saves asset profiles remote-first and preserves their identity',
    () async {
      final api = _FakePortfolioServerApi(initialLedger);
      final repository = await ServerBackedInvestmentRepository.open(
        client: api,
        cacheFile: cacheFile,
        metadataFile: metadataFile,
        marketDataService: _NoMarketDataService(),
      );

      final created = await repository.saveAssetProfile(
        assetTicker: _asset.ticker,
        nameOverride: 'Remote name',
        sectorOverride: 'Remote sector',
        memo: 'Server-backed note.',
      );
      final updated = await repository.saveAssetProfile(
        assetTicker: _asset.ticker,
        nameOverride: null,
        sectorOverride: null,
        memo: '',
      );

      expect(updated.id, created.id);
      expect(updated.createdAt, created.createdAt);
      expect(updated.revision, 2);
      expect(api.state!.revision, 3);
      expect(api.idempotencyKeys, everyElement(startsWith('assetProfiles-')));
      expect(
        (api.state!.ledger['assetProfiles'] as List<dynamic>).single,
        containsPair('revision', 2),
      );
    },
  );

  test(
    'rejected profile saves leave the synchronized cache unchanged',
    () async {
      final api = _FakePortfolioServerApi(initialLedger);
      final repository = await ServerBackedInvestmentRepository.open(
        client: api,
        cacheFile: cacheFile,
        metadataFile: metadataFile,
        marketDataService: _NoMarketDataService(),
      );
      api.writeError = const PortfolioServerException('Server rejected write.');

      await expectLater(
        repository.saveAssetProfile(
          assetTicker: _asset.ticker,
          nameOverride: 'Must not cache',
          sectorOverride: null,
          memo: '',
        ),
        throwsA(isA<PortfolioServerException>()),
      );

      expect(await repository.getAssetProfile(_asset.ticker), isNull);
    },
  );

  test('offline profile saves are rejected without a write attempt', () async {
    final onlineApi = _FakePortfolioServerApi(initialLedger);
    await ServerBackedInvestmentRepository.open(
      client: onlineApi,
      cacheFile: cacheFile,
      metadataFile: metadataFile,
      marketDataService: _NoMarketDataService(),
    );
    final offlineApi = _FakePortfolioServerApi(initialLedger)
      ..fetchError = const PortfolioServerTransportException('Offline.');
    final repository = await ServerBackedInvestmentRepository.open(
      client: offlineApi,
      cacheFile: cacheFile,
      metadataFile: metadataFile,
      marketDataService: _NoMarketDataService(),
    );

    await expectLater(
      repository.saveAssetProfile(
        assetTicker: _asset.ticker,
        nameOverride: 'Offline change',
        sectorOverride: null,
        memo: '',
      ),
      throwsA(isA<PortfolioServerTransportException>()),
    );

    expect(offlineApi.expectedRevisions, isEmpty);
    expect(await repository.getAssetProfile(_asset.ticker), isNull);
  });

  test('reconciles a timeout that happens after the server commits', () async {
    final api = _FakePortfolioServerApi(initialLedger)
      ..commitThenTransportError = true;
    final repository = await ServerBackedInvestmentRepository.open(
      client: api,
      cacheFile: cacheFile,
      metadataFile: metadataFile,
      marketDataService: _NoMarketDataService(),
    );

    await repository.addTransaction(_buy(id: 'committed-before-timeout'));

    expect(await repository.getTransactions(), hasLength(2));
    expect(repository.storageStatus.isReadOnlyCache, isFalse);
  });

  test('rejects a server revision older than the synchronized cache', () async {
    final firstApi = _FakePortfolioServerApi(initialLedger);
    final first = await ServerBackedInvestmentRepository.open(
      client: firstApi,
      cacheFile: cacheFile,
      metadataFile: metadataFile,
      marketDataService: _NoMarketDataService(),
    );
    await first.addTransaction(_buy(id: 'revision-two'));

    final restoredApi = _FakePortfolioServerApi(initialLedger);
    await expectLater(
      ServerBackedInvestmentRepository.open(
        client: restoredApi,
        cacheFile: cacheFile,
        metadataFile: metadataFile,
        marketDataService: _NoMarketDataService(),
      ),
      throwsA(isA<PortfolioServerException>()),
    );
  });
}

const _asset = Asset(
  ticker: 'PORT',
  name: 'Portfolio Asset',
  type: AssetType.stock,
  market: 'US',
  sector: 'Testing',
);

TransactionRecord _buy({required String id}) {
  return TransactionRecord(
    id: id,
    asset: _asset,
    type: TransactionType.buy,
    date: DateTime.utc(2025, 1, 1),
    quantity: 1,
    price: 100,
    fees: 0,
    tax: 0,
    memo: 'Test buy',
  );
}

TradeJournalEntry _journal({required String memo}) {
  return TradeJournalEntry(
    id: 'journal-remote-buy',
    transactionId: 'remote-buy',
    asset: _asset,
    side: TransactionType.buy,
    date: DateTime.utc(2025, 1, 1),
    memo: memo,
    investmentRationale: 'Test rationale',
    postTradeEvaluation: 'Test evaluation',
    tags: const ['test'],
  );
}

class _FakePortfolioServerApi implements PortfolioServerApi {
  _FakePortfolioServerApi(Map<String, dynamic> ledger)
    : state = PortfolioServerState(
        serverId: 'test-server',
        portfolioId: 'primary',
        revision: 1,
        updatedAt: DateTime.utc(2025, 1, 1),
        ledger: ledger,
      );

  @override
  final Uri baseUrl = Uri.parse('https://portfolio.example.test');
  PortfolioServerState? state;
  PortfolioServerException? fetchError;
  PortfolioServerException? writeError;
  bool commitThenTransportError = false;
  int fetchCount = 0;
  final List<int> expectedRevisions = [];
  final List<String> idempotencyKeys = [];

  @override
  Future<PortfolioServerState?> fetchState() async {
    fetchCount += 1;
    if (fetchError != null) throw fetchError!;
    return state;
  }

  @override
  Future<PortfolioServerState> replaceState({
    required int expectedRevision,
    required Map<String, dynamic> ledger,
    required String idempotencyKey,
  }) async {
    if (writeError != null) throw writeError!;
    expectedRevisions.add(expectedRevision);
    idempotencyKeys.add(idempotencyKey);
    final currentRevision = state?.revision ?? 0;
    if (currentRevision != expectedRevision) {
      throw PortfolioServerConflictException(currentRevision: currentRevision);
    }
    state = PortfolioServerState(
      serverId: 'test-server',
      portfolioId: 'primary',
      revision: currentRevision + 1,
      updatedAt: DateTime.utc(2025, 1, currentRevision + 1),
      ledger: ledger,
    );
    if (commitThenTransportError) {
      commitThenTransportError = false;
      throw const PortfolioServerTransportException(
        'Connection closed after commit.',
      );
    }
    return state!;
  }
}

class _NoMarketDataService implements MarketDataService {
  @override
  Future<Map<String, MarketQuote>> fetchQuotes(Iterable<String> symbols) async {
    return const {};
  }

  @override
  Future<MarketDataSnapshot> fetchSnapshot(
    Iterable<Asset> assets, {
    bool includeExchangeRates = true,
    bool includeIndices = false,
  }) async {
    return MarketDataSnapshot(
      quotes: const {},
      exchangeRates: const {},
      exchangeRatesFreshness: DataFreshness(
        asOf: DateTime.utc(2025),
        source: 'test',
      ),
    );
  }

  @override
  Future<AssetPriceHistory> fetchHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) async {
    return AssetPriceHistory.unavailable(
      asset: asset,
      range: range,
      source: 'test',
    );
  }
}
