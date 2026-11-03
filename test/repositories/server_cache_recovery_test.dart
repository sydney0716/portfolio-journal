import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/durable_json_file.dart';
import 'package:portfolio_journal/repositories/local_json_investment_repository.dart';
import 'package:portfolio_journal/repositories/server_backed_investment_repository.dart';
import 'package:portfolio_journal/services/portfolio_server_client.dart';

void main() {
  late Directory directory;
  late File cache;
  late File metadata;
  late _Api api;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('paired_cache_');
    cache = File('${directory.path}/cache.json');
    metadata = File('${directory.path}/metadata.json');
    final source = await LocalJsonInvestmentRepository.open(
      storageFile: File('${directory.path}/source.json'),
    );
    api = _Api(source.exportLedgerDocument());
    source.close();
  });
  tearDown(() => directory.delete(recursive: true));

  test('healthy server repairs completely damaged cache candidates', () async {
    final online = await ServerBackedInvestmentRepository.open(
      client: api,
      cacheFile: cache,
      metadataFile: metadata,
    );
    online.close();
    await cache.writeAsString('damaged');
    await File('${cache.path}.previous').writeAsBytes([255, 254]);
    final repaired = await ServerBackedInvestmentRepository.open(
      client: api,
      cacheFile: cache,
      metadataFile: metadata,
    );
    addTearDown(repaired.close);
    expect((await repaired.getSnapshot()).cashBalances['KRW'], 0);
    expect(await File('${cache.path}.rejected').readAsString(), 'damaged');
  });

  test(
    'recovering an older pair never lowers the server rollback guard',
    () async {
      final online = await ServerBackedInvestmentRepository.open(
        client: api,
        cacheFile: cache,
        metadataFile: metadata,
      );
      addTearDown(online.close);
      final previousLedger = await cache.readAsBytes();
      api.revision = 2;
      api.ledger = {
        ...api.ledger,
        'cashBalances': {'KRW': 10.0, 'USD': 0.0},
      };
      await online.refresh();
      // A market-cache refresh also writes the cache. Explicitly retain the
      // older complete pair to exercise loss of every revision-2 data copy.
      await File('${cache.path}.previous').writeAsBytes(previousLedger);
      await cache.writeAsString('damaged latest cache');
      api.offline = true;
      final offline = await ServerBackedInvestmentRepository.open(
        client: api,
        cacheFile: cache,
        metadataFile: metadata,
      );
      addTearDown(offline.close);
      expect((await offline.getSnapshot()).cashBalances['KRW'], 0);
      api.offline = false;
      api.revision = 1;
      await expectLater(
        offline.refresh(),
        throwsA(isA<PortfolioServerException>()),
      );
      await expectLater(
        ServerBackedInvestmentRepository.open(
          client: api,
          cacheFile: cache,
          metadataFile: metadata,
        ),
        throwsA(isA<PortfolioServerException>()),
      );
    },
  );

  test(
    'confirmed server PUT keeps its revision when metadata persistence fails',
    () async {
      var failMetadata = false;
      final online = await ServerBackedInvestmentRepository.open(
        client: api,
        cacheFile: cache,
        metadataFile: metadata,
        metadataWriteCheckpoint: (step) async {
          if (failMetadata && step == JsonWriteStep.beforeReplace) {
            throw const FileSystemException('metadata interrupted');
          }
        },
      );
      addTearDown(online.close);
      failMetadata = true;
      TransactionRecord deposit(String id) => TransactionRecord(
        id: id,
        asset: const Asset(
          ticker: 'KRW',
          name: 'Cash',
          type: AssetType.cash,
          market: 'CASH',
          sector: 'Cash',
          currency: 'KRW',
        ),
        type: TransactionType.deposit,
        date: DateTime.utc(2026),
        quantity: 1,
        price: 100,
        fees: 0,
        tax: 0,
        memo: '',
      );
      await online.addTransaction(deposit('one'));
      expect(online.storageStatus.label, 'Server saved; cache needs refresh');
      await online.addTransaction(deposit('two'));
      expect(api.expectedRevisions, [1, 2]);
      expect(await online.getTransactions(), hasLength(2));
      failMetadata = false;
      await online.refresh();
      expect(online.storageStatus.label, 'Server + local cache');
    },
  );

  test(
    'split cache/metadata write recovers the previous matched pair offline',
    () async {
      var fail = false;
      final online = await ServerBackedInvestmentRepository.open(
        client: api,
        cacheFile: cache,
        metadataFile: metadata,
        cacheWriteCheckpoint: (step) async {
          if (fail && step == JsonWriteStep.replaced) {
            throw const FileSystemException('interrupted before metadata');
          }
        },
      );
      addTearDown(online.close);
      api.ledger = {
        ...api.ledger,
        'cashBalances': {'KRW': 10.0, 'USD': 0.0},
      };
      api.revision = 2;
      fail = true;
      await expectLater(online.refresh(), throwsA(isA<FileSystemException>()));
      api.offline = true;
      final recovered = await ServerBackedInvestmentRepository.open(
        client: api,
        cacheFile: cache,
        metadataFile: metadata,
      );
      addTearDown(recovered.close);
      expect((await recovered.getSnapshot()).cashBalances['KRW'], 0);
      expect(recovered.storageStatus.isReadOnlyCache, isTrue);
    },
  );

  test('flushed new metadata and cache recover as a complete pair', () async {
    await expectLater(
      ServerBackedInvestmentRepository.open(
        client: api,
        cacheFile: cache,
        metadataFile: metadata,
        metadataWriteCheckpoint: (step) async {
          if (step == JsonWriteStep.beforeReplace) {
            throw const FileSystemException('interrupted metadata rename');
          }
        },
      ),
      throwsA(isA<FileSystemException>()),
    );
    api.offline = true;
    final recovered = await ServerBackedInvestmentRepository.open(
      client: api,
      cacheFile: cache,
      metadataFile: metadata,
    );
    addTearDown(recovered.close);
    expect(recovered.storageStatus.isReadOnlyCache, isTrue);
    expect(await metadata.exists(), isTrue);
  });

  test('unmatched cache is refused offline', () async {
    final online = await ServerBackedInvestmentRepository.open(
      client: api,
      cacheFile: cache,
      metadataFile: metadata,
    );
    online.close();
    final local = await LocalJsonInvestmentRepository.open(storageFile: cache);
    await local.replaceLedgerDocument({
      ...api.ledger,
      'cashBalances': {'KRW': 99.0},
    });
    local.close();
    // Remove the old matched recovery point to simulate unrelated cache data.
    await File('${cache.path}.previous').delete();
    api.offline = true;
    await expectLater(
      ServerBackedInvestmentRepository.open(
        client: api,
        cacheFile: cache,
        metadataFile: metadata,
      ),
      throwsA(isA<PortfolioServerTransportException>()),
    );
  });
}

class _Api implements PortfolioServerApi {
  _Api(this.ledger);
  Map<String, dynamic> ledger;
  int revision = 1;
  bool offline = false;
  final expectedRevisions = <int>[];

  @override
  Uri get baseUrl => Uri.parse('https://portfolio.test');

  @override
  Future<PortfolioServerState?> fetchState() async {
    if (offline) throw const PortfolioServerTransportException('Offline');
    return PortfolioServerState(
      serverId: 'test-server',
      portfolioId: 'primary',
      revision: revision,
      updatedAt: DateTime.utc(2026),
      ledger: ledger,
    );
  }

  @override
  Future<PortfolioServerState> replaceState({
    required int expectedRevision,
    required Map<String, dynamic> ledger,
    required String idempotencyKey,
  }) async {
    expectedRevisions.add(expectedRevision);
    if (expectedRevision != revision) {
      throw const PortfolioServerConflictException(currentRevision: 0);
    }
    this.ledger = ledger;
    revision++;
    return (await fetchState())!;
  }
}
