import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/local_json_investment_repository.dart';
import 'package:portfolio_journal/repositories/durable_json_file.dart';
import 'package:portfolio_journal/services/market_data_service.dart';

const asset = Asset(
  ticker: 'TEST.KS',
  name: 'Test',
  type: AssetType.stock,
  market: 'KR',
  sector: 'Testing',
  currency: 'KRW',
);
TransactionRecord buy() => TransactionRecord(
  id: 'buy',
  asset: asset,
  type: TransactionType.buy,
  date: DateTime.utc(2026),
  quantity: 0.5,
  price: 62.1,
  fees: 0,
  tax: 0,
  memo: 'Synthetic execution',
);

void main() {
  late Directory directory;
  late File file;
  late LocalJsonInvestmentRepository repository;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('ledger_boundaries_');
    file = File('${directory.path}/ledger.json');
    repository = await LocalJsonInvestmentRepository.open(
      storageFile: file,
      marketDataService: _Quotes(),
    );
    await repository.addTransaction(buy());
  });
  tearDown(() async {
    repository.close();
    await directory.delete(recursive: true);
  });

  test(
    'current fractional prices survive add, export, and reopen unchanged',
    () async {
      expect((await repository.getTransactions()).single.price, 62.1);
      final reopened = await LocalJsonInvestmentRepository.open(
        storageFile: file,
        marketDataService: _Quotes(),
      );
      expect((await reopened.getTransactions()).single.price, 62.1);
      reopened.close();
    },
  );

  test(
    'rejects an unsupported local schema without promoting a valid backup',
    () async {
      final current = await file.readAsString();
      final previous = File('${file.path}.previous');
      await previous.writeAsString(current);
      final document = jsonDecode(current) as Map<String, dynamic>;

      for (final version in [4, null, 6]) {
        if (version == null) {
          document.remove('schemaVersion');
        } else {
          document['schemaVersion'] = version;
        }
        final bytes = utf8.encode(jsonEncode(document));
        await file.writeAsBytes(bytes);

        await expectLater(
          LocalJsonInvestmentRepository.open(
            storageFile: file,
            marketDataService: _Quotes(),
          ),
          throwsFormatException,
        );
        expect(await file.readAsBytes(), bytes);
        expect(await previous.readAsString(), current);
        expect(await File('${file.path}.rejected').exists(), isFalse);
      }
    },
  );

  test('exports and journal tags cannot mutate stored records', () async {
    final tags = ['original'];
    final journal = TradeJournalEntry(
      id: 'journal',
      transactionId: 'buy',
      asset: asset,
      side: TransactionType.buy,
      date: DateTime.utc(2026),
      memo: '',
      investmentRationale: '',
      postTradeEvaluation: '',
      tags: tags,
    );
    await repository.saveEntry(journal);
    tags.add('external');
    final exported = repository.exportLedgerDocument();
    (exported['cashBalances'] as Map)['KRW'] = 123456.0;
    ((exported['journalEntries'] as List).first['tags'] as List).add('export');
    expect((await repository.getEntries()).single.tags, ['original']);
    expect(
      (repository.exportLedgerDocument()['cashBalances'] as Map)['KRW'],
      0,
    );
  });

  final corruptions = <String, void Function(Map<String, dynamic>)>{
    'missing transactions': (row) => row.remove('transactions'),
    'mixed transactions': (row) => (row['transactions'] as List).add('bad'),
    'duplicate asset': (row) =>
        (row['assets'] as List).add((row['assets'] as List).first),
    'wrong policy': (row) => row['calculationPolicyVersion'] = 'unknown',
    'wrong base': (row) => row['baseCurrency'] = 'USD',
    'nonintegral schema': (row) => row['schemaVersion'] = 5.1,
    'invalid cash': (row) => (row['cashBalances'] as Map)['KRW'] = 'bad',
    'invalid sync': (row) => row['syncMetadata'] = {},
  };
  for (final entry in corruptions.entries) {
    test(
      'rejects current corruption without rewriting: ${entry.key}',
      () async {
        final row =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        entry.value(row);
        final damaged = File('${directory.path}/damaged.json');
        final bytes = jsonEncode(row);
        await damaged.writeAsString(bytes);
        await expectLater(
          LocalJsonInvestmentRepository.open(
            storageFile: damaged,
            marketDataService: _Quotes(),
          ),
          throwsFormatException,
        );
        expect(await damaged.readAsString(), bytes);
      },
    );
  }

  test('stale nested labels do not replace catalog identity', () async {
    final document = repository.exportLedgerDocument();
    (document['transactions'] as List).first['asset']['name'] = 'Stale';
    await repository.replaceLedgerDocument(document);
    expect(repository.allAssets.single.name, 'Test');
    expect((await repository.getTransactions()).single.asset.name, 'Test');
  });

  test('failed refresh publishes neither memory nor disk changes', () async {
    final before = await file.readAsString();
    final withFault = await LocalJsonInvestmentRepository.open(
      storageFile: file,
      marketDataService: _Quotes(),
      writeCheckpoint: (step) async {
        if (step == JsonWriteStep.beforeReplace) {
          throw const FileSystemException('injected');
        }
      },
    );
    await expectLater(withFault.refresh(), throwsA(isA<FileSystemException>()));
    expect((await withFault.getSnapshot()).holdings.single.latestPrice, 62.1);
    expect(await file.readAsString(), before);
    withFault.close();
  });
}

class _Quotes extends MarketDataService {
  @override
  Future<MarketDataSnapshot> fetchSnapshot(
    Iterable<Asset> assets, {
    bool includeExchangeRates = true,
    bool includeIndices = false,
  }) async => MarketDataSnapshot(
    quotes: {
      'TEST.KS': MarketQuote(
        symbol: 'TEST.KS',
        price: 100,
        currency: 'KRW',
        marketTime: DateTime.utc(2026, 10),
      ),
    },
    exchangeRates: {'KRW': 1, 'USD': 1400},
  );
  @override
  Future<AssetPriceHistory> fetchHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) async => AssetPriceHistory.unavailable(asset: asset, range: range);
}
