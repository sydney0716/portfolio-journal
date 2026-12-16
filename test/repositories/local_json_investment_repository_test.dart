import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/models/performance_market_history.dart';
import 'package:portfolio_journal/repositories/local_json_investment_repository.dart';
import 'package:portfolio_journal/services/market_data_service.dart';

void main() {
  late Directory temporaryDirectory;
  late File storageFile;

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp(
      'portfolio_repository_test_',
    );
    storageFile = File('${temporaryDirectory.path}/investment_data.json');
  });

  tearDown(() async {
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test(
    'performance market history is reused until its coverage changes',
    () async {
      final service = _PerformanceMarketService();
      final repository = await LocalJsonInvestmentRepository.open(
        storageFile: storageFile,
        marketDataService: service,
      );
      addTearDown(repository.close);
      final today = DateTime.utc(2026, 7, 1);
      Future<void> load(DateTime now, {bool retry = false}) async {
        expect(
          await repository.getPerformanceHistory(
            await repository.getSnapshot(),
            now: now,
            retry: retry,
          ),
          isNotNull,
        );
      }

      await repository.addTransaction(_buy(_asset, id: 'first'));
      await load(today);
      await repository.addTransaction(
        _buy(_asset, id: 'second', date: DateTime.utc(2025, 2)),
      );
      await load(today);
      expect(service.requests.length, 1);

      await repository.addTransaction(
        _buy(_asset, id: 'earlier', date: DateTime.utc(2024, 2)),
      );
      await load(today);
      expect(service.requests.last.start, DateTime.utc(2024, 2));
      const other = Asset(
        ticker: 'OTHER',
        name: 'Other',
        type: AssetType.etf,
        market: 'US',
        sector: '',
      );
      await repository.addTransaction(_buy(other, id: 'other'));
      await load(today);
      expect(
        service.requests.last.tickers,
        unorderedEquals([_asset.ticker, 'OTHER']),
      );

      await load(today.add(const Duration(hours: 15))); // Midnight in Korea.
      expect(service.requests.length, 4);
      await repository.refreshMarketData();
      await load(today.add(const Duration(hours: 15)));
      expect(service.requests.length, 5);
      await load(today.add(const Duration(hours: 15)), retry: true);
      expect(service.requests.length, 6);
    },
  );

  test('creates an empty portfolio-only schema v5 store', () async {
    final repository = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService(const {}),
    );

    expect((await repository.getSnapshot()).holdings, isEmpty);
    expect(await repository.getTransactions(), isEmpty);
    expect(await repository.getEntries(), isEmpty);

    final decoded = await _readJson(storageFile);
    expect(decoded['schemaVersion'], 5);
    expect(decoded['assetProfiles'], isEmpty);
    expect(
      decoded['calculationPolicyVersion'],
      PortfolioAccounting.policyVersion,
    );
    expect(decoded['syncMetadata'], isA<Map<String, dynamic>>());
    expect(decoded['cashBalances'], {'KRW': 0.0, 'USD': 0.0});
    expect(decoded['exchangeRates'], {'KRW': 1.0, 'USD': 1375.0});
    expect(decoded['exchangeRatesFreshness']['status'], 'fallback');
    expect(decoded['marketIndicators'], isEmpty);
    final snapshot = await repository.getSnapshot();
    expect(snapshot.fxFreshness.status, DataFreshnessStatus.fallback);
    expect(await repository.getMarketIndicators(), isEmpty);
    _expectPortfolioOnlyKeys(decoded);
  });

  test('preserves portfolio mutations across reopen', () async {
    final repository = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService(const {}),
    );
    final transaction = _buy(_asset, id: 'portfolio-buy');
    final entry = TradeJournalEntry(
      id: 'portfolio-journal',
      transactionId: transaction.id,
      asset: _asset,
      side: TransactionSide.buy,
      date: transaction.date,
      memo: 'Persisted memo',
      investmentRationale: 'Persisted rationale',
      postTradeEvaluation: 'Persisted evaluation',
      tags: const ['portfolio'],
    );

    await repository.addTransaction(transaction);
    await repository.saveEntry(entry);

    final reopened = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService(const {}),
    );
    expect((await reopened.getTransactions()).single.id, 'portfolio-buy');
    expect((await reopened.getEntries()).single.id, 'portfolio-journal');
    expect((await reopened.getSnapshot()).holdings.single.quantity, 2);
    expect(reopened.allAssets.map((asset) => asset.ticker), ['PORT']);
    _expectPortfolioOnlyKeys(await _readJson(storageFile));
  });

  test(
    'persists versioned asset profiles without changing accounting',
    () async {
      final repository = await LocalJsonInvestmentRepository.open(
        storageFile: storageFile,
        marketDataService: _FakeMarketDataService(const {}),
      );
      await repository.addTransaction(_buy(_asset, id: 'profile-buy'));
      final snapshotBefore = await repository.getSnapshot();

      final created = await repository.saveAssetProfile(
        assetTicker: _asset.ticker,
        nameOverride: 'Custom name',
        sectorOverride: 'Custom sector',
        memo: 'Long-term thesis.',
      );
      final updated = await repository.saveAssetProfile(
        assetTicker: _asset.ticker,
        nameOverride: '',
        sectorOverride: null,
        memo: '',
      );

      expect(created.nameOverride, 'Custom name');
      expect(updated.id, created.id);
      expect(updated.createdAt, created.createdAt);
      expect(updated.revision, 2);
      expect(updated.nameOverride, isNull);
      expect(updated.sectorOverride, isNull);
      expect(updated.memo, isEmpty);
      final snapshotAfter = await repository.getSnapshot();
      expect(
        snapshotAfter.holdings.single.quantity,
        snapshotBefore.holdings.single.quantity,
      );
      expect(
        snapshotAfter.holdings.single.averagePrice,
        snapshotBefore.holdings.single.averagePrice,
      );

      final reopened = await LocalJsonInvestmentRepository.open(
        storageFile: storageFile,
        marketDataService: _FakeMarketDataService(const {}),
      );
      expect((await reopened.getAssetProfile('port'))?.revision, 2);
      final ledger = reopened.exportLedgerDocument();
      expect(ledger['ledgerSchemaVersion'], 3);
      expect((ledger['assetProfiles'] as List<dynamic>), hasLength(1));
    },
  );

  test('rejects padded profile fields at the local boundary', () async {
    final repository = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService(const {}),
    );
    await repository.addTransaction(_buy(_asset, id: 'profile-boundary-buy'));

    await expectLater(
      repository.saveAssetProfile(
        assetTicker: _asset.ticker,
        nameOverride: ' Padded name',
        sectorOverride: null,
        memo: '',
      ),
      throwsFormatException,
    );

    final validProfile = AssetProfile.create(
      assetTicker: _asset.ticker,
      nameOverride: 'Custom name',
      sectorOverride: 'Custom sector',
      memo: '',
      now: DateTime.utc(2026, 8, 4),
    ).toJson();
    for (final fieldAndValue in {
      'id': ' asset-profile:PORT',
      'assetTicker': 'PORT ',
      'nameOverride': ' Custom name',
      'sectorOverride': 'Custom sector ',
    }.entries) {
      final candidate = repository.exportLedgerDocument();
      candidate['assetProfiles'] = [
        {...validProfile, fieldAndValue.key: fieldAndValue.value},
      ];
      await expectLater(
        repository.replaceLedgerDocument(candidate),
        throwsFormatException,
        reason: fieldAndValue.key,
      );
    }

    expect(await repository.getAssetProfile(_asset.ticker), isNull);
    expect(await repository.getTransactions(), hasLength(1));
  });

  test('upgrades v2 ledgers and opens v5 caches without notes', () async {
    final repository = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService(const {}),
    );
    await repository.addTransaction(_buy(_asset, id: 'before-v3'));
    final v2 = repository.exportLedgerDocument()
      ..['ledgerSchemaVersion'] = 2
      ..remove('notes');
    await repository.replaceLedgerDocument(v2);
    expect(repository.exportLedgerDocument(), {
      ...v2,
      'ledgerSchemaVersion': 3,
      'notes': <dynamic>[],
    });
    final stored = jsonDecode(await storageFile.readAsString()) as Map
      ..remove('notes');
    await storageFile.writeAsString(jsonEncode(stored));
    final reopened = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService(const {}),
    );
    expect(await reopened.getNotes(), isEmpty);
    expect((await reopened.getTransactions()).single.id, 'before-v3');
  });

  test(
    'persists note assets with the note and preserves catalog entries',
    () async {
      Future<LocalJsonInvestmentRepository> open() =>
          LocalJsonInvestmentRepository.open(
            storageFile: storageFile,
            marketDataService: _FakeMarketDataService(const {}),
          );
      final repository = await open();
      await repository.addTransaction(_buy(_asset, id: 'note-test-buy'));
      final before = repository.exportLedgerDocument();

      Note note(String title, {Asset? asset}) => Note(
        id: 'research',
        asset: asset,
        date: DateTime.utc(2035, 9, 2),
        title: title,
        body: '  Plain text\nNext line  ',
        tags: const ['research'],
      );

      const fund = Asset(
        ticker: 'ETF',
        name: 'Research Fund',
        type: AssetType.etf,
        market: 'US',
        sector: '',
      );
      const linked = Asset(
        ticker: '005930',
        name: 'Samsung Electronics',
        type: AssetType.stock,
        market: 'KR',
        sector: '',
        currency: 'KRW',
      );
      final authored = note('Earnings', asset: fund);
      await repository.saveNote(
        authored,
        linkedAssets: [
          linked,
          fund,
          Asset.fromJson({
            ..._asset.toJson(),
            'ticker': _asset.ticker.toLowerCase(),
            'name': 'Provider override',
          }),
        ],
      );
      expect((await repository.getNotes()).single.toJson(), authored.toJson());
      final withAssets = repository.exportLedgerDocument();
      expect(
        withAssets['assets'],
        unorderedEquals([_asset.toJson(), fund.toJson(), linked.toJson()]),
      );
      await expectLater(
        repository.saveNote(
          note('Invalid'),
          linkedAssets: [
            Asset.fromJson({...fund.toJson(), 'ticker': ' bad '}),
          ],
        ),
        throwsFormatException,
      );
      expect((await open()).exportLedgerDocument(), withAssets);
      expect(
        (await repository.searchAssets('sAmSuNg')).single.ticker,
        '005930',
      );
      final edited = note('Review');
      await repository.saveNote(edited);

      final reopened = await open();
      expect((await reopened.getNotes()).single.toJson(), edited.toJson());
      expect(reopened.exportLedgerDocument(), {
        ...before,
        'assets': withAssets['assets'],
        'notes': [edited.toJson()],
      });
      await reopened.deleteNote(edited.id);
      expect((await open()).exportLedgerDocument(), {
        ...before,
        'assets': withAssets['assets'],
      });
    },
  );

  test('reads legacy v1 ledgers and rejects profiles in them', () async {
    final repository = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService(const {}),
    );
    await repository.addTransaction(_buy(_asset, id: 'legacy-ledger-buy'));
    final legacy = repository.exportLedgerDocument()
      ..['ledgerSchemaVersion'] = 1
      ..remove('assetProfiles')
      ..remove('notes');

    await repository.replaceLedgerDocument(legacy);
    expect(await repository.getAssetProfile(_asset.ticker), isNull);

    legacy['assetProfiles'] = <dynamic>[];
    await expectLater(
      repository.replaceLedgerDocument(legacy),
      throwsFormatException,
    );
  });

  test('serializes concurrent profile and transaction mutations', () async {
    final repository = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService(const {}),
    );
    await repository.addTransaction(_buy(_asset, id: 'initial-buy'));

    await Future.wait([
      repository.saveAssetProfile(
        assetTicker: _asset.ticker,
        nameOverride: 'Serialized profile',
        sectorOverride: null,
        memo: 'Kept with transaction.',
      ),
      repository.addTransaction(_buy(_asset, id: 'concurrent-buy')),
    ]);

    expect(await repository.getTransactions(), hasLength(2));
    expect(
      (await repository.getAssetProfile(_asset.ticker))?.nameOverride,
      'Serialized profile',
    );
  });

  test(
    'rejects duplicate transaction IDs without changing the ledger',
    () async {
      final repository = await LocalJsonInvestmentRepository.open(
        storageFile: storageFile,
        marketDataService: _FakeMarketDataService(const {}),
      );
      await repository.addTransaction(_buy(_asset, id: 'duplicate-buy'));

      await expectLater(
        repository.addTransaction(_buy(_asset, id: 'duplicate-buy')),
        throwsStateError,
      );
      await repository.saveAssetProfile(
        assetTicker: _asset.ticker,
        nameOverride: 'Queue recovered',
        sectorOverride: null,
        memo: '',
      );

      expect(await repository.getTransactions(), hasLength(1));
      expect(
        (await repository.getAssetProfile(_asset.ticker))?.nameOverride,
        'Queue recovered',
      );
    },
  );

  test('rejects malformed required server ledger collections', () async {
    final repository = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService(const {}),
    );
    await repository.addTransaction(_buy(_asset, id: 'kept-buy'));
    final malformed = repository.exportLedgerDocument();
    malformed['transactions'] = <String, dynamic>{};

    await expectLater(
      repository.replaceLedgerDocument(malformed),
      throwsFormatException,
    );

    expect((await repository.getTransactions()).single.id, 'kept-buy');
  });

  test('refresh persists portfolio quote and daily change', () async {
    final repository = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService({
        'PORT': const MarketQuote(
          symbol: 'PORT',
          price: 130,
          dayChangePercent: 0.025,
        ),
      }),
    );
    await repository.addTransaction(_buy(_asset, id: 'quote-buy'));

    final refreshed = await repository.refresh();

    expect(refreshed.holdings.single.latestPrice, 130);
    expect(refreshed.holdings.single.dayChangePercent, 0.025);
    final decoded = await _readJson(storageFile);
    expect(decoded['marketPrices'], {'PORT': 130.0});
    expect(decoded['marketDayChanges'], {'PORT': 0.025});
    _expectPortfolioOnlyKeys(decoded);

    final reopened = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService(const {}),
    );
    expect((await reopened.getSnapshot()).holdings.single.latestPrice, 130);
  });

  test(
    'total return replays net trade P&L and income after reopening',
    () async {
      const krwStock = Asset(
        ticker: 'KRW-RETURN',
        name: 'Return Stock',
        type: AssetType.stock,
        market: 'KR',
        sector: '',
        currency: 'KRW',
      );
      const usdStock = Asset(
        ticker: 'USD-INCOME',
        name: 'Income Stock',
        type: AssetType.stock,
        market: 'US',
        sector: '',
        currency: 'USD',
      );
      const krwCash = Asset(
        ticker: 'KRW',
        name: 'KRW',
        type: AssetType.cash,
        market: 'KR',
        sector: 'Cash',
        currency: 'KRW',
      );
      const marketData = _FakeMarketDataService({
        'KRW-RETURN': MarketQuote(
          symbol: 'KRW-RETURN',
          price: 16000,
          currency: 'KRW',
        ),
      }, usdRate: 1500);
      Future<LocalJsonInvestmentRepository> open() =>
          LocalJsonInvestmentRepository.open(
            storageFile: storageFile,
            marketDataService: marketData,
          );

      final repository = await open();
      final records = [
        (TransactionType.deposit, krwCash, 1.0, 100000.0, 0.0, 0.0),
        (TransactionType.buy, krwStock, 4.0, 10000.0, 1500.0, 500.0),
        (TransactionType.sell, krwStock, 2.0, 15000.0, 700.0, 300.0),
        (TransactionType.dividend, usdStock, 1.0, 5.0, 1.0, 1.0),
        (TransactionType.interest, krwCash, 1.0, 250.0, 0.0, 0.0),
        (TransactionType.fee, krwCash, 1.0, 100.0, 0.0, 0.0),
        (TransactionType.tax, krwCash, 1.0, 50.0, 0.0, 0.0),
        (TransactionType.withdrawal, krwCash, 1.0, 10000.0, 0.0, 0.0),
      ];
      for (final (index, (type, asset, quantity, price, fees, tax))
          in records.indexed) {
        await repository.addTransaction(
          TransactionRecord(
            id: 'return-$index',
            type: type,
            asset: asset,
            date: DateTime.utc(2026, 1, index + 1),
            quantity: quantity,
            price: price,
            fees: fees,
            tax: tax,
            memo: '',
          ),
        );
      }

      // The sale price and the initial 1,375 rate are used before refresh.
      expect((await repository.getSnapshot()).totalReturn, 21225);
      final refreshed = await repository.refresh();
      repository.close();
      final reopened = await open();
      addTearDown(reopened.close);
      for (final snapshot in [refreshed, await reopened.getSnapshot()]) {
        // Remaining basis is 21,000. Sale proceeds are 29,000 after charges.
        expect(snapshot.unrealizedGainLoss, 11000);
        expect(snapshot.realizedGainLoss, 8000);
        expect(snapshot.netIncomeByCurrency, {'KRW': 100.0, 'USD': 3.0});
        // 11,000 + 8,000 + (3 × 1,500) + 250 - 100 - 50.
        expect(snapshot.totalReturn, 23600);
      }
    },
  );

  test('refresh persists market indicators from the provider', () async {
    final repository = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _IndicatorMarketDataService(),
    );
    await repository.addTransaction(_buy(_asset, id: 'indicator-buy'));

    await repository.refresh();

    final indicators = await repository.getMarketIndicators();
    expect(indicators.single.id, 'SP500');
    final decoded = await _readJson(storageFile);
    expect(
      (decoded['marketIndicators'] as List<dynamic>).single,
      containsPair('source', 'yfinance'),
    );
  });

  test(
    'Toss fetch timestamps survive reopening and age independently of observations',
    () async {
      final fetchedAt = DateTime.now().toUtc();
      final repository = await LocalJsonInvestmentRepository.open(
        storageFile: storageFile,
        marketDataService: _IndicatorMarketDataService(
          tossFetchedAt: fetchedAt,
        ),
      );
      await repository.addTransaction(_buy(_asset, id: 'usd-buy'));
      await repository.refresh();

      final decoded = await _readJson(storageFile);
      final fxJson = decoded['exchangeRatesFreshness'] as Map<String, dynamic>;
      final indicatorJson =
          (decoded['marketIndicators'] as List<dynamic>).single
              as Map<String, dynamic>;
      for (final json in [fxJson, indicatorJson]) {
        expect(json['asOf'], isNull);
        expect(json['fetchedAt'], fetchedAt.toIso8601String());
      }

      final reopened = await LocalJsonInvestmentRepository.open(
        storageFile: storageFile,
        marketDataService: _FailingMarketDataService(),
      );
      final boundary = fetchedAt.add(const Duration(days: 3));
      final expired = boundary.add(const Duration(seconds: 1));
      for (final repo in [repository, reopened]) {
        final indicator = (await repo.getMarketIndicators()).single;
        final snapshot = await repo.getSnapshot();
        expect(snapshot.holdings.single.asset.currency, 'USD');
        expect(snapshot.fxFreshness.asOf, isNull);
        expect(snapshot.fxFreshness.fetchedAt, fetchedAt);
        expect(indicator.asOf, isNull);
        expect(indicator.fetchedAt, fetchedAt);
        expect(indicator.isFreshAt(boundary), isTrue);
        expect(indicator.isFreshAt(expired), isFalse);
        expect(snapshot.hasStaleValuationAt(boundary), isFalse);
        expect(snapshot.hasStaleValuationAt(expired), isTrue);
      }
    },
  );

  test('category refresh requests only matching current holdings', () async {
    final marketData = _TrackingMarketDataService();
    final repository = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: marketData,
    );
    await repository.addTransaction(_buy(_asset, id: 'stock-buy'));
    await repository.addTransaction(
      _buy(_cryptoAsset, id: 'crypto-buy', price: 50000000),
    );

    await repository.refreshMarketData(
      categories: const {MarketDataCategory.crypto},
    );

    expect(marketData.requestedTickers, ['KRW-TEST']);
    expect(marketData.includeExchangeRates, isFalse);
    expect(marketData.includeIndices, isFalse);
  });

  test('refresh excludes positions that have been fully sold', () async {
    final marketData = _TrackingMarketDataService();
    final repository = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: marketData,
    );
    await repository.addTransaction(_buy(_asset, id: 'stock-buy'));
    await repository.addTransaction(
      TransactionRecord(
        id: 'stock-sell',
        asset: _asset,
        side: TransactionSide.sell,
        date: DateTime.utc(2025, 2, 1),
        quantity: 2,
        price: 110,
        fees: 0,
        tax: 0,
        memo: 'Close the position.',
      ),
    );
    await repository.addTransaction(
      _buy(_cryptoAsset, id: 'crypto-buy', price: 50000000),
    );

    await repository.refreshMarketData();

    expect(marketData.requestedTickers, ['KRW-TEST']);
    expect(marketData.includeIndices, isTrue);
  });

  test('uses the newest dated trade as the fallback holding price', () async {
    final repository = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService(const {}),
    );
    await repository.addTransaction(
      _buy(_asset, id: 'newer-buy', date: DateTime.utc(2025, 2, 1), price: 130),
    );
    await repository.addTransaction(
      _buy(
        _asset,
        id: 'older-buy-added-later',
        date: DateTime.utc(2025, 1, 1),
        price: 90,
      ),
    );
    await repository.addTransaction(
      TransactionRecord(
        id: 'later-dividend',
        asset: _asset,
        type: TransactionType.dividend,
        date: DateTime.utc(2025, 3, 1),
        quantity: 4,
        price: 1.25,
        fees: 0,
        tax: 0,
        memo: 'Dividend must not become the market price.',
      ),
    );

    final snapshot = await repository.getSnapshot();

    expect(snapshot.holdings.single.latestPrice, 130);
  });

  test(
    'failed refresh returns the cached portfolio without rewriting it',
    () async {
      final repository = await LocalJsonInvestmentRepository.open(
        storageFile: storageFile,
        marketDataService: _FakeMarketDataService({
          'PORT': const MarketQuote(
            symbol: 'PORT',
            price: 130,
            dayChangePercent: 0.025,
          ),
        }),
      );
      await repository.addTransaction(_buy(_asset, id: 'cached-buy'));
      await repository.refresh();
      final persistedBefore = await storageFile.readAsString();

      final reopened = await LocalJsonInvestmentRepository.open(
        storageFile: storageFile,
        marketDataService: _FailingMarketDataService(),
      );
      final snapshot = await reopened.refresh();

      expect(snapshot.holdings.single.latestPrice, 130);
      expect(snapshot.refreshOutcome?.status, DataFreshnessStatus.failed);
      expect(snapshot.priceFreshness.status, DataFreshnessStatus.failed);
      expect(await storageFile.readAsString(), persistedBefore);
    },
  );
}

const _asset = Asset(
  ticker: 'PORT',
  name: 'Portfolio Asset',
  type: AssetType.stock,
  market: 'US',
  sector: 'Testing',
);

const _cryptoAsset = Asset(
  ticker: 'KRW-TEST',
  name: 'Test Crypto',
  type: AssetType.crypto,
  market: 'Upbit',
  sector: 'Testing',
  currency: 'KRW',
);

TransactionRecord _buy(
  Asset asset, {
  required String id,
  DateTime? date,
  double price = 100,
}) {
  return TransactionRecord(
    id: id,
    asset: asset,
    side: TransactionSide.buy,
    date: date ?? DateTime.utc(2025, 1, 2),
    quantity: 2,
    price: price,
    fees: 0,
    tax: 0,
    memo: 'Portfolio buy',
  );
}

Future<Map<String, dynamic>> _readJson(File file) async {
  return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
}

void _expectPortfolioOnlyKeys(Map<String, dynamic> json) {
  expect(json, isNot(contains('quantScores')));
  expect(json, isNot(contains('priceCandles')));
  expect(json, isNot(contains('watchlist')));
  expect(json, isNot(contains('unknownFutureFeature')));
}

class _FakeMarketDataService extends MarketDataService {
  const _FakeMarketDataService(this.quotes, {this.usdRate = 1375});

  final Map<String, MarketQuote> quotes;
  final double usdRate;

  @override
  Future<MarketDataSnapshot> fetchSnapshot(
    Iterable<Asset> assets, {
    bool includeExchangeRates = true,
    bool includeIndices = false,
  }) async {
    return MarketDataSnapshot(
      quotes: quotes,
      exchangeRates: {'KRW': 1, 'USD': usdRate},
      exchangeRatesFreshness: const DataFreshness(
        source: 'test-cache',
        status: DataFreshnessStatus.fresh,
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
      source: 'test-cache',
    );
  }
}

class _FailingMarketDataService extends MarketDataService {
  @override
  Future<MarketDataSnapshot> fetchSnapshot(
    Iterable<Asset> assets, {
    bool includeExchangeRates = true,
    bool includeIndices = false,
  }) async {
    throw const MarketDataException('Test provider unavailable');
  }

  @override
  Future<AssetPriceHistory> fetchHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) async {
    throw const MarketDataException('Test provider unavailable');
  }
}

class _IndicatorMarketDataService extends MarketDataService {
  _IndicatorMarketDataService({this.tossFetchedAt});

  final DateTime? tossFetchedAt;
  @override
  Future<MarketDataSnapshot> fetchSnapshot(
    Iterable<Asset> assets, {
    bool includeExchangeRates = true,
    bool includeIndices = false,
  }) async {
    final fetchedAt = tossFetchedAt;
    final source = fetchedAt == null ? 'yfinance' : 'toss';
    final asOf = fetchedAt == null ? DateTime.utc(2026, 7, 28) : null;
    return MarketDataSnapshot(
      quotes: {
        'PORT': MarketQuote(
          symbol: 'PORT',
          price: 130,
          marketTime: fetchedAt ?? asOf,
        ),
      },
      exchangeRates: const {'KRW': 1, 'USD': 1380},
      marketIndicators: [
        MarketIndicator(
          id: fetchedAt == null ? 'SP500' : 'KOSPI',
          label: fetchedAt == null ? 'S&P 500' : 'KOSPI',
          value: 6400,
          dayChangePercent: 0.005,
          source: source,
          asOf: asOf,
          fetchedAt: fetchedAt,
        ),
      ],
      source: source,
      exchangeRatesFreshness: DataFreshness(
        asOf: asOf,
        fetchedAt: fetchedAt,
        source: source,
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
      source: 'yfinance',
    );
  }
}

class _TrackingMarketDataService extends MarketDataService {
  List<String> requestedTickers = const [];
  bool? includeExchangeRates;
  bool? includeIndices;

  @override
  Future<MarketDataSnapshot> fetchSnapshot(
    Iterable<Asset> assets, {
    bool includeExchangeRates = true,
    bool includeIndices = false,
  }) async {
    requestedTickers = assets.map((asset) => asset.ticker).toList();
    this.includeExchangeRates = includeExchangeRates;
    this.includeIndices = includeIndices;
    return const MarketDataSnapshot(quotes: {}, exchangeRates: {'KRW': 1});
  }

  @override
  Future<AssetPriceHistory> fetchHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) async {
    requestedTickers = [asset.ticker];
    return AssetPriceHistory.unavailable(asset: asset, range: range);
  }
}

class _PerformanceMarketService extends _FakeMarketDataService {
  _PerformanceMarketService() : super(const {});
  final requests = <({DateTime start, List<String> tickers})>[];

  @override
  Future<PerformanceMarketHistory> fetchPerformanceMarketHistory(
    List<Asset> assets, {
    required DateTime start,
  }) async {
    requests.add((start: start, tickers: assets.map((a) => a.ticker).toList()));
    return PerformanceMarketHistory(
      closes: const {},
      usdKrw: [(date: DateTime.utc(2020), close: 1400)],
      benchmarks: const {},
    );
  }
}
