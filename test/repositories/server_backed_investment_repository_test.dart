import 'dart:async';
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

    Future<ServerBackedInvestmentRepository> open() =>
        ServerBackedInvestmentRepository.open(
          client: api,
          cacheFile: cacheFile,
          metadataFile: metadataFile,
          marketDataService: _NoMarketDataService(),
        );

    setUp(() async {
      api = _BrokerApi(initialLedger);
    });

    Future<void> openWithBrokerHistory() async {
      final imported = BrokerImport(
        records: api.rows,
        kisRecords: api.kisRows,
        catalog: [_asset],
      );
      final transactions = orderBrokerTransactions(imported.transactions);
      final linked = transactions.first;
      api.seed({
        ...initialLedger,
        'cashBalances': {'KRW': 1000.0, 'USD': 250.0},
        'assets': imported.assets.map((asset) => asset.toJson()).toList(),
        'transactions': [
          ...initialLedger['transactions'] as List,
          for (final transaction in transactions) transaction.toJson(),
        ],
        'journalEntries': [
          _journal(memo: 'Keep this entry').toJson(),
          TradeJournalEntry(
            id: 'journal-broker-buy',
            transactionId: linked.id,
            asset: linked.asset,
            side: linked.type,
            date: linked.date,
            memo: 'Keep this broker link',
            investmentRationale: '',
            postTradeEvaluation: '',
            tags: const [],
          ).toJson(),
        ],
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
      });
      repository = await open();
      addTearDown(repository.close);
    }

    test(
      'a ledger without broker transactions never fetches or writes',
      () async {
        repository = await open();
        addTearDown(repository.close);

        expect(await repository.syncBrokers(), isNull);
        expect(api.brokerFetches, 0);
        expect(api.expectedRevisions, isEmpty);
        expect(api.state!.ledger, initialLedger);
        expect(await Directory('${directory.path}/backups').exists(), isFalse);
      },
    );

    test('an offline ledger with a broker transaction never fetches', () async {
      await openWithBrokerHistory();
      api.fetchError = const PortfolioServerTransportException('Offline');
      final offline = await open();
      addTearDown(offline.close);

      expect(offline.storageStatus.isReadOnlyCache, isTrue);
      expect(await offline.syncBrokers(), isNull);
      expect(api.brokerFetches, 0);
      expect(api.expectedRevisions, isEmpty);
    });

    test('unchanged history checks holdings without writing', () async {
      await openWithBrokerHistory();
      // Historical manual transactions are appended by the normal edit path.
      await repository.addTransaction(_buy(id: 'backdated-manual-buy'));
      final result = await repository.syncBrokers();

      expect(result!.changed, isFalse);
      expect(result.holdingsMismatches.single, (
        ticker: 'PORT',
        ledgerQuantity: 4.0,
        brokerQuantity: 3.0,
      ));
      expect(api.expectedRevisions, [1]);
      expect(api.state!.revision, 2);
    });

    test(
      'corrects an existing Toss trade once and retains its date on failure',
      () async {
        await openWithBrokerHistory();
        final original = api.state!.ledger;
        final before = (await repository.getTransactions()).singleWhere(
          (tx) => tx.broker == Broker.toss,
        );
        final fill = DateTime.parse('2026-08-13T10:30:00+09:00');
        api.rows.single['filledAt'] = fill.toIso8601String();

        final corrected = (await repository.syncBrokers())!;
        expect(corrected.changed, isTrue);
        expect(corrected.tradeDateIssues, isEmpty);
        final reopened = await open();
        addTearDown(reopened.close);
        expect(
          (await reopened.getTransactions()).map((tx) => tx.toJson()),
          unorderedEquals([
            (original['transactions'] as List).first,
            before.withDate(fill).toJson(),
          ]),
        );
        expect(api.state!.ledger['journalEntries'], original['journalEntries']);
        expect((await reopened.syncBrokers())!.changed, isFalse);

        api.rows.single.remove('filledAt');
        api.tradeDatesAvailable = false;
        final failedHistory = (await reopened.syncBrokers())!;
        expect(failedHistory.tradeDateIssues, ['Toss trade dates unavailable']);
        expect(failedHistory.changed, isFalse);
        expect(api.expectedRevisions, [1]);
        expect(
          (await reopened.getTransactions())
              .singleWhere((tx) => tx.id == before.id)
              .date,
          fill,
        );
      },
    );

    test(
      'corrects a changed Toss ID in place and recognises it on a later failure',
      () async {
        await openWithBrokerHistory();
        final before = (await repository.getTransactions()).singleWhere(
          (tx) => tx.broker == Broker.toss,
        );
        final fill = DateTime.parse('2026-08-13T11:00:00+09:00');
        api.rows.single
          ..['transactionTime'] = '2026-08-15T15:00:00+09:00'
          ..['filledAt'] = fill.toIso8601String();
        expect((await repository.syncBrokers())!.changed, isTrue);
        expect((await repository.syncBrokers())!.changed, isFalse);

        api.rows.single
          ..['symbol'] = 'US9314271084'
          ..remove('filledAt');
        api.tradeDatesAvailable = false;
        expect((await repository.syncBrokers())!.changed, isFalse);
        final trades = (await repository.getTransactions()).where(
          (tx) => tx.broker == Broker.toss,
        );
        expect(trades.single.toJson(), before.withDate(fill).toJson());
        expect(api.expectedRevisions, [1]);
      },
    );

    test(
      'empty and partial histories keep broker trades and journal links',
      () async {
        final first = api.rows.single;
        api.rows.add({
          ...first,
          'price': 52,
          'transactionTime': '2026-08-16T08:00:00',
        });
        await openWithBrokerHistory();
        final original = api.state!.ledger;
        final originalTransactions = original['transactions'];

        api.rows.removeAt(0);
        expect((await repository.syncBrokers())!.changed, isFalse);
        api.rows.clear();
        expect((await repository.syncBrokers())!.changed, isFalse);
        expect(api.expectedRevisions, isEmpty);

        final reopened = await open();
        addTearDown(reopened.close);
        expect(
          (await reopened.getTransactions()).map((tx) => tx.toJson()),
          unorderedEquals(originalTransactions as List),
        );
        final linkedEntry = (await reopened.getEntries()).singleWhere(
          (entry) => entry.id == 'journal-broker-buy',
        );
        expect(
          linkedEntry.transactionId,
          (originalTransactions[1] as Map)['id'],
        );
      },
    );

    test(
      'partial replies preserve FIFO order for clamped broker buys',
      () async {
        final firstBuy = api.rows.single..['quantity'] = 1;
        api.rows.addAll([
          {...firstBuy, 'price': 60, 'transactionTime': '2026-08-15T09:00:00'},
          {
            ...firstBuy,
            'type': 'SELL',
            'quantity': 2,
            'price': 70,
            'transactionTime': '2026-08-15T07:00:00',
          },
        ]);
        await openWithBrokerHistory();

        // One manual buy and the first broker buy were sold.
        expect(
          (await repository.getSnapshot()).holdings.single.averagePrice,
          60,
        );
        api.rows.removeRange(1, 3);
        expect((await repository.syncBrokers())!.changed, isFalse);
        expect(api.expectedRevisions, isEmpty);
        expect(
          (await repository.getSnapshot()).holdings.single.averagePrice,
          60,
        );
      },
    );

    test(
      'adds and persists late records dated before the last broker trade',
      () async {
        await openWithBrokerHistory();
        final original = api.state!.ledger;
        api.rows
          ..add({
            ...api.rows.single,
            'transactionTime': '2026-08-01T08:00:00',
            'settlementDate': '2026-08-03',
          })
          ..removeAt(0);

        expect((await repository.syncBrokers())!.changed, isTrue);
        final reopened = await open();
        addTearDown(reopened.close);
        final buys = (await reopened.getTransactions())
            .where((tx) => tx.broker == Broker.toss)
            .toList();
        expect(buys.map((tx) => tx.date), [
          DateTime.utc(2026, 8, 14, 23),
          DateTime.utc(2026, 7, 31, 23),
        ]);
        expect(api.state!.ledger['journalEntries'], original['journalEntries']);
        expect((await reopened.syncBrokers())!.changed, isFalse);
        expect(api.expectedRevisions, [1]);
      },
    );

    test(
      'backfills Toss exchanges and reports unpaired legs on repeat sync',
      () async {
        api.rows.addAll([
          {
            'type': 'EXCHANGE_OUT',
            'currency': 'USD',
            'netAmount': -100,
            'transactionTime': '2026-09-01T10:00:00',
          },
          {
            'type': 'EXCHANGE_IN',
            'currency': 'KRW',
            'netAmount': 130000,
            'transactionTime': '2026-09-01T10:00:00',
          },
        ]);
        await openWithBrokerHistory();
        final original = api.state!.ledger;
        final before = (await repository.getSnapshot()).cashBalances;
        expect(before['USD'], closeTo(-50, 1e-7));
        api.rows.addAll([
          {
            'type': 'EXCHANGE_OUT',
            'currency': 'KRW',
            'netAmount': -104000,
            'transactionTime': '2026-03-02T09:00:00',
          },
          {
            'type': 'EXCHANGE_IN',
            'currency': 'USD',
            'netAmount': 80,
            'exchangeRate': 1300,
            'transactionTime': '2026-03-02T09:05:39',
          },
          {
            'type': 'EXCHANGE_OUT',
            'currency': 'USD',
            'netAmount': -2,
            'transactionTime': '2026-03-02T11:00:00',
          },
        ]);

        const warning = '2026-03-02 USD: Unpaired exchange';
        final outcome = (await repository.syncBrokers())!;
        expect(outcome.changed, isTrue);
        expect(outcome.unpairedExchanges, [warning]);
        final updated = api.state!.ledger;
        final oldRows = (original['transactions'] as List).cast<Map>();
        final oldIds = oldRows.map((tx) => tx['id']).toSet();
        final newRows = (updated['transactions'] as List).cast<Map>();
        expect(
          newRows.where((tx) => oldIds.contains(tx['id'])),
          unorderedEquals(oldRows),
        );
        final added = newRows.singleWhere((tx) => !oldIds.contains(tx['id']));
        expect(added['type'], 'exchange');
        expect(added['date'], '2026-03-02T00:05:39.000Z');
        expect(updated['assets'], unorderedEquals(original['assets'] as List));
        expect({
          ...updated,
          'assets': original['assets'],
          'transactions': oldRows,
        }, original);

        final reopened = await open();
        addTearDown(reopened.close);
        final after = (await reopened.getSnapshot()).cashBalances;
        expect(after['KRW'], before['KRW']! - 104000);
        expect(after['USD'], closeTo(30, 1e-7));
        final shuffled = api.rows.reversed.toList();
        api.rows
          ..clear()
          ..addAll(shuffled);
        final repeated = (await reopened.syncBrokers())!;
        expect(repeated.changed, isFalse);
        expect(repeated.unpairedExchanges, [warning]);
        expect(api.expectedRevisions, [1]);
        expect(api.state!.ledger, updated);
      },
    );

    test('a KIS fill and late fee update the order in place', () async {
      api.kisRows.add(_kisBuy());
      await openWithBrokerHistory();
      final original = api.state!.ledger;
      api.kisRows.single
        ..['quantity'] = 3
        ..['commission'] = 25;

      expect((await repository.syncBrokers())!.changed, isTrue);
      final orders = (await repository.getTransactions()).where(
        (tx) => tx.broker == Broker.kis,
      );
      expect(orders.single.id, 'kis:20260815-0001');
      expect(orders.single.quantity, 3);
      expect(orders.single.fees, 25);
      expect(api.state!.ledger['journalEntries'], original['journalEntries']);
      expect((await repository.syncBrokers())!.changed, isFalse);
      expect(api.expectedRevisions, [1]);
    });

    test('KIS dividend sync clears only the generated memo', () async {
      const id = 'kis:div:005930:20260816';
      final dividend = {
        ..._kisBuy(),
        'id': id,
        'type': 'DIVIDEND',
        'transactionTime': '2026-09-01T00:00:00+09:00',
        'price': 850,
        'tax': 130,
        'memo': 'Dividend (KSD calc)',
      };
      api.kisRows.addAll([_kisBuy(), dividend]);
      await openWithBrokerHistory();
      final before = api.state!.ledger;
      final beforeTransactions = (before['transactions'] as List)
          .cast<Map<String, dynamic>>();

      dividend['memo'] = '';
      expect((await repository.syncBrokers())!.changed, isTrue);
      expect(api.state!.ledger, {
        ...before,
        'assets': (before['assets'] as List).toList()
          ..sort(
            (a, b) => (a['ticker'] as String).compareTo(b['ticker'] as String),
          ),
        'transactions': [
          for (final row in beforeTransactions)
            if (row['id'] == id) {...row, 'memo': ''} else row,
        ],
      });
      final reopened = await open();
      addTearDown(reopened.close);
      expect((await reopened.syncBrokers())!.changed, isFalse);
      expect(api.expectedRevisions, [1]);
    });

    test(
      'a Toss ISIN and timestamp change on the same KST day is a no-op',
      () async {
        await openWithBrokerHistory();
        final original = api.state!.ledger;
        api.rows.single
          ..['symbol'] = 'US9314271084'
          ..['name'] = 'Walgreens Boots Alliance'
          ..['transactionTime'] = '2026-08-15T15:00:00+09:00';

        // The UTC calendar dates differ while both times fall on August 15 KST.
        expect((await repository.syncBrokers())!.changed, isFalse);
        expect(api.expectedRevisions, isEmpty);
        expect(api.state!.ledger, original);
        expect(repository.allAssets.map((asset) => asset.ticker), ['PORT']);
      },
    );

    test(
      'Toss fallback matches one to one after reserving exact IDs',
      () async {
        final buy = api.rows.single;
        api.rows.add(Map.of(buy));
        await openWithBrokerHistory();
        final originalIds = (await repository.getTransactions()).map(
          (tx) => tx.id,
        );
        final renamed = {...buy, 'symbol': 'US9314271084'};
        api.rows
          ..removeLast()
          ..addAll([renamed, Map.of(renamed)]);

        expect((await repository.syncBrokers())!.changed, isTrue);
        final trades = (await repository.getTransactions()).where(
          (tx) => tx.broker == Broker.toss,
        );
        expect(trades, hasLength(3));
        expect(
          trades.map((tx) => tx.id),
          containsAll(originalIds.where((id) => id.startsWith('toss:'))),
        );
        expect(
          trades.map((tx) => tx.asset.ticker),
          unorderedEquals(['PORT', 'PORT', 'US9314271084']),
        );
        expect((await repository.syncBrokers())!.changed, isFalse);
        expect(api.expectedRevisions, [1]);
      },
    );

    test(
      'the fetch leaves the queue free and the merge keeps intervening edits',
      () async {
        await openWithBrokerHistory();
        final original = api.state!.ledger;
        final fetched = Completer<void>();
        api.pendingFetch = fetched;
        api.rows.add({...api.rows.single, 'price': 51});
        final syncing = repository.syncBrokers();
        await api.fetchStarted.future;

        expect(await repository.syncBrokers(), isNull);
        await repository.addTransaction(_buy(id: 'manual-buy'));
        await repository.refreshMarketData();
        expect(api.brokerFetches, 1);
        expect(api.expectedRevisions, [1]);

        api.commitThenTransportError = true;
        fetched.complete();
        expect((await syncing)!.changed, isTrue);
        expect(api.expectedRevisions, [1, 2]);
        final reopened = await open();
        addTearDown(reopened.close);
        final transactions = await reopened.getTransactions();
        expect(
          transactions.map((tx) => tx.id),
          unorderedEquals([
            'remote-buy',
            'manual-buy',
            startsWith('toss:'),
            startsWith('toss:'),
          ]),
        );
        expect(
          transactions
              .where((tx) => tx.broker == Broker.toss)
              .map((tx) => tx.price),
          unorderedEquals([50, 51]),
        );
        for (final key in [
          'cashBalances',
          'journalEntries',
          'assetProfiles',
          'notes',
        ]) {
          expect(api.state!.ledger[key], original[key]);
        }
        expect((await reopened.syncBrokers())!.changed, isFalse);
        expect(api.expectedRevisions, [1, 2]);
      },
    );

    test(
      'a fetch finishing after the cache goes offline cannot save',
      () async {
        await openWithBrokerHistory();
        final fetched = Completer<void>();
        api.pendingFetch = fetched;
        api.rows.single['price'] = 51;
        final syncing = repository.syncBrokers();
        await api.fetchStarted.future;

        api.fetchError = const PortfolioServerTransportException('Offline');
        await repository.refresh();
        expect(repository.storageStatus.isReadOnlyCache, isTrue);
        fetched.complete();

        expect(await syncing, isNull);
        expect(api.expectedRevisions, isEmpty);
      },
    );

    test('an eligible sync can merge KIS alongside Toss', () async {
      await openWithBrokerHistory();
      api.kisRows.add(_kisBuy());

      expect((await repository.syncBrokers())!.changed, isTrue);
      expect(
        (await repository.getTransactions())
            .map((tx) => tx.broker)
            .whereType<Broker>(),
        unorderedEquals([Broker.toss, Broker.kis]),
      );
      expect(api.state!.ledger['cashBalances'], {'KRW': 1000.0, 'USD': 250.0});
      expect((await repository.syncBrokers())!.changed, isFalse);
      expect(api.expectedRevisions, [1]);
    });

    test('unavailable broker history prevents a partial write', () async {
      await openWithBrokerHistory();
      api.brokerError = const PortfolioServerException(
        'Broker history unavailable for KIS.',
      );
      await expectLater(
        repository.syncBrokers(),
        throwsA(isA<PortfolioServerException>()),
      );
      expect(api.expectedRevisions, isEmpty);

      api.brokerError = null;
      api.omitToss = true;
      await expectLater(
        repository.syncBrokers(),
        throwsA(
          isA<BrokerImportException>().having(
            (error) => error.message,
            'message',
            contains('Toss'),
          ),
        ),
      );
      expect(api.expectedRevisions, isEmpty);
    });

    test('invalid inventory reports date and ticker without writing', () async {
      await openWithBrokerHistory();
      api.rows.single
        ..['type'] = 'SELL'
        ..['quantity'] = 999;
      final before = await cacheFile.readAsString();
      await expectLater(
        repository.syncBrokers(),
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
      expect(api.expectedRevisions, isEmpty);
    });

    test(
      'a newer remote revision wins if the broker merge conflicts',
      () async {
        await openWithBrokerHistory();
        final remoteLedger = api.state!.ledger;
        final fetched = Completer<void>();
        api.pendingFetch = fetched;
        api.rows.single['price'] = 51;
        final syncing = repository.syncBrokers();
        final failed = expectLater(
          syncing,
          throwsA(isA<PortfolioServerConflictException>()),
        );
        await api.fetchStarted.future;

        await api.replaceState(
          expectedRevision: 1,
          ledger: {
            ...remoteLedger,
            'cashBalances': {'KRW': 99.0, 'USD': 0.0},
          },
          idempotencyKey: 'another-device',
        );
        fetched.complete();
        await failed;
        expect(api.state!.revision, 2);
        expect(api.state!.ledger['cashBalances'], {'KRW': 99.0, 'USD': 0.0});
        expect(api.state!.ledger['transactions'], remoteLedger['transactions']);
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
      expect(
        await repository.getPerformanceHistory(
          await repository.getSnapshot(),
          now: DateTime.utc(2026, 12, 16),
          retry: true,
        ),
        isNull,
      );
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

Map<String, dynamic> _kisBuy() => {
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
};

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
  Completer<void>? pendingFetch;
  final fetchStarted = Completer<void>();
  int brokerFetches = 0;
  bool omitToss = false;
  bool tradeDatesAvailable = true;

  void seed(Map<String, dynamic> ledger) {
    state = PortfolioServerState(
      serverId: state!.serverId,
      portfolioId: state!.portfolioId,
      revision: state!.revision,
      updatedAt: state!.updatedAt,
      ledger: ledger,
    );
  }

  final kisRows = <Map<String, dynamic>>[];
  PortfolioServerException? brokerError;

  @override
  Future<Map<Broker, BrokerHistory>> fetchBrokerRecords() async {
    brokerFetches++;
    if (!fetchStarted.isCompleted) fetchStarted.complete();
    await pendingFetch?.future;
    if (brokerError case final error?) throw error;
    return {
      if (!omitToss)
        Broker.toss: (
          records: rows,
          holdings: [(ticker: 'PORT', market: 'US', quantity: 3.0)],
          tradeDatesAvailable: tradeDatesAvailable,
        ),
      Broker.kis: (records: kisRows, holdings: [], tradeDatesAvailable: false),
    };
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
