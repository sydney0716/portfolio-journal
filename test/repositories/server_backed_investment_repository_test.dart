import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/ledger_backup.dart';
import 'package:portfolio_journal/repositories/local_json_investment_repository.dart';
import 'package:portfolio_journal/repositories/server_backed_investment_repository.dart';
import 'package:portfolio_journal/services/broker_import.dart';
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

  group('broker sync', () {
    late _BrokerApi api;
    late ServerBackedInvestmentRepository repository;
    late Directory backups;

    setUp(() async {
      final ledger = {
        ...initialLedger,
        'cashBalances': {'KRW': 1000.0, 'USD': 250.0},
        'journalEntries': [_journal(memo: 'Keep this entry').toJson()],
        'assetProfiles': [
          AssetProfile.create(
            assetTicker: 'PORT',
            nameOverride: 'My portfolio asset',
            sectorOverride: null,
            memo: 'Keep this profile',
            now: DateTime.utc(2025),
          ).toJson(),
        ],
        'notes': [
          Note(
            id: 'keep-note',
            asset: _asset,
            date: DateTime.utc(2025),
            title: 'Keep this note',
            body: '',
            tags: [],
          ).toJson(),
        ],
      };
      api = _BrokerApi(ledger);
      backups = Directory('${directory.path}/backups');
      repository = await ServerBackedInvestmentRepository.open(
        client: api,
        cacheFile: cacheFile,
        metadataFile: metadataFile,
        marketDataService: _NoMarketDataService(),
      );
      addTearDown(repository.close);
    });

    test(
      'cancellation prompts once and writes neither ledger nor backup',
      () async {
        final prompts = <int>[];
        final original = api.state!.ledger;
        expect(
          await repository.syncBrokers(
            confirmReplacement: (count) async {
              prompts.add(count);
              return false;
            },
          ),
          isNull,
        );
        expect(prompts, [1]);
        expect(await backups.exists(), isFalse);
        expect(api.expectedRevisions, isEmpty);
        expect(api.state!.ledger, original);
      },
    );

    test(
      'first backup precedes the write and repeat sync preserves manual records',
      () async {
        final original = api.state!.ledger;
        final prompts = <int>[];
        api.beforeReplace = () async {
          final backup = await backups.list().single;
          expect(
            LedgerBackup.decode(
              jsonDecode(await (backup as File).readAsString())
                  as Map<String, dynamic>,
            ),
            original,
          );
        };

        final first = await repository.syncBrokers(
          confirmReplacement: (count) async {
            prompts.add(count);
            return true;
          },
        );
        expect(prompts, [1]);
        expect(first!.imported, 1);
        expect(first.skippedCount, 2);
        expect(api.state!.ledger['cashBalances'], {'KRW': 0, 'USD': 0});
        expect(first.holdingsMismatches.single, (
          ticker: 'PORT',
          ledgerQuantity: 2.0,
          brokerQuantity: 3.0,
        ));

        final importedId = (await repository.getTransactions()).single.id;
        expect(importedId, startsWith('toss:'));
        final entry = (await repository.getEntries()).single;
        expect(entry.transactionId, isNull);
        expect(entry.memo, 'Keep this entry');
        for (final key in ['assetProfiles', 'notes']) {
          expect(api.state!.ledger[key], original[key]);
        }
        expect(
          api.state!.ledger['assets'],
          containsAll(original['assets'] as List),
        );
        await repository.addTransaction(_buy(id: 'manual-buy'));
        api.commitThenTransportError = true;
        final second = await repository.syncBrokers(
          confirmReplacement: (_) async {
            fail('Later sync must not prompt.');
          },
        );
        expect(second!.imported, 1);
        expect((await repository.getTransactions()).map((tx) => tx.id), [
          importedId,
          'manual-buy',
        ]);
        final saved = api.state!.ledger['transactions'] as List;
        expect(saved.map((row) => row['id']), ['manual-buy', importedId]);
        expect(api.expectedRevisions, [1, 2, 3]);
        expect(await backups.list().length, 1);
        final reopened = await ServerBackedInvestmentRepository.open(
          client: api,
          cacheFile: cacheFile,
          metadataFile: metadataFile,
          marketDataService: _NoMarketDataService(),
        );
        addTearDown(reopened.close);
        expect((await reopened.getTransactions()).map((tx) => tx.id), [
          importedId,
          'manual-buy',
        ]);
        api.rows.single['price'] = 51;
        await reopened.syncBrokers(
          confirmReplacement: (_) async {
            fail('Later sync must not prompt.');
          },
        );
        final replaced = await reopened.getTransactions();
        expect(replaced.first.id, isNot(importedId));
        expect(replaced.first.price, 51);
        expect(replaced.last.id, 'manual-buy');
      },
    );

    test(
      'sync imports KIS alongside Toss and preserves later opening cash edits',
      () async {
        api.kisRows.add({
          'id': 'kis:20260815-0001',
          'type': 'BUY',
          'symbol': '005930',
          'name': 'Test fund',
          'securityType': 'STOCK',
          'marketCountry': 'KR',
          'currency': 'KRW',
          'quantity': 1,
          'price': 1000,
          'commission': 1,
          'tax': 0,
          'transactionTime': '2026-08-15T09:00:00+09:00',
        });
        final first = await repository.syncBrokers(
          confirmReplacement: (_) async => true,
        );
        expect(first!.imported, 2);
        expect(
          (await repository.getTransactions()).map((tx) => tx.broker),
          unorderedEquals([Broker.toss, Broker.kis]),
        );
        await api.replaceState(
          expectedRevision: 2,
          ledger: {
            ...api.state!.ledger,
            'cashBalances': {'KRW': 250.0, 'USD': 10.0},
          },
          idempotencyKey: 'updated-opening-cash',
        );
        await repository.refresh();
        await repository.syncBrokers(
          confirmReplacement: (_) async => fail('Unexpected first sync'),
        );
        expect(api.state!.ledger['cashBalances'], {'KRW': 250.0, 'USD': 10.0});
        expect(await backups.list().length, 1);
      },
    );

    test('broker failure prevents a partial write or confirmation', () async {
      api.brokerError = const PortfolioServerException(
        'Broker history unavailable for KIS.',
      );
      await expectLater(
        repository.syncBrokers(
          confirmReplacement: (_) async => fail('Invalid sync must not prompt'),
        ),
        throwsA(
          isA<PortfolioServerException>().having(
            (error) => error.message,
            'message',
            contains('KIS'),
          ),
        ),
      );
      expect(api.expectedRevisions, isEmpty);
      expect(await backups.exists(), isFalse);
      expect((await repository.getTransactions()).single.id, 'remote-buy');
    });

    test(
      'invalid inventory reports date and ticker before prompting or writing',
      () async {
        api.rows.single['type'] = 'SELL';
        final before = await cacheFile.readAsString();
        await expectLater(
          repository.syncBrokers(
            confirmReplacement: (_) async =>
                fail('Invalid history must not prompt.'),
          ),
          throwsA(
            isA<BrokerImportException>().having(
              (error) => error.message,
              'message',
              allOf(
                contains('2026-08-15'),
                contains('PORT'),
                contains('available long quantity'),
              ),
            ),
          ),
        );
        expect(await cacheFile.readAsString(), before);
        expect(await backups.exists(), isFalse);
        expect(api.expectedRevisions, isEmpty);
      },
    );

    test('failed backup aborts the confirmed write', () async {
      await File(
        backups.path,
      ).writeAsString('Blocks creation of backup directory');
      await expectLater(
        repository.syncBrokers(confirmReplacement: (_) async => true),
        throwsA(
          isA<BrokerImportException>().having(
            (error) => error.message,
            'message',
            'Could not back up the ledger.',
          ),
        ),
      );
      expect(api.expectedRevisions, isEmpty);
      expect((await repository.getTransactions()).single.id, 'remote-buy');
    });

    test(
      'a concurrent edit wins and is never covered by stale confirmation',
      () async {
        await expectLater(
          repository.syncBrokers(
            confirmReplacement: (_) async {
              await api.replaceState(
                expectedRevision: 1,
                ledger: api.state!.ledger,
                idempotencyKey: 'another-device',
              );
              return true;
            },
          ),
          throwsA(isA<PortfolioServerConflictException>()),
        );
        expect(api.state!.revision, 2);
        expect((await repository.getTransactions()).single.id, 'remote-buy');
        expect(await backups.list().length, 1);
      },
    );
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
    expect(repository.storageStatus.label, 'Server');
    expect(await cacheFile.exists(), isTrue);
    expect(await metadataFile.exists(), isTrue);
  });

  test(
    'keeps market maps optional and makes no request in read-only mode',
    () async {
      final api = _IndicatorHistoryApi(initialLedger)
        ..marketMap = MarketMap(
          market: 'US',
          asOf: DateTime.utc(2026),
          isOpen: false,
          sectors: const [],
        );
      Future<ServerBackedInvestmentRepository> open() =>
          ServerBackedInvestmentRepository.open(
            client: api,
            cacheFile: cacheFile,
            metadataFile: metadataFile,
            marketDataService: CompositeMarketDataService(
              securitiesAndFx: ServerMarketDataService(api),
            ),
          );

      final online = await open();
      expect(await online.fetchMarketMap('US'), same(api.marketMap));
      expect(await online.fetchMarketMap('KR'), isNull);
      expect(online.storageStatus.isReadOnlyCache, isFalse);
      expect(api.marketMapRequests, ['US', 'KR']);
      online.close();

      api.fetchError = const PortfolioServerTransportException('offline');
      final offline = await open();
      addTearDown(offline.close);
      expect(offline.storageStatus.isReadOnlyCache, isTrue);
      expect(await offline.fetchMarketMap('US'), isNull);
      expect(api.marketMapRequests, ['US', 'KR']);

      api.fetchError = null;
      expect(await offline.reconnect(), isTrue);
      expect(await offline.fetchMarketMap('US'), same(api.marketMap));
      expect(api.marketMapRequests, ['US', 'KR', 'US']);
    },
  );

  test(
    'requests daily indicator history with the snapshot ID and currency',
    () async {
      final api = _IndicatorHistoryApi(initialLedger);
      final repository = await ServerBackedInvestmentRepository.open(
        client: api,
        cacheFile: cacheFile,
        metadataFile: metadataFile,
        marketDataService: CompositeMarketDataService(
          securitiesAndFx: ServerMarketDataService(api),
        ),
      );
      addTearDown(repository.close);

      for (final (id, currency) in [
        ('SP500', 'USD'),
        ('NASDAQ', 'USD'),
        ('KOSPI', 'KRW'),
        ('KOSDAQ', 'KRW'),
        ('USD_KRW', 'KRW'),
      ]) {
        final history = await repository.fetchIndicatorHistory(
          MarketIndicator(id: id, label: id, value: 110, dayChangePercent: 0),
          range: MarketHistoryRange.threeMonths,
        );
        final request = api.lastHistoryRequest!;
        expect(request.asset.toJson(), containsPair('type', 'indicator'));
        expect(request.asset.ticker, id);
        expect(request.asset.currency, currency);
        expect(request.range, '3M');
        expect(request.interval, '1d');
        expect(history.range, MarketHistoryRange.threeMonths);
        expect(history.currency, currency);
        expect(history.candles.single.close, 110);
        expect(history.freshness.status, DataFreshnessStatus.stale);
      }
    },
  );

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
      final offlineApi = _IndicatorHistoryApi(initialLedger)
        ..fetchError = const PortfolioServerTransportException('Offline.');

      final repository = await ServerBackedInvestmentRepository.open(
        client: offlineApi,
        cacheFile: cacheFile,
        metadataFile: metadataFile,
        marketDataService: CompositeMarketDataService(
          securitiesAndFx: ServerMarketDataService(offlineApi),
        ),
      );
      addTearDown(repository.close);

      expect((await repository.getTransactions()).single.id, 'remote-buy');
      expect(repository.storageStatus.isReadOnlyCache, isTrue);
      final history = await repository.fetchIndicatorHistory(
        const MarketIndicator(
          id: 'SP500',
          label: 'S&P 500',
          value: 110,
          dayChangePercent: 0,
        ),
        range: MarketHistoryRange.oneYear,
      );
      expect(history.range, MarketHistoryRange.oneYear);
      expect(history.freshness.status, DataFreshnessStatus.unavailable);
      expect(history.hasCandles, isFalse);
      expect(offlineApi.lastHistoryRequest, isNull);
      offlineApi.writeError = const PortfolioServerException('Offline.');
      await expectLater(
        repository.addTransaction(_buy(id: 'offline-buy')),
        throwsA(isA<PortfolioServerException>()),
      );
      expect(await repository.getTransactions(), hasLength(1));
    },
  );

  test(
    'offline reconnect catches up before another write can be sent',
    () async {
      final api = _FakePortfolioServerApi(initialLedger);
      Future<ServerBackedInvestmentRepository> open() =>
          ServerBackedInvestmentRepository.open(
            client: api,
            cacheFile: cacheFile,
            metadataFile: metadataFile,
            marketDataService: _NoMarketDataService(),
          );

      (await open()).close();
      api.fetchError = const PortfolioServerTransportException('Offline.');
      final repository = await open();
      addTearDown(repository.close);

      await expectLater(
        repository.addTransaction(_buy(id: 'blocked-buy')),
        throwsA(isA<PortfolioServerTransportException>()),
      );
      expect(api.expectedRevisions, isEmpty);
      expect(await repository.reconnect(), isFalse);
      api.fetchError = const PortfolioServerException(
        'Unavailable.',
        statusCode: 503,
      );
      expect(await repository.reconnect(), isFalse);
      expect(repository.storageStatus.isReadOnlyCache, isTrue);

      final source = await LocalJsonInvestmentRepository.open(
        storageFile: sourceFile,
        marketDataService: _NoMarketDataService(),
      );
      await source.addTransaction(_buy(id: 'other-device-buy'));
      api.state = PortfolioServerState(
        serverId: 'test-server',
        portfolioId: 'primary',
        revision: 2,
        updatedAt: DateTime.utc(2025, 1, 2),
        ledger: source.exportLedgerDocument(),
      );
      source.close();
      api.fetchError = null;
      final fetches = api.fetchCount;
      expect(
        await Future.wait([repository.reconnect(), repository.reconnect()]),
        [true, true],
      );
      expect(api.fetchCount, fetches + 1);
      expect(repository.storageStatus.label, 'Server');
      expect(repository.storageStatus.isReadOnlyCache, isFalse);
      expect(
        (await repository.getTransactions()).map((row) => row.id),
        contains('other-device-buy'),
      );
      await repository.addTransaction(_buy(id: 'connected-buy'));
      expect(api.expectedRevisions, [2]);
    },
  );

  test(
    'reconnect rejects identity changes and stale revisions and surfaces auth errors',
    () async {
      final api = _FakePortfolioServerApi(initialLedger);
      final online = await ServerBackedInvestmentRepository.open(
        client: api,
        cacheFile: cacheFile,
        metadataFile: metadataFile,
        marketDataService: _NoMarketDataService(),
      );
      await online.addTransaction(_buy(id: 'cached-buy'));
      final saved = api.state!;
      api.fetchError = const PortfolioServerTransportException('Offline.');
      final offline = await ServerBackedInvestmentRepository.open(
        client: api,
        cacheFile: cacheFile,
        metadataFile: metadataFile,
        marketDataService: _NoMarketDataService(),
      );
      online.close();
      addTearDown(offline.close);

      api.fetchError = null;
      for (final (serverId, revision, message) in [
        ('different-server', 3, 'identity'),
        (saved.serverId, 1, 'revision'),
      ]) {
        api.state = PortfolioServerState(
          serverId: serverId,
          portfolioId: saved.portfolioId,
          revision: revision,
          updatedAt: saved.updatedAt,
          ledger: initialLedger,
        );
        await expectLater(
          offline.reconnect(),
          throwsA(
            isA<PortfolioServerException>().having(
              (error) => error.message,
              'message',
              contains(message),
            ),
          ),
        );
        expect(offline.storageStatus.isReadOnlyCache, isTrue);
      }

      for (final statusCode in [401, 403]) {
        final rejection = PortfolioServerException(
          'Rejected.',
          statusCode: statusCode,
        );
        api.fetchError = rejection;
        await expectLater(offline.reconnect(), throwsA(same(rejection)));
        expect(offline.storageStatus.isReadOnlyCache, isTrue);
      }
      expect(
        (await offline.getTransactions()).map((row) => row.id),
        contains('cached-buy'),
      );

      api.fetchError = null;
      api.state = saved;
      await offline.refresh();
      expect(offline.storageStatus.isReadOnlyCache, isFalse);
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

  test(
    'searches catalog first and falls back on server failure or offline',
    () async {
      final api = _IndicatorHistoryApi(initialLedger);
      Future<ServerBackedInvestmentRepository> open() =>
          ServerBackedInvestmentRepository.open(
            client: api,
            cacheFile: cacheFile,
            metadataFile: metadataFile,
            marketDataService: ServerMarketDataService(api),
          );
      final online = await open();
      final catalog = online.allAssets.single;
      api.symbolResults = [
        _fund,
        Asset.fromJson({
          ...catalog.toJson(),
          'ticker': catalog.ticker.toLowerCase(),
        }),
        _fund,
      ];
      final query = catalog.ticker.toLowerCase();
      expect(await online.searchAssets(' $query '), [catalog, _fund]);
      expect(api.searchQueries, [query]);

      api.searchError = const PortfolioServerTransportException('Unavailable');
      expect(await online.searchAssets(query), [catalog]);
      api.fetchError = const PortfolioServerTransportException('Offline.');
      final offline = await open();
      expect(offline.storageStatus.isReadOnlyCache, isTrue);
      expect(
        (await offline.searchAssets(catalog.name.toUpperCase())).single.ticker,
        catalog.ticker,
      );
      expect(api.searchQueries, [query, query]);
    },
  );

  test(
    'saves note and new catalog assets in one revision after a lost response',
    () async {
      final api = _FakePortfolioServerApi(initialLedger);
      Future<ServerBackedInvestmentRepository> open() =>
          ServerBackedInvestmentRepository.open(
            client: api,
            cacheFile: cacheFile,
            metadataFile: metadataFile,
            marketDataService: _NoMarketDataService(),
          );
      final online = await open();
      final existing = online.allAssets.single;
      final note = Note(
        id: 'linked-note',
        date: DateTime.utc(2026, 9, 7),
        title: 'Research',
        body: 'Compare [[${existing.ticker}]] with [[${_fund.ticker}]]',
        tags: const [],
      );
      api.commitThenTransportError = true;
      await online.saveNote(
        note,
        linkedAssets: [
          _fund,
          Asset.fromJson({...existing.toJson(), 'name': 'Provider override'}),
        ],
      );
      expect(api.state!.revision, 2);
      expect(api.expectedRevisions, [1]);
      final reopened = await open();
      expect((await reopened.getNotes()).single.toJson(), note.toJson());
      expect(
        reopened.allAssets.map((asset) => asset.toJson()),
        unorderedEquals([existing.toJson(), _fund.toJson()]),
      );
    },
  );

  test('round-trips note edits and reconciles a committed delete', () async {
    final api = _FakePortfolioServerApi(initialLedger);
    Future<ServerBackedInvestmentRepository> open() =>
        ServerBackedInvestmentRepository.open(
          client: api,
          cacheFile: cacheFile,
          metadataFile: metadataFile,
          marketDataService: _NoMarketDataService(),
        );
    final online = await open();

    Note note(String title, {Asset? asset}) => Note(
      id: List.filled(200, '한').join(),
      asset: asset,
      date: DateTime.utc(2026, 9, 7),
      title: title,
      body: 'First line\nSecond line',
      tags: const ['review'],
    );

    final original = note('Original', asset: online.allAssets.single);
    await online.saveNote(original);
    expect(api.state!.ledger['notes'], [original.toJson()]);
    final edited = note('Edited');
    await online.saveNote(edited);

    api.fetchError = const PortfolioServerTransportException('Offline.');
    final offline = await open();
    expect(offline.storageStatus.isReadOnlyCache, isTrue);
    expect((await offline.getNotes()).single.toJson(), edited.toJson());
    await expectLater(
      offline.saveNote(original),
      throwsA(isA<PortfolioServerTransportException>()),
    );
    await expectLater(
      offline.deleteNote(edited.id),
      throwsA(isA<PortfolioServerTransportException>()),
    );
    expect((await offline.getNotes()).single.toJson(), edited.toJson());
    expect(api.expectedRevisions, [1, 2]);

    api.fetchError = null;
    api.commitThenTransportError = true;
    await online.deleteNote(edited.id);
    expect(await online.getNotes(), isEmpty);
    expect(api.state!.ledger, initialLedger);
    expect(api.expectedRevisions, [1, 2, 3]);
    expect(api.idempotencyKeys.toSet(), hasLength(3));
    expect(await (await open()).getNotes(), isEmpty);
  });

  test('opens a matching pre-notes server cache offline', () async {
    final api = _FakePortfolioServerApi(initialLedger);
    Future<ServerBackedInvestmentRepository> open() =>
        ServerBackedInvestmentRepository.open(
          client: api,
          cacheFile: cacheFile,
          metadataFile: metadataFile,
          marketDataService: _NoMarketDataService(),
        );
    await open();
    final v2 = Map<String, dynamic>.of(initialLedger)
      ..['ledgerSchemaVersion'] = 2
      ..remove('notes');
    final cache = jsonDecode(await cacheFile.readAsString()) as Map
      ..remove('notes');
    final metadata = jsonDecode(await metadataFile.readAsString()) as Map
      ..['ledgerDigest'] = ledgerSha256(v2);
    await cacheFile.writeAsString(jsonEncode(cache));
    await metadataFile.writeAsString(jsonEncode(metadata));

    api.fetchError = const PortfolioServerTransportException('Offline.');
    final offline = await open();
    expect(offline.storageStatus.isReadOnlyCache, isTrue);
    expect(await offline.getNotes(), isEmpty);
    expect((await offline.getTransactions()).single.id, 'remote-buy');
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

class _BrokerApi extends _FakePortfolioServerApi
    implements PortfolioServerBrokerApi {
  _BrokerApi(super.ledger);

  final rows = <Map<String, dynamic>>[
    {
      'type': 'BUY',
      'marketCountry': 'US',
      'currency': 'USD',
      'symbol': 'PORT',
      'name': 'Provider name',
      'quantity': 2,
      'price': 50,
      'transactionTime': '2026-08-15T08:00:00',
      'settlementDate': '2026-08-17',
    },
  ];
  Future<void> Function()? beforeReplace;

  final kisRows = <Map<String, dynamic>>[];
  PortfolioServerException? brokerError;

  @override
  Future<Map<Broker, BrokerHistory>> fetchBrokerRecords() async {
    if (brokerError case final error?) throw error;
    return {
      Broker.toss: (
        records: rows,
        skipped: {BrokerSkipReason.unsettled: 2},
        holdings: [(ticker: 'PORT', market: 'US', quantity: 3.0)],
      ),
      Broker.kis: (records: kisRows, skipped: {}, holdings: []),
    };
  }

  @override
  Future<PortfolioServerState> replaceState({
    required int expectedRevision,
    required Map<String, dynamic> ledger,
    required String idempotencyKey,
  }) async {
    final callback = beforeReplace;
    beforeReplace = null;
    await callback?.call();
    return super.replaceState(
      expectedRevision: expectedRevision,
      ledger: ledger,
      idempotencyKey: idempotencyKey,
    );
  }
}

const _fund = Asset(
  ticker: 'VOO',
  name: 'Vanguard S&P 500 ETF',
  type: AssetType.etf,
  market: 'US',
  sector: '',
);

class _IndicatorHistoryApi extends _FakePortfolioServerApi
    implements PortfolioServerMarketDataApi {
  _IndicatorHistoryApi(super.ledger);

  final marketMapRequests = <String>[];
  MarketMap? marketMap;

  @override
  Future<MarketMap> fetchMarketMap(String market) async {
    marketMapRequests.add(market);
    final map = marketMap;
    if (map != null && map.market == market) return map;
    throw const PortfolioServerException(
      'Market unavailable.',
      statusCode: HttpStatus.serviceUnavailable,
    );
  }

  List<Asset> symbolResults = const [];
  final searchQueries = <String>[];
  PortfolioServerException? searchError;

  @override
  Future<List<Asset>> searchMarketAssets(String query) async {
    searchQueries.add(query);
    if (searchError case final error?) throw error;
    return symbolResults;
  }

  ({PortfolioServerMarketAsset asset, String range, String interval})?
  lastHistoryRequest;

  @override
  Future<PortfolioServerMarketSnapshot> fetchMarketData({
    required Iterable<PortfolioServerMarketAsset> assets,
    required bool includeExchangeRates,
    required bool includeIndices,
  }) => throw UnimplementedError();

  @override
  Future<PortfolioServerMarketHistory> fetchMarketHistory({
    required PortfolioServerMarketAsset asset,
    required String range,
    required String interval,
  }) async {
    lastHistoryRequest = (asset: asset, range: range, interval: interval);
    final time = DateTime.utc(2026, 6, 1);
    return PortfolioServerMarketHistory(
      provider: 'yfinance',
      providerSymbol: 'test-symbol',
      range: range,
      interval: interval,
      currency: asset.currency,
      adjusted: false,
      asOf: time,
      freshness: PortfolioServerMarketHistoryFreshness(
        status: 'stale',
        asOf: time,
      ),
      candles: [
        PortfolioServerMarketCandle(
          time: time,
          open: 100,
          high: 115,
          low: 95,
          close: 110,
        ),
      ],
      failedSymbols: const [],
    );
  }
}

class _NoMarketDataService extends MarketDataService {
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
