import 'dart:convert';
import 'dart:io';

import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/local_json_investment_repository.dart';
import 'package:portfolio_journal/services/market_data_service.dart';
import 'package:flutter_test/flutter_test.dart';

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

  for (final legacyVersion in [1, 2, 3, 4]) {
    test(
      'migrates a combined schema v$legacyVersion store to v5 idempotently',
      () async {
        final asset = _asset;
        final transaction = _buy(asset, id: 'legacy-buy');
        final entry = TradeJournalEntry(
          id: 'legacy-journal',
          transactionId: transaction.id,
          asset: asset,
          side: TransactionSide.buy,
          date: DateTime.utc(2025, 1, 2),
          memo: 'Keep this memo.',
          investmentRationale: 'Keep this rationale.',
          postTradeEvaluation: 'Keep this evaluation.',
          tags: const ['legacy', 'portfolio'],
        );
        final legacy = _legacyJson(
          schemaVersion: legacyVersion,
          assets: [asset],
          transactions: [transaction],
          journalEntries: [entry],
        );
        legacy.addAll({
          'quantScores': {'malformed': true},
          'priceCandles': 42,
          'watchlist': [
            'malformed',
            {'asset': null},
          ],
          'externalAccountImports': 'malformed',
          'unknownFutureFeature': {
            'nested': [Object().toString()],
          },
        });
        await storageFile.writeAsString(jsonEncode(legacy));

        final repository = await LocalJsonInvestmentRepository.open(
          storageFile: storageFile,
          marketDataService: _FakeMarketDataService(const {}),
        );

        expect(repository.allAssets.map((asset) => asset.ticker), ['PORT']);
        expect((await repository.getTransactions()).single.id, transaction.id);
        expect((await repository.getEntries()).single.memo, 'Keep this memo.');
        final snapshot = await repository.getSnapshot();
        expect(snapshot.holdings.single.asset.ticker, 'PORT');
        expect(snapshot.holdings.single.quantity, 2);
        expect(snapshot.cashBalances, {'KRW': 500000, 'USD': 9800});
        expect(snapshot.exchangeRates, {'KRW': 1, 'USD': 1400});

        final migrated = await _readJson(storageFile);
        expect(migrated['schemaVersion'], 5);
        expect(migrated['assetProfiles'], isEmpty);
        expect(migrated['marketPrices'], {'PORT': 125.0});
        expect(migrated['marketDayChanges'], {'PORT': 0.01});
        expect(migrated['syncMetadata']['localStoreId'], 'legacy-test-store');
        _expectPortfolioOnlyKeys(migrated);

        final persistedOnce = await storageFile.readAsString();
        final reopened = await LocalJsonInvestmentRepository.open(
          storageFile: storageFile,
          marketDataService: _FakeMarketDataService(const {}),
        );
        expect((await reopened.getTransactions()).single.id, 'legacy-buy');
        expect(await storageFile.readAsString(), persistedOnce);
      },
    );
  }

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
      expect(ledger['ledgerSchemaVersion'], 2);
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

  test('reads legacy v1 ledgers and rejects profiles in them', () async {
    final repository = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService(const {}),
    );
    await repository.addTransaction(_buy(_asset, id: 'legacy-ledger-buy'));
    final legacy = repository.exportLedgerDocument()
      ..['ledgerSchemaVersion'] = 1
      ..remove('assetProfiles');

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

  test('keeps the existing holdings-to-ledger migration idempotent', () async {
    final legacyHolding = Holding(
      asset: _asset,
      quantity: 7,
      averagePrice: 100,
      latestPrice: 125,
      dayChangePercent: 0.01,
    );
    final sell = TransactionRecord(
      id: 'legacy-sell',
      asset: _asset,
      side: TransactionSide.sell,
      date: DateTime.utc(2025, 2, 1),
      quantity: 5,
      price: 120,
      fees: 0,
      tax: 0,
      memo: 'Legacy sell',
    );
    final legacy = _legacyJson(
      schemaVersion: 2,
      assets: [_asset],
      holdings: [legacyHolding],
      transactions: [sell],
    );
    legacy['cashBalancesAreOpeningBalances'] = false;
    await storageFile.writeAsString(jsonEncode(legacy));

    final repository = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService(const {}),
    );

    final transactions = await repository.getTransactions();
    expect(
      transactions.where(
        (transaction) => transaction.id == 'legacy-opening:PORT',
      ),
      hasLength(1),
    );
    expect((await repository.getSnapshot()).holdings.single.quantity, 7);

    final firstMigration = await storageFile.readAsString();
    final reopened = await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService(const {}),
    );
    expect(
      (await reopened.getTransactions()).where(
        (transaction) => transaction.id == 'legacy-opening:PORT',
      ),
      hasLength(1),
    );
    expect(await storageFile.readAsString(), firstMigration);
  });

  test('normalizes legacy zero and implausible daily changes', () async {
    final legacy = _legacyJson(
      schemaVersion: 2,
      assets: [_asset],
      transactions: [_buy(_asset, id: 'daily-change-buy')],
    );
    legacy['marketDayChanges'] = {
      'PORT': 0,
      'VALID': 0.012,
      'IMPLAUSIBLE': 4.848,
    };
    await storageFile.writeAsString(jsonEncode(legacy));

    await LocalJsonInvestmentRepository.open(
      storageFile: storageFile,
      marketDataService: _FakeMarketDataService(const {}),
    );

    final migrated = await _readJson(storageFile);
    expect(migrated['marketDayChanges'], {'VALID': 0.012});
    expect(migrated['schemaVersion'], 5);
  });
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

Map<String, dynamic> _legacyJson({
  required int schemaVersion,
  required List<Asset> assets,
  List<Holding> holdings = const [],
  List<TransactionRecord> transactions = const [],
  List<TradeJournalEntry> journalEntries = const [],
}) {
  return {
    'schemaVersion': schemaVersion,
    'calculationPolicyVersion': 'legacy-policy',
    'syncMetadata': {
      'localStoreId': 'legacy-test-store',
      'revision': 7,
      'createdAt': DateTime.utc(2025).toIso8601String(),
      'updatedAt': DateTime.utc(2025, 1, 3).toIso8601String(),
    },
    'baseCurrency': 'KRW',
    'cashBalances': {'KRW': 500000, 'USD': 10000},
    'cashBalancesAreOpeningBalances': true,
    'exchangeRates': {'KRW': 1, 'USD': 1400},
    'exchangeRatesFreshness': {
      'asOf': DateTime.utc(2025, 1, 3).toIso8601String(),
      'source': 'legacy-cache',
      'status': 'fresh',
    },
    'marketPrices': {'PORT': 125},
    'marketDayChanges': {'PORT': 0.01},
    'lastRefresh': DateTime.utc(2025, 1, 3).toIso8601String(),
    'assets': [for (final asset in assets) asset.toJson()],
    'holdings': [for (final holding in holdings) holding.toJson()],
    'transactions': [
      for (final transaction in transactions) transaction.toJson(),
    ],
    'journalEntries': [for (final entry in journalEntries) entry.toJson()],
    'marketIndicators': [
      const MarketIndicator(
        id: 'USD_KRW',
        label: 'USD/KRW',
        value: 1400,
        dayChangePercent: 0.001,
        type: MarketIndicatorType.exchangeRate,
        source: 'legacy-cache',
      ).toJson(),
    ],
  };
}

Future<Map<String, dynamic>> _readJson(File file) async {
  return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
}

void _expectPortfolioOnlyKeys(Map<String, dynamic> json) {
  expect(json, isNot(contains('quantScores')));
  expect(json, isNot(contains('priceCandles')));
  expect(json, isNot(contains('watchlist')));
  expect(json, isNot(contains('externalAccountImports')));
  expect(json, isNot(contains('unknownFutureFeature')));
}

class _FakeMarketDataService implements MarketDataService {
  const _FakeMarketDataService(this.quotes);

  final Map<String, MarketQuote> quotes;

  @override
  Future<Map<String, MarketQuote>> fetchQuotes(Iterable<String> symbols) async {
    return quotes;
  }

  @override
  Future<MarketDataSnapshot> fetchSnapshot(
    Iterable<Asset> assets, {
    bool includeExchangeRates = true,
    bool includeIndices = false,
  }) async {
    return MarketDataSnapshot(
      quotes: quotes,
      exchangeRates: const {'KRW': 1, 'USD': 1375},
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

class _FailingMarketDataService implements MarketDataService {
  @override
  Future<Map<String, MarketQuote>> fetchQuotes(Iterable<String> symbols) async {
    throw const MarketDataException('Test provider unavailable');
  }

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

class _IndicatorMarketDataService implements MarketDataService {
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
      quotes: const {'PORT': MarketQuote(symbol: 'PORT', price: 130)},
      exchangeRates: const {'KRW': 1, 'USD': 1380},
      marketIndicators: [
        MarketIndicator(
          id: 'SP500',
          label: 'S&P 500',
          value: 6400,
          dayChangePercent: 0.005,
          source: 'yfinance',
          asOf: DateTime.utc(2026, 7, 28),
        ),
      ],
      source: 'yfinance',
      exchangeRatesFreshness: DataFreshness(
        asOf: DateTime.utc(2026, 7, 28),
        source: 'yfinance',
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

class _TrackingMarketDataService implements MarketDataService {
  List<String> requestedTickers = const [];
  bool? includeExchangeRates;
  bool? includeIndices;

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
