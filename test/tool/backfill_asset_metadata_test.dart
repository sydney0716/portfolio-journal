import 'package:flutter_test/flutter_test.dart';

import '../../tool/backfill_asset_metadata.dart';

void main() {
  test('backfill updates asset metadata throughout the ledger', () {
    final ledger = _ledger();
    final result = applyAssetMetadataBackfill(ledger, [
      AssetMetadataPatch.fromJson('AAPL', const {
        'name': 'Apple Inc.',
        'sector': 'Technology',
        'market': 'US',
        'currency': 'USD',
        'type': 'stock',
      }),
    ]);

    expect(result.missingTickers, isEmpty);
    expect(result.changedOccurrenceCounts, {'AAPL': 3});

    final assets = result.ledger['assets'] as List<dynamic>;
    expect((assets.first as Map<String, dynamic>)['name'], 'Apple Inc.');
    expect((assets.first as Map<String, dynamic>)['sector'], 'Technology');

    final transactions = result.ledger['transactions'] as List<dynamic>;
    final transactionAsset =
        (transactions.first as Map<String, dynamic>)['asset']
            as Map<String, dynamic>;
    expect(transactionAsset['name'], 'Apple Inc.');
    expect(transactionAsset['sector'], 'Technology');

    final entries = result.ledger['journalEntries'] as List<dynamic>;
    final journalAsset =
        (entries.first as Map<String, dynamic>)['asset']
            as Map<String, dynamic>;
    expect(journalAsset['name'], 'Apple Inc.');
    expect(journalAsset['sector'], 'Technology');

    final originalAsset =
        (ledger['assets'] as List<dynamic>).first as Map<String, dynamic>;
    expect(originalAsset['sector'], 'Unknown');
  });

  test('backfill reports metadata tickers that are not in the ledger', () {
    final result = applyAssetMetadataBackfill(_ledger(), [
      AssetMetadataPatch.fromJson('MSFT', const {'sector': 'Technology'}),
    ]);

    expect(result.changes, isEmpty);
    expect(result.missingTickers, ['MSFT']);
  });

  test('template includes only missing sectors by default', () {
    final template = buildAssetMetadataTemplate(_ledgerWithMixedSectors());

    expect(template.keys, ['AAPL', 'SPY']);
    expect(template['AAPL']!['sector'], 'Unknown');
    expect(template['SPY']!['sector'], 'Other');
  });

  test('template can include all assets', () {
    final template = buildAssetMetadataTemplate(
      _ledgerWithMixedSectors(),
      includeAllAssets: true,
    );

    expect(template.keys, ['AAPL', 'MSFT', 'SPY']);
  });
}

Map<String, dynamic> _ledger() {
  return {
    'assets': [_asset('AAPL', name: 'Apple', sector: 'Unknown')],
    'transactions': [
      {
        'id': 'buy-aapl',
        'asset': _asset('AAPL', name: 'Apple', sector: 'Unknown'),
      },
    ],
    'journalEntries': [
      {
        'id': 'journal-aapl',
        'asset': _asset('AAPL', name: 'Apple', sector: 'Unknown'),
      },
    ],
  };
}

Map<String, dynamic> _ledgerWithMixedSectors() {
  return {
    'assets': [
      _asset('AAPL', name: 'Apple', sector: 'Unknown'),
      _asset('MSFT', name: 'Microsoft', sector: 'Technology'),
      _asset('SPY', name: 'SPDR S&P 500 ETF', sector: 'Other', type: 'etf'),
    ],
    'transactions': const [],
    'journalEntries': const [],
  };
}

Map<String, dynamic> _asset(
  String ticker, {
  required String name,
  required String sector,
  String type = 'stock',
}) {
  return {
    'ticker': ticker,
    'name': name,
    'type': type,
    'market': 'US',
    'sector': sector,
    'currency': 'USD',
  };
}
