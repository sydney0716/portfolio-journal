import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/asset.dart';
import 'package:portfolio_journal/widgets/asset_picker.dart';

import '../support/mock_investment_repository.dart';

void main() {
  testWidgets('debounces requests and ignores stale results', (tester) async {
    final repository = _SearchRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AssetPicker(repository: repository)),
      ),
    );
    final search = find.byType(TextField);
    await tester.enterText(search, 'A');
    await tester.pump(const Duration(milliseconds: 299));
    expect(repository.lookups, isEmpty);
    await tester.enterText(search, 'AA');
    await tester.pump(const Duration(milliseconds: 300));
    expect(repository.lookups.keys, ['AA']);
    await tester.enterText(search, 'ZZ');
    await tester.pump(const Duration(milliseconds: 300));
    expect(repository.lookups.keys, ['AA', 'ZZ']);
    repository.lookups['ZZ']!.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('No results'), findsOneWidget);

    repository.lookups['AA']!.complete([
      const Asset(
        ticker: 'AA',
        name: 'Alcoa',
        type: AssetType.stock,
        market: 'US',
        sector: '',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('No results'), findsOneWidget);
    expect(find.text('Alcoa'), findsNothing);

    await tester.enterText(search, 'AAPL');
    await tester.pump(const Duration(milliseconds: 300));
    repository.lookups['AAPL']!.complete([
      const Asset(
        ticker: 'AAPL',
        name: 'Apple Inc.',
        type: AssetType.stock,
        market: 'US',
        sector: 'Technology',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('AAPL US'), findsOneWidget);
  });
}

class _SearchRepository extends MockInvestmentRepository {
  _SearchRepository() : super.seeded();

  final lookups = <String, Completer<List<Asset>>>{};

  @override
  Future<List<Asset>> searchMarketAssets(String query) =>
      (lookups[query] = Completer<List<Asset>>()).future;
}
