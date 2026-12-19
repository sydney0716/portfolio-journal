import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/screens/asset_detail_screen.dart';
import 'package:portfolio_journal/screens/transactions_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/mock_investment_repository.dart';
import '../support/pump_screen.dart';
import '../transaction_test_helpers.dart';

void main() {
  testWidgets('shows an empty state when there are no ledger entries', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      TransactionsScreen(repository: _EmptyTransactionsRepository()),
    );
    await tester.pumpAndSettle();

    expect(find.text('No ledger entries yet'), findsOneWidget);
    expect(find.text('Transactions'), findsNothing);
    expect(find.text('Add entry'), findsOneWidget);
  });

  testWidgets('shows an error state when transactions cannot load', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      TransactionsScreen(repository: _FailingTransactionsRepository()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Could not load transactions'), findsOneWidget);
    expect(find.text('Technical details'), findsOneWidget);
    expect(find.text('Exception: transaction load failed'), findsNothing);
  });

  testWidgets('creates the first asset while recording the first buy', (
    tester,
  ) async {
    final repository = _BlankTransactionsRepository();
    await pumpScreen(tester, TransactionsScreen(repository: repository));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add entry'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const Key('transaction-new-asset-ticker-field')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const Key('transaction-new-asset-ticker-field')),
      'acme',
    );
    await tester.enterText(
      find.byKey(const Key('transaction-new-asset-name-field')),
      'Acme Corp',
    );
    await tester.enterText(
      find.byKey(const Key('transaction-quantity-field')),
      '2',
    );
    await tester.enterText(
      find.byKey(const Key('transaction-price-field')),
      '125.50',
    );
    await tester.tap(find.byKey(const Key('transaction-save-button')));
    await tester.pumpAndSettle();

    expect(repository.addedTransaction?.asset.ticker, 'ACME');
    expect(repository.addedTransaction?.asset.name, 'Acme Corp');
    final today = DateTime.now();
    expect(
      repository.addedTransaction?.date,
      DateTime(today.year, today.month, today.day),
    );
    expect(repository.addedTransaction?.quantity, 2);
    expect(repository.addedTransaction?.price, 125.50);
    expect(repository.allAssets.single.ticker, 'ACME');
  });

  testWidgets(
    'reports repository validation errors without losing the screen',
    (tester) async {
      await pumpScreen(
        tester,
        TransactionsScreen(repository: _RejectingTransactionsRepository()),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add entry'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('transaction-quantity-field')),
        '1',
      );
      await tester.enterText(
        find.byKey(const Key('transaction-price-field')),
        '100',
      );
      await tester.tap(find.byKey(const Key('transaction-save-button')));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Could not save ledger entry'),
        findsOneWidget,
      );
      expect(find.text('No ledger entries yet'), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const Key('transaction-quantity-field')),
            )
            .controller!
            .text,
        '1',
      );
      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const Key('transaction-price-field')),
            )
            .controller!
            .text,
        '100',
      );
    },
  );

  testWidgets('transaction table shows asset names and amounts for all types', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      TransactionsScreen(repository: _AmountTransactionsRepository()),
      size: const Size(1280, 900),
    );
    await tester.pumpAndSettle();

    final table = tester.widget<DataTable>(find.byType(DataTable));
    expect(table.columns.map((column) => (column.label as Text).data), [
      'Date',
      'Type',
      'Asset',
      'Qty',
      'Price',
      'Amount',
      'P&L',
    ]);
    final rowValues = {
      for (final row in table.rows)
        (row.cells[1].child as Text).data: [
          for (final cell in row.cells.take(6))
            switch (cell.child) {
              Semantics(child: InkWell(child: final Text text)) => text.data,
              final child => (child as Text).data,
            },
        ],
    };
    expect(rowValues['Buy'], [
      '26-12-14',
      'Buy',
      'Apple Inc.',
      '2',
      r'$100.00',
      r'$205.00',
    ]);
    expect(rowValues['Sell'], [
      '26-12-14',
      'Sell',
      'Apple Inc.',
      '2',
      r'$100.00',
      r'$195.00',
    ]);
    expect(rowValues['Dividend'], [
      '26-12-14',
      'Dividend',
      'Apple Inc.',
      '2',
      r'$100.00',
      r'$195.00',
    ]);
    for (final type in ['Deposit', 'Withdrawal', 'Fee', 'Tax', 'Interest']) {
      expect(rowValues[type], ['26-12-14', type, 'KRW', '', '', '₩2,000']);
    }
    expect(rowValues['Exchange'], [
      '26-12-14',
      'Exchange',
      'USD',
      '2',
      '₩1,400',
      r'$2.00',
    ]);
    expect(find.byTooltip('Open trade journal'), findsNothing);
    expect(table.rows.every((row) => row.onSelectChanged == null), isTrue);
  });

  testWidgets('shows realized P&L for sell transactions', (tester) async {
    await pumpScreen(
      tester,
      TransactionsScreen(repository: _SellPnLTransactionsRepository()),
      size: const Size(1280, 900),
    );
    await tester.pumpAndSettle();

    expect(find.text('Sell for gain'), findsNothing);
    expect(find.text(r'+$98.00 (+98.0%)'), findsOneWidget);
  });

  testWidgets('transaction list stays within compact mobile width', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpScreen(
      tester,
      TransactionsScreen(repository: MockInvestmentRepository.seeded()),
      size: const Size(390, 900),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(DataTable), findsNothing);
    expect(find.byTooltip('Open trade journal'), findsNothing);
    expect(find.text('No note'), findsNothing);
    expect(
      find.text('Position remains within concentration limit.'),
      findsNothing,
    );
    expect(find.text('Price / amount'), findsNothing);
    expect(find.text('Cash impact'), findsNothing);
    expect(find.text('Qty'), findsWidgets);
    expect(find.text('Price'), findsWidgets);
    expect(find.text('Amount'), findsWidgets);
    expect(find.text('NVIDIA Corp.'), findsWidgets);
    expect(find.text('NVDA'), findsNothing);
    expect(find.text(r'$1,103.10'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(r'Buy NVIDIA Corp\., 26-05-21, .*amount')),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('shows twenty transactions per window', (tester) async {
    await pumpScreen(
      tester,
      TransactionsScreen(repository: _ManyTransactionsRepository()),
    );
    await tester.pumpAndSettle();

    expect(find.text('1-20 of 25'), findsOneWidget);
    expect(find.text('26-06-25'), findsOneWidget);
    expect(find.text('26-06-06'), findsOneWidget);
    expect(find.text('26-06-05'), findsNothing);

    await tester.tap(find.byKey(const Key('transaction-window-next-button')));
    await tester.pumpAndSettle();

    expect(find.text('21-25 of 25'), findsOneWidget);
    expect(find.text('26-06-25'), findsNothing);
    expect(find.text('26-06-05'), findsOneWidget);
    expect(find.text('26-06-01'), findsOneWidget);
  });

  testWidgets('asset sort groups transactions behind collapsed headers', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      TransactionsScreen(repository: _SortTransactionsRepository()),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('transaction-asset-group-AAPL')), findsNothing);
    expect(find.text('26-06-02'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('transaction-sort-toggle')),
        matching: find.text('Asset'),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('transaction-asset-group-AAPL')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('transaction-asset-group-MSFT')),
      findsOneWidget,
    );
    expect(find.text('26-06-02'), findsNothing);
    expect(find.text('26-06-03'), findsNothing);

    await tester.tap(find.byKey(const Key('transaction-asset-group-AAPL')));
    await tester.pumpAndSettle();

    expect(find.text('26-06-02'), findsOneWidget);
    expect(find.text('26-06-01'), findsOneWidget);
    expect(find.text('26-06-03'), findsNothing);
  });

  testWidgets('filters transactions by day and ticker search', (tester) async {
    await pumpScreen(
      tester,
      TransactionsScreen(repository: _FilterTransactionsRepository()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('transaction-filter-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('transaction-filter-ticker-field')),
      'msft',
    );
    await tester.enterText(
      find.byKey(const Key('transaction-filter-exact-date-field')),
      '2026-06-03',
    );
    await tester.tap(find.byKey(const Key('transaction-filter-apply-button')));
    await tester.pumpAndSettle();

    expect(find.text('1-1 of 1'), findsOneWidget);
    expect(find.text('Microsoft Corp.'), findsOneWidget);
    expect(find.text('26-06-03'), findsOneWidget);
    expect(find.text('Apple Inc.'), findsNothing);
    expect(
      find.byKey(const Key('transaction-clear-filter-button')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('transaction-filter-button')));
    await tester.pumpAndSettle();
    final dayField = tester.widget<TextFormField>(
      find.byKey(const Key('transaction-filter-exact-date-field')),
    );
    expect(dayField.controller!.text, '2026-06-03');
    await tester.tap(find.byKey(const Key('transaction-filter-apply-button')));
    await tester.pumpAndSettle();
    expect(find.text('26-06-03'), findsOneWidget);
  });

  testWidgets('filters transactions by date range', (tester) async {
    await pumpScreen(
      tester,
      TransactionsScreen(repository: _FilterTransactionsRepository()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('transaction-filter-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('transaction-filter-from-date-field')),
      '2026-06-02',
    );
    await tester.enterText(
      find.byKey(const Key('transaction-filter-to-date-field')),
      '2026-06-03',
    );
    await tester.tap(find.byKey(const Key('transaction-filter-apply-button')));
    await tester.pumpAndSettle();

    expect(find.text('1-2 of 2'), findsOneWidget);
    expect(find.text('26-06-02'), findsOneWidget);
    expect(find.text('26-06-03'), findsOneWidget);
    expect(find.text('26-05-30'), findsNothing);
  });

  testWidgets('validates required quantity and price before saving', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      TransactionsScreen(repository: MockInvestmentRepository.seeded()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add entry'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('transaction-save-button')));
    await tester.pumpAndSettle();

    expect(find.text('Quantity is required'), findsOneWidget);
    expect(find.text('Price is required'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('transaction-quantity-field')),
      '0',
    );
    await tester.enterText(
      find.byKey(const Key('transaction-price-field')),
      '0',
    );
    await tester.tap(find.byKey(const Key('transaction-save-button')));
    await tester.pumpAndSettle();

    expect(find.text('Quantity must be greater than zero'), findsOneWidget);
    expect(find.text('Price must be greater than zero'), findsOneWidget);
  });

  testWidgets('rejects non-finite numeric input before saving', (tester) async {
    await pumpScreen(
      tester,
      TransactionsScreen(repository: MockInvestmentRepository.seeded()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add entry'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('transaction-quantity-field')),
      'NaN',
    );
    await tester.enterText(
      find.byKey(const Key('transaction-price-field')),
      'Infinity',
    );
    await tester.tap(find.byKey(const Key('transaction-save-button')));
    await tester.pumpAndSettle();

    expect(find.text('Quantity must be finite'), findsOneWidget);
    expect(find.text('Price must be finite'), findsOneWidget);
    expect(find.text('Record ledger entry'), findsOneWidget);
  });

  testWidgets('hides linked fee and tax fields for cash-only entries', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      TransactionsScreen(repository: MockInvestmentRepository.seeded()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add entry'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('transaction-fees-field')), findsOneWidget);
    expect(find.byKey(const Key('transaction-tax-field')), findsOneWidget);

    await tester.tap(find.byKey(const Key('transaction-type-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fee').last);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('transaction-quantity-field')), findsNothing);
    expect(find.byKey(const Key('transaction-fees-field')), findsNothing);
    expect(find.byKey(const Key('transaction-tax-field')), findsNothing);
    expect(find.widgetWithText(TextFormField, 'Amount'), findsOneWidget);
  });

  testWidgets('requires different source and target exchange currencies', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      TransactionsScreen(repository: MockInvestmentRepository.seeded()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add entry'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('transaction-type-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Exchange').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('transaction-currency-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('USD (US Dollar)').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('transaction-quantity-field')),
      '10',
    );
    await tester.enterText(
      find.byKey(const Key('transaction-price-field')),
      '1400',
    );
    await tester.tap(find.byKey(const Key('transaction-save-button')));
    await tester.pumpAndSettle();

    expect(find.text('Choose different currencies'), findsOneWidget);
    expect(find.byKey(const Key('transaction-fees-field')), findsOneWidget);
    expect(find.byKey(const Key('transaction-tax-field')), findsOneWidget);
  });

  testWidgets('blocks sell entries above available local quantity', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      TransactionsScreen(repository: MockInvestmentRepository.seeded()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add entry'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('transaction-type-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sell').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('transaction-asset-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('AAPL').last);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('transaction-quantity-field')),
      '43',
    );
    await tester.enterText(
      find.byKey(const Key('transaction-price-field')),
      '190',
    );
    await tester.tap(find.byKey(const Key('transaction-save-button')));
    await tester.pumpAndSettle();

    expect(
      find.text('Cannot sell more than 42.00 available shares'),
      findsOneWidget,
    );
    expect(find.text('Record ledger entry'), findsOneWidget);
  });

  testWidgets('saves a dividend as a historical ledger entry', (tester) async {
    final repository = MockInvestmentRepository.seeded();
    await pumpScreen(tester, TransactionsScreen(repository: repository));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add entry'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('transaction-type-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dividend').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('transaction-asset-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('AAPL').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('transaction-quantity-field')),
      '4',
    );
    await tester.enterText(
      find.byKey(const Key('transaction-price-field')),
      '1.25',
    );
    await tester.enterText(
      find.byKey(const Key('transaction-memo-field')),
      'Quarterly dividend',
    );
    await tester.tap(find.byKey(const Key('transaction-save-button')));
    await tester.pumpAndSettle();

    expect(find.text('Dividend'), findsWidgets);
    expect(find.text(r'$1.25'), findsOneWidget);
    expect(find.text(r'$5.00'), findsOneWidget);
    expect(find.text('Quarterly dividend'), findsNothing);
    final dividend = (await repository.getTransactions()).firstWhere(
      (transaction) =>
          transaction.type == TransactionType.dividend &&
          transaction.memo == 'Quarterly dividend',
    );
    expect(dividend.quantity, 4);
  });

  for (final width in [1280.0, 390.0]) {
    testWidgets('asset names open sold assets at $width px', (tester) async {
      await pumpScreen(
        tester,
        TransactionsScreen(repository: _SoldAssetRepository()),
        size: Size(width, 900),
      );
      await tester.pumpAndSettle();

      expect(_assetLink('KRW'), findsNothing);
      final link = _assetLink(_SoldAssetRepository.sold.name);
      expect(
        tester.getSemantics(link),
        isSemantics(isButton: true, hasTapAction: true, isFocusable: true),
      );
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(
        tester.widget<AssetDetailScreen>(find.byType(AssetDetailScreen)).asset,
        _SoldAssetRepository.sold,
      );
    });
  }

  testWidgets('the asset whose transactions are shown is not a link', (
    tester,
  ) async {
    final repository = _SortTransactionsRepository();
    await pumpScreen(
      tester,
      TransactionsScreen(
        repository: repository,
        sourceAsset: repository.allAssets.firstWhere(
          (asset) => asset.ticker == 'AAPL',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Apple Inc.'), findsNWidgets(2));
    expect(_assetLink('Apple Inc.'), findsNothing);
  });

  testWidgets('going back keeps the page and scroll position', (tester) async {
    await pumpScreen(
      tester,
      TransactionsScreen(repository: _ManyTransactionsRepository()),
      size: const Size(1280, 400),
    );
    await tester.pumpAndSettle();
    final next = find.byKey(const Key('transaction-window-next-button'));
    await tester.ensureVisible(next);
    await tester.tap(next);
    await tester.pumpAndSettle();
    final link = _assetLink('Apple Inc.').last;
    await tester.ensureVisible(link);
    await tester.pumpAndSettle();
    final position = tester.getTopLeft(link);
    expect(
      tester
          .state<ScrollableState>(
            find.ancestor(of: link, matching: find.byType(Scrollable)).last,
          )
          .position
          .pixels,
      greaterThan(0),
    );

    await _openAndReturn(tester, link);
    expect(find.text('21-25 of 25'), findsOneWidget);
    expect(tester.getTopLeft(link), position);
  });

  testWidgets('going back keeps the filter, sort and expanded group', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      TransactionsScreen(repository: _SortTransactionsRepository()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('transaction-filter-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('transaction-filter-ticker-field')),
      'aapl',
    );
    await tester.tap(find.byKey(const Key('transaction-filter-apply-button')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('transaction-sort-toggle')),
        matching: find.text('Asset'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('transaction-asset-group-AAPL')));
    await tester.pumpAndSettle();

    await _openAndReturn(tester, _assetLink('Apple Inc.').first);
    expect(find.text('26-06-02'), findsOneWidget);
    expect(find.text('26-06-01'), findsOneWidget);
    expect(find.byKey(const Key('transaction-asset-group-MSFT')), findsNothing);
  });
}

Finder _assetLink(String name) =>
    find.ancestor(of: find.text(name), matching: find.byType(InkWell));

Future<void> _openAndReturn(WidgetTester tester, Finder link) async {
  await tester.tap(link);
  await tester.pumpAndSettle();
  expect(find.byType(AssetDetailScreen), findsOneWidget);
  await tester.pageBack();
  await tester.pumpAndSettle();
  expect(find.byType(AssetDetailScreen), findsNothing);
}

class _SoldAssetRepository extends MockInvestmentRepository {
  _SoldAssetRepository() : super.seeded();

  static const sold = Asset(
    ticker: 'SOLD',
    name: 'Sold Company',
    type: AssetType.stock,
    market: 'US',
    sector: 'Technology',
  );
  static const krw = Asset(
    ticker: 'KRW',
    name: 'Korean Won',
    type: AssetType.cash,
    market: 'KR',
    sector: 'Cash',
    currency: 'KRW',
  );

  @override
  Future<List<TransactionRecord>> getTransactions() async => [
    testTransaction(id: 'cash', type: TransactionType.deposit, asset: krw),
    testTransaction(id: 'sell', type: TransactionType.sell, asset: sold),
  ];
}

class _EmptyTransactionsRepository extends MockInvestmentRepository {
  _EmptyTransactionsRepository() : super.seeded();

  @override
  Future<List<TransactionRecord>> getTransactions() async => [];
}

class _FailingTransactionsRepository extends MockInvestmentRepository {
  _FailingTransactionsRepository() : super.seeded();

  @override
  Future<List<TransactionRecord>> getTransactions() async {
    throw Exception('transaction load failed');
  }
}

class _BlankTransactionsRepository extends MockInvestmentRepository {
  _BlankTransactionsRepository() : super.seeded();

  final List<Asset> _assets = [];
  TransactionRecord? addedTransaction;

  @override
  List<Asset> get allAssets => List.unmodifiable(_assets);

  @override
  Future<PortfolioSnapshot> getSnapshot() async {
    return PortfolioSnapshot(
      holdings: const [],
      cashBalances: const {'KRW': 0, 'USD': 0},
      refreshedAt: DateTime.utc(2026, 1, 1),
    );
  }

  @override
  Future<List<TransactionRecord>> getTransactions() async => const [];

  @override
  Future<void> addTransaction(TransactionRecord transaction) async {
    addedTransaction = transaction;
    _assets.add(transaction.asset);
  }
}

class _RejectingTransactionsRepository extends MockInvestmentRepository {
  _RejectingTransactionsRepository() : super.seeded();

  @override
  Future<List<TransactionRecord>> getTransactions() async => const [];

  @override
  Future<void> addTransaction(TransactionRecord transaction) async {
    throw const PortfolioAccountingException('Test validation failed.');
  }
}

class _ManyTransactionsRepository extends MockInvestmentRepository {
  _ManyTransactionsRepository() : super.seeded();

  @override
  Future<List<TransactionRecord>> getTransactions() async {
    final asset = allAssets.firstWhere((asset) => asset.ticker == 'AAPL');
    return [
      for (var day = 25; day >= 1; day--)
        testTransaction(
          id: 'window-$day',
          asset: asset,
          date: DateTime(2026, 6, day),
          price: 100.0 + day,
          memo: 'Ledger $day',
        ),
    ];
  }
}

class _AmountTransactionsRepository extends MockInvestmentRepository {
  _AmountTransactionsRepository() : super.seeded();

  @override
  Future<List<TransactionRecord>> getTransactions() async {
    const krw = Asset(
      ticker: 'KRW',
      name: 'Korean Won',
      type: AssetType.cash,
      market: 'KR',
      sector: 'Cash',
      currency: 'KRW',
    );
    const usd = Asset(
      ticker: 'USD',
      name: 'USD',
      type: AssetType.cash,
      market: 'US',
      sector: 'Cash',
    );
    final date = DateTime(2026, 12, 14);
    return [
      for (final type in [
        TransactionType.buy,
        TransactionType.sell,
        TransactionType.dividend,
      ])
        testTransaction(
          id: type.name,
          type: type,
          date: date,
          quantity: 2,
          fees: 3,
          tax: 2,
        ),
      for (final type in [
        TransactionType.deposit,
        TransactionType.withdrawal,
        TransactionType.fee,
        TransactionType.tax,
        TransactionType.interest,
      ])
        testTransaction(
          id: type.name,
          type: type,
          date: date,
          asset: krw,
          price: 2000,
        ),
      testTransaction(
        id: 'exchange',
        type: TransactionType.exchange,
        date: date,
        asset: usd,
        linkedAsset: krw,
        quantity: 2,
        price: 1400,
      ),
    ];
  }
}

class _SellPnLTransactionsRepository extends MockInvestmentRepository {
  _SellPnLTransactionsRepository() : super.seeded();

  @override
  Future<List<TransactionRecord>> getTransactions() async {
    final asset = allAssets.firstWhere((asset) => asset.ticker == 'AAPL');
    return [
      testTransaction(
        id: 'sell-profit',
        asset: asset,
        type: TransactionType.sell,
        date: DateTime(2026, 6, 2),
        quantity: 2,
        price: 100,
        fees: 2,
        memo: 'Sell for gain',
      ),
      testTransaction(
        id: 'buy-cost-basis',
        asset: asset,
        date: DateTime(2026, 6, 1),
        quantity: 2,
        price: 50,
        memo: 'Cost basis',
      ),
    ];
  }
}

class _SortTransactionsRepository extends MockInvestmentRepository {
  _SortTransactionsRepository() : super.seeded();

  @override
  Future<List<TransactionRecord>> getTransactions() async {
    final apple = allAssets.firstWhere((asset) => asset.ticker == 'AAPL');
    final microsoft = allAssets.firstWhere((asset) => asset.ticker == 'MSFT');
    return [
      testTransaction(
        id: 'sort-msft',
        asset: microsoft,
        date: DateTime(2026, 6, 3),
        price: 410,
        memo: 'Microsoft grouped',
      ),
      testTransaction(
        id: 'sort-aapl-newer',
        asset: apple,
        date: DateTime(2026, 6, 2),
        price: 200,
        memo: 'Apple grouped newer',
      ),
      testTransaction(
        id: 'sort-aapl-older',
        asset: apple,
        date: DateTime(2026, 6, 1),
        price: 190,
        memo: 'Apple grouped older',
      ),
    ];
  }
}

class _FilterTransactionsRepository extends MockInvestmentRepository {
  _FilterTransactionsRepository() : super.seeded();

  @override
  Future<List<TransactionRecord>> getTransactions() async {
    final apple = allAssets.firstWhere((asset) => asset.ticker == 'AAPL');
    final microsoft = allAssets.firstWhere((asset) => asset.ticker == 'MSFT');
    return [
      testTransaction(
        id: 'filter-msft',
        asset: microsoft,
        date: DateTime(2026, 6, 3),
        price: 410,
        memo: 'Microsoft exact day',
      ),
      testTransaction(
        id: 'filter-aapl-range',
        asset: apple,
        date: DateTime(2026, 6, 2),
        price: 200,
        memo: 'Apple range day',
      ),
      testTransaction(
        id: 'filter-aapl-outside',
        asset: apple,
        date: DateTime(2026, 5, 30),
        price: 190,
        memo: 'Apple outside range',
      ),
    ];
  }
}
