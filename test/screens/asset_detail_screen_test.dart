import 'package:flutter/gestures.dart';
import 'package:portfolio_journal/charts/asset_price_history_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/investment_repository.dart';
import 'package:portfolio_journal/screens/asset_detail_screen.dart';
import 'package:portfolio_journal/theme/app_theme.dart';
import 'package:portfolio_journal/screens/transaction_dialogs/transaction_journal_dialog.dart';

import '../support/mock_investment_repository.dart';
import '../transaction_test_helpers.dart';

const _apple = Asset(
  ticker: 'AAPL',
  name: 'Apple Inc.',
  type: AssetType.stock,
  market: 'US',
  sector: 'Technology',
  currency: 'USD',
);

const _microsoft = Asset(
  ticker: 'MSFT',
  name: 'Microsoft Corp.',
  type: AssetType.stock,
  market: 'US',
  sector: 'Technology',
  currency: 'USD',
);

const _usdCash = Asset(
  ticker: 'USD',
  name: 'US dollar',
  type: AssetType.cash,
  market: 'US',
  sector: 'Cash',
  currency: 'USD',
);

const _krwCash = Asset(
  ticker: 'KRW',
  name: 'Korean won',
  type: AssetType.cash,
  market: 'KR',
  sector: 'Cash',
  currency: 'KRW',
);

void main() {
  for (final status in [DataFreshnessStatus.stale, DataFreshnessStatus.fresh]) {
    testWidgets('asset market value marker with ${status.label} prices', (
      tester,
    ) async {
      final repository = _AssetDetailRepository(
        holdings: const [
          Holding(
            asset: _apple,
            quantity: 4,
            averagePrice: 100,
            latestPrice: 125,
          ),
        ],
        transactions: const [],
        priceFreshness: DataFreshness(status: status),
      );

      await _pumpAssetDetail(tester, repository);

      final marker = find.byKey(const Key('valuation-stale-marker'));
      final label = find.text('Market value');
      expect(label, findsOneWidget);
      if (status == DataFreshnessStatus.fresh) {
        expect(marker, findsNothing);
      } else {
        expect(
          find.descendant(of: marker, matching: find.text('Stale')),
          findsOneWidget,
        );
        expect(
          tester.getTopLeft(marker).dx,
          greaterThan(tester.getTopRight(label).dx),
        );
        expect(
          tester.getTopLeft(marker).dy,
          lessThan(tester.getBottomLeft(label).dy),
        );
      }
    });
  }

  testWidgets('asset without a position has no valuation marker', (
    tester,
  ) async {
    final repository = _HistoryAssetDetailRepository(
      holdings: const [
        Holding(
          asset: _microsoft,
          quantity: 1,
          averagePrice: 200,
          latestPrice: 250,
        ),
      ],
      transactions: const [],
      priceFreshness: const DataFreshness(status: DataFreshnessStatus.stale),
    );

    await _pumpAssetDetail(tester, repository);

    expect(find.text('No current position'), findsOneWidget);
    expect(find.byKey(const Key('valuation-stale-marker')), findsNothing);
    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(find.byKey(const Key('asset-chart-average-cost')), findsNothing);
  });

  for (final (price, percent, amount, color) in [
    (125.0, '+25.0%', r'+$100.00', AppTheme.positive),
    (75.0, '-25.0%', r'-$100.00', AppTheme.negative),
  ]) {
    testWidgets('unrealized P&L emphasizes $percent above the amount', (
      tester,
    ) async {
      await _pumpAssetDetail(
        tester,
        _AssetDetailRepository(
          holdings: [
            Holding(
              asset: _apple,
              quantity: 4,
              averagePrice: 100,
              latestPrice: price,
            ),
          ],
          transactions: const [],
        ),
      );
      final percentFinder = find.byKey(
        const Key('asset-position-unrealized-pnl-percent'),
      );
      final amountFinder = find.byKey(
        const Key('asset-position-unrealized-pnl'),
      );
      final percentText = tester.widget<Text>(percentFinder);
      final amountText = tester.widget<Text>(amountFinder);
      final theme = Theme.of(tester.element(percentFinder)).textTheme;
      expect(percentText.data, percent);
      expect(percentText.style, theme.titleLarge!.copyWith(color: color));
      expect(amountText.data, amount);
      expect(amountText.style, theme.bodySmall);
      expect(
        tester.getBottomLeft(percentFinder).dy,
        lessThanOrEqualTo(tester.getTopLeft(amountFinder).dy),
      );
    });
  }

  testWidgets(
    'asset page shows chart, position summary, and filtered activity',
    (tester) async {
      final repository = _AssetDetailRepository(
        holdings: const [
          Holding(
            asset: _apple,
            quantity: 4,
            averagePrice: 100,
            latestPrice: 125,
          ),
        ],
        transactions: [
          testTransaction(
            id: 'apple-old',
            asset: _apple,
            type: TransactionType.buy,
            date: DateTime(2026, 1, 2),
            quantity: 5,
            price: 100,
            memo: 'Opened the position.',
          ),
          testTransaction(
            id: 'unrelated',
            asset: _microsoft,
            type: TransactionType.buy,
            date: DateTime(2026, 8, 1),
            quantity: 1,
            price: 200,
            memo: 'Must not appear.',
          ),
          testTransaction(
            id: 'apple-new',
            asset: _apple,
            type: TransactionType.sell,
            date: DateTime(2026, 7, 1),
            quantity: 1,
            price: 130,
            memo: 'Trimmed the position.',
          ),
        ],
      );

      await _pumpAssetDetail(tester, repository);

      expect(find.text('Asset details'), findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('asset-detail-header-name')))
            .data,
        'AAPL',
      );
      expect(find.byKey(const Key('asset-detail-top-row')), findsOneWidget);
      expect(
        find.byKey(const Key('asset-price-history-placeholder')),
        findsOneWidget,
      );
      expect(find.text('Price history unavailable'), findsOneWidget);
      expect(find.text('AAPL'), findsWidgets);
      final summary = find.byKey(const Key('asset-current-position-summary'));
      expect(summary, findsOneWidget);
      expect(
        find.descendant(of: summary, matching: find.text('Market value')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('asset-position-market-value')))
            .data,
        r'$500.00',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('asset-position-unrealized-pnl')),
            )
            .data,
        r'+$100.00',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('asset-position-unrealized-pnl-percent')),
            )
            .data,
        '+25.0%',
      );
      expect(
        find.descendant(of: summary, matching: find.text('Quantity')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: summary, matching: find.text('Avg cost')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: summary, matching: find.text('Latest price')),
        findsNothing,
      );
      expect(find.text('Must not appear.'), findsNothing);
      expect(find.byKey(const Key('asset-edit-profile')), findsOneWidget);

      final newer = find.byKey(const Key('asset-transaction-apple-new'));
      final older = find.byKey(const Key('asset-transaction-apple-old'));
      expect(newer, findsOneWidget);
      expect(older, findsOneWidget);
      expect(
        tester.getTopLeft(newer).dy,
        lessThan(tester.getTopLeft(older).dy),
      );
    },
  );

  testWidgets('the toolbar names Korean assets and shows tickers for others', (
    tester,
  ) async {
    const kodex = Asset(
      ticker: '069500',
      name: 'KODEX 200',
      type: AssetType.etf,
      market: 'KR',
      sector: 'ETF',
      currency: 'KRW',
    );
    final repository = _HistoryAssetDetailRepository(
      holdings: const [
        Holding(
          asset: kodex,
          quantity: 1,
          averagePrice: 36000,
          latestPrice: 38450,
          dayChangePercent: -.0042,
        ),
      ],
      transactions: const [],
    );
    await _pumpAssetDetail(tester, repository, asset: kodex);
    final name = find.byKey(const Key('asset-detail-header-name'));
    expect(tester.widget<Text>(name).data, 'KODEX 200');
    expect(
      find.ancestor(of: name, matching: find.byType(Tooltip)),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Tooltip>(
            find.ancestor(of: name, matching: find.byType(Tooltip)),
          )
          .message,
      '069500',
    );
    expect(find.text('₩38,450  -0.4%', findRichText: true), findsOneWidget);
    for (final removed in ['1M', '3M', 'YTD']) {
      expect(find.text(removed), findsNothing);
    }
  });

  testWidgets(
    'position weight includes cash in both currencies and ranks holdings',
    (tester) async {
      final repository = _AssetDetailRepository(
        holdings: const [
          Holding(
            asset: _apple,
            quantity: 2,
            averagePrice: 80,
            latestPrice: 100,
            dayChangePercent: .25,
          ),
          Holding(
            asset: _microsoft,
            quantity: 4,
            averagePrice: 80,
            latestPrice: 100,
          ),
        ],
        transactions: const [],
        cash: const {'KRW': 140000, 'USD': 300},
      );
      await _pumpAssetDetail(tester, repository);
      expect(find.text('20.0%'), findsOneWidget);
      expect(find.text('#2 of 2'), findsOneWidget);
      expect(find.text('₩280,000'), findsOneWidget);
      expect(find.text('+25.0%'), findsOneWidget);
    },
  );

  testWidgets('closed asset keeps identity and transaction history', (
    tester,
  ) async {
    final repository = _AssetDetailRepository(
      holdings: const [],
      transactions: [
        testTransaction(
          id: 'closed-buy',
          asset: _apple,
          type: TransactionType.buy,
          date: DateTime(2026, 6, 1),
          quantity: 2,
          price: 100,
          memo: '',
        ),
        testTransaction(
          id: 'closed-sale',
          asset: _apple,
          type: TransactionType.sell,
          date: DateTime(2026, 7, 1),
          quantity: 2,
          price: 130,
          memo: 'Closed the position.',
        ),
      ],
    );

    await _pumpAssetDetail(tester, repository, size: const Size(390, 900));

    expect(
      tester
          .widget<Text>(find.byKey(const Key('asset-detail-header-name')))
          .data,
      'AAPL',
    );
    expect(find.text('No current position'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('asset-position-realized-pnl')))
          .data,
      r'+$60.00',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const Key('asset-position-quantity')))
          .data,
      '–',
    );
    expect(
      find.textContaining('transaction history remains available'),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('asset-transaction-closed-sale')),
      findsOneWidget,
    );
  });

  testWidgets('an empty asset journal shows counts and one empty line', (
    tester,
  ) async {
    await _pumpAssetDetail(
      tester,
      _AssetDetailRepository(holdings: const [], transactions: const []),
    );

    for (final label in ['All (0)', 'Buy (0)', 'Sell (0)', 'Notes (0)']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.ensureVisible(find.text('Notes (0)'));
    await tester.tap(find.text('Notes (0)'));
    await tester.pumpAndSettle();
    expect(find.text('No journal items'), findsOneWidget);
    expect(find.text('View all transactions'), findsOneWidget);
  });

  testWidgets('journal orders and filters asset items and shows sell P&L', (
    tester,
  ) async {
    final earlier = DateTime.utc(2026, 8, 5);
    final later = DateTime.utc(2026, 8, 8);
    final repository = _HistoryAssetDetailRepository(
      holdings: const [],
      transactions: [
        testTransaction(
          id: 'sell',
          asset: _apple,
          date: later,
          type: TransactionType.sell,
          quantity: 1,
          price: 130,
        ),
        testTransaction(
          id: 'buy-b',
          asset: _apple,
          date: earlier,
          quantity: 2,
          price: 100,
          memo: 'Memo preview\nHidden line',
        ),
        testTransaction(
          id: 'buy-a',
          asset: _apple,
          date: earlier,
          quantity: 1,
          price: 100,
        ),
        testTransaction(
          id: 'other',
          asset: _microsoft,
          date: later,
          quantity: 1,
          price: 20,
        ),
      ],
    );
    await repository.saveEntry(
      _entry(
        id: 'sell-entry',
        transactionId: 'sell',
        date: later,
        rationale: 'Trimmed exposure\nSecond line',
        tags: ['risk'],
      ),
    );
    await repository.saveEntry(
      _entry(
        id: 'b-unlinked',
        date: later,
        rationale: 'Open questions\nSecond line',
        tags: ['review'],
      ),
    );
    await repository.saveNote(
      Note(
        id: 'a-note',
        asset: _apple,
        date: later,
        title: 'Earnings notes',
        body: 'Details',
        tags: ['earnings'],
      ),
    );
    await repository.saveNote(
      Note(
        id: 'other-note',
        asset: _microsoft,
        date: later,
        title: 'Other asset',
        body: '',
        tags: const [],
      ),
    );

    await _pumpAssetDetail(tester, repository);
    final rows = [
      for (final id in [
        'transaction-sell',
        'note-a-note',
        'entry-b-unlinked',
        'transaction-buy-a',
        'transaction-buy-b',
      ])
        find.byKey(Key('asset-$id')),
    ];
    for (final (index, row) in rows.indexed) {
      expect(row, findsOneWidget);
      if (index > 0) {
        expect(
          tester.getTopLeft(row).dy,
          greaterThan(tester.getTopLeft(rows[index - 1]).dy),
        );
      }
    }
    for (final label in [
      'All (5)',
      'Buy (2)',
      'Sell (1)',
      'Notes (2)',
      'Trimmed exposure',
      'Memo preview',
      'risk',
      'review',
      'earnings',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    final pnl = tester.widget<Text>(
      find.descendant(of: rows.first, matching: find.text(r'+$30.00 (+30.0%)')),
    );
    expect(pnl.style?.color, AppTheme.changeColor(30));
    expect(find.textContaining('Second line'), findsNothing);
    expect(find.textContaining('Hidden line'), findsNothing);

    await tester.ensureVisible(find.text('Notes (2)'));
    await tester.tap(find.text('Notes (2)'));
    await tester.pumpAndSettle();
    expect(rows[0], findsNothing);
    expect(rows[1], findsOneWidget);
    expect(rows[2], findsOneWidget);
    expect(rows[3], findsNothing);

    await tester.ensureVisible(rows[2]);
    await tester.tap(rows[2]);
    await tester.pumpAndSettle();
    final unlinked = tester.widget<TransactionJournalDialog>(
      find.byType(TransactionJournalDialog),
    );
    expect(unlinked.entry?.id, 'b-unlinked');
    expect(unlinked.transaction, isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Sell (1)'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(rows[0]);
    await tester.tap(rows[0]);
    await tester.pumpAndSettle();
    final dialog = tester.widget<TransactionJournalDialog>(
      find.byType(TransactionJournalDialog),
    );
    expect(dialog.transaction?.id, 'sell');
    expect(dialog.entry?.id, 'sell-entry');
    expect(dialog.pnl?.amount, 30);
    final rationale = find.byKey(
      const Key('transaction-journal-rationale-field'),
    );
    await tester.ensureVisible(rationale);
    await tester.enterText(rationale, 'Updated reasoning');
    await tester.tap(find.byKey(const Key('transaction-journal-save-button')));
    await tester.pumpAndSettle();
    expect(find.text('Updated reasoning'), findsOneWidget);
    expect(find.text('Trimmed exposure'), findsNothing);

    await tester.tap(find.text('Notes (2)'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(rows[1]);
    await tester.tap(rows[1]);
    await tester.pumpAndSettle();
    final title = find.byKey(const Key('note-editor-title'));
    expect(
      tester.widget<TextFormField>(title).controller?.text,
      'Earnings notes',
    );
    await tester.enterText(title, 'Updated earnings note');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Updated earnings note'), findsOneWidget);
    final chart = tester.widget<AssetPriceHistoryChart>(
      find.byType(AssetPriceHistoryChart),
    );
    expect(
      chart.markers.map((marker) => marker.text),
      contains('26-08-08 Updated earnings note'),
    );
  });

  testWidgets('journal shows all buys and excludes linked cash exchanges', (
    tester,
  ) async {
    final repository = _AssetDetailRepository(
      holdings: const [],
      transactions: [
        for (var i = 0; i < 12; i++)
          testTransaction(
            id: '$i',
            asset: _apple,
            date: DateTime(2026, 7, i + 1),
            quantity: 1,
            price: 100,
          ),
        testTransaction(
          id: 'krw-to-usd',
          asset: _usdCash,
          linkedAsset: _apple,
          type: TransactionType.exchange,
          date: DateTime(2026, 7, 10),
          quantity: 10,
          price: 1400,
          memo: 'Converted KRW to USD.',
        ),
      ],
    );

    await _pumpAssetDetail(tester, repository);

    expect(find.text('All (12)'), findsOneWidget);
    expect(find.text('Buy (12)'), findsOneWidget);
    expect(find.byKey(const Key('asset-transaction-0')), findsOneWidget);
    expect(find.byKey(const Key('asset-transaction-krw-to-usd')), findsNothing);
  });

  testWidgets('asset journals and notes open read-only in the cache', (
    tester,
  ) async {
    final date = DateTime.utc(2026, 8, 8);
    final repository = _ReadOnlyAssetDetailRepository(
      holdings: const [],
      transactions: [
        testTransaction(
          id: 'buy',
          asset: _apple,
          date: date,
          quantity: 1,
          price: 100,
        ),
      ],
      notes: [
        Note(
          id: 'cached',
          asset: _apple,
          date: date,
          title: 'Cached note',
          body: '',
          tags: const [],
        ),
      ],
    );
    await _pumpAssetDetail(tester, repository);

    final buy = find.byKey(const Key('asset-transaction-buy'));
    await tester.ensureVisible(buy);
    await tester.tap(buy);
    await tester.pumpAndSettle();
    final journalSave = tester.widget<FilledButton>(
      find.byKey(const Key('transaction-journal-save-button')),
    );
    expect(journalSave.onPressed, isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    final note = find.byKey(const Key('asset-note-cached'));
    await tester.ensureVisible(note);
    await tester.tap(note);
    await tester.pumpAndSettle();
    final noteTitle = tester.widget<TextFormField>(
      find.byKey(const Key('note-editor-title')),
    );
    expect(noteTitle.controller?.text, 'Cached note');
    expect(noteTitle.enabled, isFalse);
    expect(find.text('Save'), findsNothing);
  });

  testWidgets('asset page renders candle history and switches ranges', (
    tester,
  ) async {
    final repository = _HistoryAssetDetailRepository(
      holdings: const [
        Holding(
          asset: _apple,
          quantity: 4,
          averagePrice: 100,
          latestPrice: 125,
        ),
      ],
      transactions: [
        testTransaction(
          id: 'apple-buy',
          asset: _apple,
          type: TransactionType.buy,
          date: DateTime(2026, 7, 1),
          quantity: 4,
          price: 100,
          memo: 'Position remains visible.',
        ),
      ],
    );

    await _pumpAssetDetail(tester, repository);

    expect(repository.historyRanges, [
      MarketHistoryRange.oneYear,
      MarketHistoryRange.all,
    ]);
    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('asset-chart-average-cost')),
        matching: find.text(r'↓ $100.00'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('asset-price-history-placeholder')),
      findsNothing,
    );
    expect(find.byKey(const Key('asset-history-source')), findsNothing);
    expect(find.byKey(const Key('asset-history-freshness')), findsNothing);

    await tester.tap(find.text('1Y'));
    await tester.pumpAndSettle();

    expect(repository.historyRanges, [
      MarketHistoryRange.oneYear,
      MarketHistoryRange.all,
    ]);
    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(
      find.byKey(const Key('asset-transaction-apple-buy')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(find.byKey(const Key('asset-detail-header-name')))
          .data,
      'AAPL',
    );
  });

  testWidgets(
    'weekend trades share the next candle marker and notes use the time axis',
    (tester) async {
      final repo = _HistoryAssetDetailRepository(
        holdings: const [],
        transactions: [
          for (final (id, date, quantity) in [
            ('weekend-a', DateTime.utc(2026, 8, 8), 2.0),
            ('weekend-b', DateTime.utc(2026, 8, 7, 15, 30), 3.0),
          ])
            testTransaction(
              id: id,
              asset: _apple,
              date: date,
              quantity: quantity,
              price: 180,
            ),
        ],
      );
      await repo.saveNote(
        Note(
          id: 'note',
          asset: _apple,
          date: DateTime.utc(2026, 8, 8),
          title: 'Review the entry',
          body: '',
          tags: const [],
        ),
      );
      await _pumpAssetDetail(tester, repo);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      // The fourth candle is Monday, August 10. Both Saturday buys attach here.
      final buy = find.byKey(const ValueKey((3, PriceHistoryMarkerKind.buy)));
      expect(find.text('B'), findsOneWidget);
      await mouse.addPointer(location: tester.getCenter(buy));
      await mouse.moveTo(tester.getCenter(buy));
      await tester.pump();
      final tooltip = find.byKey(const Key('asset-chart-marker-tooltip'));
      for (final line in [r'Buy 2 @ $180.00', r'Buy 3 @ $180.00']) {
        expect(
          find.descendant(of: tooltip, matching: find.text(line)),
          findsOneWidget,
        );
      }

      final note = find.byKey(const ValueKey((3, PriceHistoryMarkerKind.note)));
      expect(tester.getCenter(note).dy, greaterThan(tester.getCenter(buy).dy));
      await mouse.moveTo(tester.getCenter(note));
      await tester.pump();
      expect(
        find.descendant(
          of: tooltip,
          matching: find.text('26-08-08 Review the entry'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('wide chart switches layouts without resetting its viewport', (
    tester,
  ) async {
    final repository = _HistoryAssetDetailRepository(
      holdings: const [],
      transactions: const [],
      olderDays: 60,
    );
    await _pumpAssetDetail(tester, repository, size: const Size(1280, 800));
    final chart = find.byKey(const Key('asset-candle-chart'));
    final position = find.text('Current position');
    final journal = find.text('Journal');
    final originalChart = tester.getRect(chart);
    final requests = List.of(repository.historyRanges);
    expect(tester.getTopLeft(position).dy, originalChart.top);
    expect(
      tester
          .getSize(find.byKey(const Key('asset-current-position-summary')))
          .width,
      closeTo(300, .1),
    );
    final gap = tester.getTopLeft(position).dx - originalChart.right;
    expect(tester.getTopLeft(journal).dy, closeTo(720, 1));

    final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Notes (0)'));
    await tester.tap(find.text('Notes (0)'));
    await tester.pumpAndSettle();
    scroll.position.jumpTo(0);
    await tester.pump();

    Offset middle() {
      final rect = tester.getRect(chart);
      return rect.topLeft + Offset(12 + (rect.width - 88) * .45, 160);
    }

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: middle(),
        scrollDelta: const Offset(0, -2000),
      ),
    );
    await tester.pump();
    final drag = await tester.startGesture(middle());
    await drag.moveBy(const Offset(25, 0));
    await drag.moveBy(const Offset(25, 0));
    await drag.moveBy(const Offset(4500, 0));
    await drag.up();
    await tester.pump();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: middle());
    await mouse.moveTo(middle());
    await tester.pump();

    String closeReadout() => tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(const Key('asset-chart-readout')),
            matching: find.textContaining(RegExp('^C ')),
          ),
        )
        .single
        .data!;
    final closeBefore = closeReadout();
    expect(closeBefore, r'C $104.00');
    final zoomed = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          widget.properties.label == 'AAPL daily candle chart, 10 candles.',
    );
    expect(zoomed, findsOneWidget);

    for (final (tooltip, expanded) in [
      ('Expand chart', true),
      ('Collapse chart', false),
    ]) {
      await tester.tap(find.byTooltip(tooltip));
      await tester.pumpAndSettle();
      expect(tester.getSize(chart).height, originalChart.height);
      if (expanded) {
        expect(tester.getSize(chart).width, originalChart.width + 300 + gap);
        expect(tester.getTopLeft(position).dy, closeTo(720, 1));
      } else {
        expect(tester.getRect(chart), originalChart);
      }
      await mouse.moveTo(middle() + const Offset(0, 1));
      await tester.pump();
      expect(zoomed, findsOneWidget);
      expect(closeReadout(), closeBefore);
      expect(repository.historyRanges, requests);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Notes (0)'))
            .selected,
        isTrue,
      );
    }
  });

  for (final expanded in [false, true]) {
    testWidgets('marker tap highlights grouped rows, expanded=$expanded', (
      tester,
    ) async {
      final repository = _HistoryAssetDetailRepository(
        holdings: const [],
        transactions: [
          for (final (id, day) in [('first', 8), ('second', 9)])
            testTransaction(
              id: id,
              asset: _apple,
              date: DateTime.utc(2026, 8, day),
              quantity: 1,
              price: 180,
            ),
        ],
      );
      await _pumpAssetDetail(tester, repository, size: const Size(1280, 610));
      if (expanded) {
        await tester.tap(find.byTooltip('Expand chart'));
        await tester.pumpAndSettle();
      }
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Notes (0)'));
      await tester.tap(find.text('Notes (0)'));
      await tester.pumpAndSettle();
      scroll.position.jumpTo(0);
      await tester.pump();

      final buy = find.byKey(const ValueKey((3, PriceHistoryMarkerKind.buy)));
      await tester.dragFrom(tester.getCenter(buy), const Offset(75, 0));
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, 0);
      expect(find.byKey(const Key('asset-transaction-first')), findsNothing);

      await tester.tapAt(tester.getCenter(buy));
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, greaterThan(0));
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All (2)'))
            .selected,
        isTrue,
      );
      final firstRow = find.byKey(const Key('asset-transaction-second'));
      expect(tester.getRect(firstRow).bottom, lessThanOrEqualTo(610));

      List<Color?> rowColors() => [
        for (final id in ['first', 'second'])
          tester
              .widget<Material>(
                find.descendant(
                  of: find.byKey(Key('asset-transaction-$id')),
                  matching: find.byType(Material),
                ),
              )
              .color,
      ];
      expect(rowColors(), [AppTheme.surfaceAlt, AppTheme.surfaceAlt]);
      await tester.pump(const Duration(seconds: 2));
      expect(rowColors(), [Colors.transparent, Colors.transparent]);
    });
  }

  testWidgets('asset page keeps chart visible when returning to cached range', (
    tester,
  ) async {
    final repository = _HistoryAssetDetailRepository(
      holdings: const [
        Holding(
          asset: _apple,
          quantity: 4,
          averagePrice: 100,
          latestPrice: 125,
        ),
      ],
      transactions: const [],
      freshnessStatus: DataFreshnessStatus.cached,
    );

    await _pumpAssetDetail(tester, repository);

    expect(repository.historyRanges, [
      MarketHistoryRange.oneYear,
      MarketHistoryRange.all,
    ]);
    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(find.byKey(const Key('asset-price-history-error')), findsNothing);
    expect(find.byKey(const Key('asset-history-stale-warning')), findsNothing);
    expect(find.byKey(const Key('asset-history-freshness')), findsNothing);

    await tester.tap(find.text('1Y'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('6M'));
    await tester.pumpAndSettle();

    expect(repository.historyRanges, [
      MarketHistoryRange.oneYear,
      MarketHistoryRange.all,
    ]);
    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(find.byKey(const Key('asset-price-history-error')), findsNothing);
    expect(find.byKey(const Key('asset-history-stale-warning')), findsNothing);
    expect(find.byKey(const Key('asset-history-freshness')), findsNothing);
  });

  testWidgets('asset page shows stale candle freshness warning', (
    tester,
  ) async {
    final repository = _HistoryAssetDetailRepository(
      holdings: const [],
      transactions: const [],
      freshnessStatus: DataFreshnessStatus.stale,
      freshnessMessage: 'History cache is stale.',
    );

    await _pumpAssetDetail(tester, repository);

    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(find.byKey(const Key('asset-history-stale-warning')), findsNothing);
    expect(find.text('History cache is stale.'), findsNothing);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('asset-history-freshness')))
          .data,
      'Stale',
    );
  });

  testWidgets('asset page keeps local unsupported history as unavailable', (
    tester,
  ) async {
    final repository = _AssetDetailRepository(
      holdings: const [],
      transactions: const [],
    );

    await _pumpAssetDetail(tester, repository);

    expect(
      find.byKey(const Key('asset-price-history-placeholder')),
      findsOneWidget,
    );
    expect(find.text('Price history unavailable'), findsOneWidget);
    expect(find.text('Price history could not be loaded'), findsNothing);
    expect(find.byKey(const Key('asset-candle-chart')), findsNothing);
  });

  testWidgets('asset history error can retry without losing page data', (
    tester,
  ) async {
    final repository = _RetryHistoryAssetDetailRepository(
      holdings: const [
        Holding(
          asset: _apple,
          quantity: 4,
          averagePrice: 100,
          latestPrice: 125,
        ),
      ],
      transactions: [
        testTransaction(
          id: 'apple-buy',
          asset: _apple,
          type: TransactionType.buy,
          date: DateTime(2026, 7, 1),
          quantity: 4,
          price: 100,
          memo: 'Position remains visible.',
        ),
      ],
    );

    await _pumpAssetDetail(tester, repository);

    expect(find.byKey(const Key('asset-price-history-error')), findsOneWidget);
    expect(find.text('Price history could not be loaded'), findsOneWidget);
    expect(
      find.byKey(const Key('asset-transaction-apple-buy')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('asset-history-retry')));
    await tester.pumpAndSettle();

    expect(repository.historyReads, 3);
    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(
      find.byKey(const Key('asset-transaction-apple-buy')),
      findsOneWidget,
    );
  });

  testWidgets('asset settings shows catalog fields and saves only the note', (
    tester,
  ) async {
    final repository = _AssetDetailRepository(
      holdings: const [],
      transactions: const [],
    );
    await repository.saveAssetProfile(
      assetTicker: 'AAPL',
      nameOverride: 'Long-term Apple',
      sectorOverride: 'Platform technology',
      memo: 'Previous note.',
    );
    await _pumpAssetDetail(tester, repository);

    expect(
      tester
          .widget<Text>(find.byKey(const Key('asset-detail-header-name')))
          .data,
      'AAPL',
    );

    final settings = find.byKey(const Key('asset-edit-profile'));
    await tester.ensureVisible(settings);
    await tester.tap(settings);
    await tester.pumpAndSettle();
    final dialog = find.byKey(const Key('asset-settings-dialog'));
    for (final text in [
      'Type',
      'Stock',
      'Market',
      'US',
      'Currency',
      'USD',
      'Sector',
      'Technology',
      'Asset note',
    ]) {
      expect(
        find.descendant(of: dialog, matching: find.text(text)),
        findsOneWidget,
      );
    }
    for (final text in [
      'Display name',
      'From asset catalog',
      'Long-term Apple',
      'Platform technology',
    ]) {
      expect(find.text(text), findsNothing);
    }
    expect(find.textContaining('accounting data are read-only'), findsNothing);
    expect(find.textContaining('Leave blank'), findsNothing);
    expect(
      find.byKey(const Key('asset-profile-reset-overrides')),
      findsNothing,
    );

    const noteKey = Key('asset-profile-memo');
    expect(find.byType(TextFormField), findsOneWidget);
    expect(_fieldText(tester, noteKey), 'Previous note.');
    await tester.enterText(find.byKey(noteKey), 'Review · after earnings.');
    await tester.tap(find.byKey(const Key('asset-profile-save')));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);

    final profile = await repository.getAssetProfile('AAPL');
    expect(profile?.nameOverride, 'Long-term Apple');
    expect(profile?.sectorOverride, 'Platform technology');
    expect(profile?.memo, 'Review · after earnings.');
    expect(profile?.revision, 2);

    await tester.tap(settings);
    await tester.pumpAndSettle();
    expect(_fieldText(tester, noteKey), 'Review · after earnings.');
  });

  testWidgets('server cache settings dialog is readable but does not write', (
    tester,
  ) async {
    final repository = _ReadOnlyAssetDetailRepository(
      holdings: const [],
      transactions: const [],
    );
    await _pumpAssetDetail(tester, repository);

    await tester.tap(find.byKey(const Key('asset-edit-profile')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('asset-settings-dialog')), findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('asset-profile-memo')))
          .enabled,
      isFalse,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('asset-profile-save')))
          .onPressed,
      isNull,
    );
    expect(repository.profileWrites, 0);
  });
}

Future<void> _pumpAssetDetail(
  WidgetTester tester,
  _AssetDetailRepository repository, {
  Size size = const Size(1000, 1000),
  Asset asset = _apple,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: AssetDetailScreen(repository: repository, asset: asset),
    ),
  );
  await tester.pumpAndSettle();
}

TradeJournalEntry _entry({
  required String id,
  String? transactionId,
  required DateTime date,
  required String rationale,
  required List<String> tags,
}) => TradeJournalEntry(
  id: id,
  transactionId: transactionId,
  asset: _apple,
  side: transactionId == null ? TransactionSide.buy : TransactionSide.sell,
  date: date,
  memo: '',
  investmentRationale: rationale,
  postTradeEvaluation: '',
  tags: tags,
);

String _fieldText(WidgetTester tester, Key key) {
  return tester.widget<TextFormField>(find.byKey(key)).controller!.text;
}

class _AssetDetailRepository extends MockInvestmentRepository {
  _AssetDetailRepository({
    required this.holdings,
    required this.transactions,
    this.priceFreshness,
    this.cash = const {'KRW': 0},
  }) : super.seeded();

  final List<Holding> holdings;
  final List<TransactionRecord> transactions;
  final DataFreshness? priceFreshness;
  final Map<String, double> cash;

  @override
  List<Asset> get allAssets => const [_apple, _microsoft, _usdCash, _krwCash];

  @override
  Future<PortfolioSnapshot> getSnapshot() async {
    return PortfolioSnapshot(
      holdings: holdings,
      cashBalances: cash,
      exchangeRates: const {'KRW': 1, 'USD': 1400},
      refreshedAt: DateTime(2026, 8, 1),
      priceFreshness: priceFreshness,
    );
  }

  @override
  Future<List<TransactionRecord>> getTransactions() async => transactions;
}

class _HistoryAssetDetailRepository extends _AssetDetailRepository {
  _HistoryAssetDetailRepository({
    required super.holdings,
    required super.transactions,
    super.priceFreshness,
    this.olderDays = 0,
    this.freshnessStatus = DataFreshnessStatus.fresh,
    this.freshnessMessage,
  });

  final int olderDays;
  final DataFreshnessStatus freshnessStatus;
  final String? freshnessMessage;
  final historyRanges = <MarketHistoryRange>[];

  @override
  Future<AssetPriceHistory> fetchAssetPriceHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) async {
    historyRanges.add(range);
    return _history(
      asset: asset,
      range: range,
      olderDays: olderDays,
      freshnessStatus: freshnessStatus,
      freshnessMessage: freshnessMessage,
    );
  }
}

class _RetryHistoryAssetDetailRepository extends _AssetDetailRepository {
  _RetryHistoryAssetDetailRepository({
    required super.holdings,
    required super.transactions,
  });

  int historyReads = 0;

  @override
  Future<AssetPriceHistory> fetchAssetPriceHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) async {
    historyReads += 1;
    if (historyReads == 1) {
      throw StateError('History server failed.');
    }
    return _history(asset: asset, range: range);
  }
}

class _ReadOnlyAssetDetailRepository extends _AssetDetailRepository {
  _ReadOnlyAssetDetailRepository({
    required super.holdings,
    required super.transactions,
    this.notes = const [],
  });

  final List<Note> notes;
  int profileWrites = 0;

  @override
  Future<List<Note>> getNotes() async => notes;

  @override
  RepositoryStorageStatus get storageStatus => const RepositoryStorageStatus(
    label: 'Server cache',
    isServerBacked: true,
    isReadOnlyCache: true,
  );

  @override
  Future<AssetProfile> saveAssetProfile({
    required String assetTicker,
    required String? nameOverride,
    required String? sectorOverride,
    required String memo,
  }) async {
    profileWrites += 1;
    return super.saveAssetProfile(
      assetTicker: assetTicker,
      nameOverride: nameOverride,
      sectorOverride: sectorOverride,
      memo: memo,
    );
  }
}

AssetPriceHistory _history({
  required Asset asset,
  required MarketHistoryRange range,
  DataFreshnessStatus freshnessStatus = DataFreshnessStatus.fresh,
  String? freshnessMessage,
  int olderDays = 0,
}) {
  return AssetPriceHistory(
    asset: asset,
    range: range,
    interval: MarketHistoryInterval.oneDay,
    currency: asset.currency,
    provider: 'yfinance',
    providerSymbol: asset.ticker,
    adjusted: true,
    asOf: DateTime.utc(2026, 8, 8),
    freshness: DataFreshness(
      asOf: DateTime.utc(2026, 8, 8),
      source: 'yfinance',
      status: freshnessStatus,
      message: freshnessMessage,
    ),
    candles: [
      for (var i = 0; i < olderDays; i++)
        AssetPriceCandle(
          time: DateTime.utc(2026, 8, 5 - olderDays + i),
          open: 100.0 + i,
          high: 101.0 + i,
          low: 99.0 + i,
          close: 100.0 + i,
        ),
      AssetPriceCandle(
        time: DateTime.utc(2026, 8, 5),
        open: 180,
        high: 185,
        low: 178,
        close: 184,
        volume: 12345678,
      ),
      AssetPriceCandle(
        time: DateTime.utc(2026, 8, 6),
        open: 184,
        high: 186,
        low: 181,
        close: 182,
        volume: 11234567,
      ),
      AssetPriceCandle(
        time: DateTime.utc(2026, 8, 7),
        open: 182,
        high: 188,
        low: 180,
        close: 187,
        volume: 13234567,
      ),
      AssetPriceCandle(
        time: DateTime.utc(2026, 8, 10),
        open: 187,
        high: 193,
        low: 185,
        close: 192,
        volume: 12111000,
      ),
    ],
  );
}
