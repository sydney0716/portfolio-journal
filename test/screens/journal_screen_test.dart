import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/investment_repository.dart';
import 'package:portfolio_journal/screens/app_shell.dart';
import 'package:portfolio_journal/screens/journal_screen.dart';
import 'package:portfolio_journal/theme/app_theme.dart';
import 'package:portfolio_journal/utils/formatters.dart';

import '../support/memory_refresh_preferences_store.dart';
import '../support/mock_investment_repository.dart';
import '../support/pump_screen.dart';
import '../transaction_test_helpers.dart';

void main() {
  testWidgets('switches tabs and combines note asset and tag filters', (
    tester,
  ) async {
    final repository = _JournalRepository();
    final apple = repository.allAssets.firstWhere((a) => a.ticker == 'AAPL');
    final microsoft = repository.allAssets.firstWhere(
      (a) => a.ticker == 'MSFT',
    );
    await repository.saveNote(_freeNote('Older', asset: apple, day: 1));
    await repository.saveNote(_freeNote('General', day: 3));
    await repository.saveNote(
      _freeNote('Latest', asset: microsoft, day: 4, tag: 'earnings'),
    );
    await _pumpJournal(tester, repository);
    expect(find.text('Needs a note'), findsOneWidget);
    expect(find.text('New note'), findsNothing);

    await _tapText(tester, 'Notes');
    expect(find.text('Needs a note'), findsNothing);
    expect(find.text('26-08-04 · Microsoft Corp. · earnings'), findsOneWidget);
    expect(find.text('First line'), findsNWidgets(3));
    expect(find.textContaining('Second line'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Latest')).dy,
      lessThan(tester.getTopLeft(find.text('General')).dy),
    );
    expect(
      tester.getTopLeft(find.text('General')).dy,
      lessThan(tester.getTopLeft(find.text('Older')).dy),
    );

    await _selectNoteFilter(tester, 'asset', 'None');
    expect(find.text('General'), findsOneWidget);
    expect(find.text('Latest'), findsNothing);
    expect(find.text('Older'), findsNothing);

    await _selectNoteFilter(tester, 'tag', 'earnings');
    expect(find.text('No notes'), findsOneWidget);
    await _selectNoteFilter(tester, 'asset', 'Microsoft Corp.');
    expect(find.text('Latest'), findsOneWidget);

    await _tapText(tester, 'Trades');
    expect(find.text('Needs a note'), findsOneWidget);
    await _tapText(tester, 'Notes');
    expect(find.text('Latest'), findsOneWidget);
    expect(find.text('Older'), findsNothing);
  });

  testWidgets('validates, saves, edits and confirms deletion in Notes', (
    tester,
  ) async {
    final repository = _JournalRepository();
    await _pumpJournal(tester, repository);
    await _tapText(tester, 'Notes');
    expect(find.text('No notes'), findsOneWidget);
    await _tapText(tester, 'New note');
    expect(find.byType(AlertDialog), findsOneWidget);
    final title = find.byKey(const Key('note-editor-title'));
    final body = find.byKey(const Key('note-editor-body'));
    final tags = find.byKey(const Key('note-editor-tags'));
    final date = find.byKey(const Key('note-editor-date'));
    expect(
      tester.widget<TextFormField>(date).controller!.text,
      DateTime.now().toIso8601String().split('T').first,
    );

    await _tapText(tester, 'Save');
    expect(find.text('Title is required'), findsOneWidget);
    await tester.enterText(title, List.filled(201, '한').join());
    await tester.enterText(body, List.filled(20001, 'x').join());
    await tester.enterText(tags, List.generate(101, (i) => 'tag$i').join(','));
    await _tapText(tester, 'Save');
    expect(find.text('Use at most 200 characters'), findsOneWidget);
    expect(find.text('Use at most 20000 characters'), findsOneWidget);
    expect(find.text('Use at most 100 tags'), findsOneWidget);
    expect(await repository.getNotes(), isEmpty);

    await tester.enterText(title, 'Portfolio review');
    await tester.enterText(body, '  Keep spacing\nSecond line');
    await tester.enterText(tags, ' review , earnings, review, ');
    await _tapText(tester, 'Save');
    final saved = (await repository.getNotes()).single;
    expect(saved.asset, isNull);
    expect(saved.body, '  Keep spacing\nSecond line');
    expect(saved.tags, ['review', 'earnings']);

    await _tapText(tester, 'Portfolio review');
    await _tapText(tester, 'Edit');
    await tester.tap(find.byKey(const Key('note-editor-asset')));
    await tester.pumpAndSettle();
    await _tapText(tester, 'Apple Inc.');
    await tester.enterText(title, 'Apple review');
    await _tapText(tester, 'Save');
    final updated = (await repository.getNotes()).single;
    expect(updated.id, saved.id);
    expect(updated.title, 'Apple review');
    expect(updated.asset?.ticker, 'AAPL');

    await _tapText(tester, 'Apple review');
    await tester.tap(find.byTooltip('Clear asset'));
    await tester.pumpAndSettle();
    await _tapText(tester, 'Save');
    expect((await repository.getNotes()).single.asset, isNull);

    await _tapText(tester, 'Apple review');
    await _tapText(tester, 'Delete');
    expect(find.text('Delete note?'), findsOneWidget);
    await _tapText(tester, 'Cancel');
    expect(await repository.getNotes(), hasLength(1));
    await _tapText(tester, 'Delete');
    await _tapText(tester, 'Delete');
    expect(await repository.getNotes(), isEmpty);
    expect(find.text('No notes'), findsOneWidget);
  });

  testWidgets('compact Notes editor opens cached notes read-only', (
    tester,
  ) async {
    final repository = _JournalRepository(
      readOnly: true,
      cachedNotes: [_freeNote('Cached note')],
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 750);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpScreen(tester, JournalScreen(repository: repository));
    await tester.pumpAndSettle();
    await _tapText(tester, 'Notes');
    expect(find.text('New note'), findsNothing);
    await _tapText(tester, 'Cached note');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.widgetWithText(AppBar, 'Note'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    for (final field in tester.widgetList<TextField>(find.byType(TextField))) {
      expect(field.enabled, isFalse);
    }
    await _tapText(tester, 'Cancel');
    expect(find.text('Cached note'), findsOneWidget);
  });

  testWidgets('inserts an asset link at the caret and opens Asset Detail', (
    tester,
  ) async {
    final repository = _JournalRepository();
    await _pumpJournal(tester, repository);
    await _tapText(tester, 'Notes');
    await _tapText(tester, 'New note');
    final body = find.byKey(const Key('note-editor-body'));
    expect(body, findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('note-editor-title')),
      'Research',
    );
    await tester.enterText(body, '**Compare**  today\n\n[[UNKNOWN]]');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '**Compare** [[ today\n\n[[UNKNOWN]]',
        selection: TextSelection.collapsed(offset: 14),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'VOO');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await _tapText(tester, _researchFund.name);
    expect(
      tester.widget<TextFormField>(body).controller!.text,
      '**Compare** [[VOO]] today\n\n[[UNKNOWN]]',
    );
    await _tapText(tester, 'Preview');
    expect(body, findsNothing);
    expect(find.text('[[UNKNOWN]]', findRichText: true), findsOneWidget);
    await _tapText(tester, 'Save');

    expect(find.text('Compare ${_researchFund.name} today'), findsOneWidget);
    expect(repository.allAssets.map((asset) => asset.ticker), contains('VOO'));
    await _tapText(tester, 'Research');
    expect(body, findsNothing);
    await tester.tapOnText(find.textRange.ofSubstring(_researchFund.name).last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, _researchFund.name), findsOneWidget);
  });

  testWidgets(
    'needs a note lists recent unjournaled buys and sells newest first',
    (tester) async {
      final repository = _JournalRepository();
      await _pumpJournal(tester, repository);

      expect(find.text('Needs a note'), findsOneWidget);
      final rows = find.byWidgetPredicate(
        (widget) =>
            widget is ListTile &&
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith(
              'journal-needs-note-',
            ),
      );
      expect(tester.widgetList<ListTile>(rows).map((row) => row.key), [
        const ValueKey('journal-needs-note-sell'),
        const ValueKey('journal-needs-note-buy'),
      ]);
      final sellDate = formatDate(
        repository.trades.firstWhere((trade) => trade.id == 'sell').date,
      );
      expect(
        find.text('$sellDate · Sell · Apple Inc. · 2 @ \$100.00'),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(find.text('Needs a note')).dy,
        greaterThan(tester.getTopLeft(find.text('Trades')).dy),
      );
    },
  );

  testWidgets('saving a note moves the trade and refreshes Transactions', (
    tester,
  ) async {
    final repository = _JournalRepository();
    const preferences = MarketRefreshPreferences(
      crypto: MarketRefreshInterval.manual,
      securities: MarketRefreshInterval.manual,
      fx: MarketRefreshInterval.manual,
    );
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: AppShell(
          repository: repository,
          refreshPreferencesStore: MemoryRefreshPreferencesStore(
            preferences: preferences,
          ),
          initialRefreshPreferences: preferences,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nav-journal')));
    await tester.pumpAndSettle();

    await tester.tap(_needsNote('sell'));
    await tester.pumpAndSettle();
    expect(find.text('Trade journal'), findsOneWidget);
    expect(find.text(r'+$98.00 (+98.0%)'), findsOneWidget);
    expect(
      tester.widget<TextField>(_note).controller!.text,
      'Original sell memo',
    );
    await tester.enterText(_note, 'Reviewed sale\nFollow-up detail');
    await tester.tap(find.text('Bad'));
    await tester.pumpAndSettle();
    await tester.tap(_save);
    await tester.pumpAndSettle();

    expect(_needsNote('sell'), findsNothing);
    expect(_needsNote('buy'), findsOneWidget);
    expect(_entry('journal-sell'), findsOneWidget);
    expect(find.text('Reviewed sale'), findsOneWidget);
    expect(find.textContaining('Follow-up detail'), findsNothing);
    expect(repository.entries.last.transactionId, 'sell');
    expect(repository.entries.last.rating, TradeJournalRating.bad);

    await tester.tap(find.byKey(const Key('nav-transactions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('transaction-filter-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('transaction-filter-rating')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bad').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('transaction-filter-apply-button')));
    await tester.pumpAndSettle();
    expect(find.text('1-1 of 1'), findsOneWidget);
    expect(find.text('Sell'), findsOneWidget);
    expect(find.text('Reviewed sale'), findsNothing);

    await tester.tap(find.byKey(const Key('nav-journal')));
    await tester.pumpAndSettle();
    await tester.tap(_needsNote('buy'));
    await tester.pumpAndSettle();
    await tester.enterText(_note, 'Reviewed purchase');
    await tester.tap(_save);
    await tester.pumpAndSettle();
    expect(find.text('Needs a note'), findsNothing);
    expect(find.text('Reviewed purchase'), findsOneWidget);
  });

  testWidgets('entries show previews newest first and combine all filters', (
    tester,
  ) async {
    final repository = _JournalRepository();
    await _pumpJournal(tester, repository);

    expect(
      tester.getTopLeft(_entry('linked')).dy,
      lessThan(tester.getTopLeft(_entry('standalone')).dy),
    );
    expect(find.text('Good · review · earnings'), findsOneWidget);
    expect(find.text('Moderate · review'), findsOneWidget);
    expect(find.text('First rationale line'), findsOneWidget);
    expect(find.textContaining('Second rationale line'), findsNothing);

    await _selectFilter(tester, 'asset', 'Microsoft Corp.');
    expect(_entry('linked'), findsOneWidget);
    expect(_entry('standalone'), findsNothing);
    await _selectFilter(tester, 'rating', 'Moderate');
    expect(find.text('No journal entries'), findsOneWidget);
    expect(_needsNote('sell'), findsOneWidget);
    await _selectFilter(tester, 'asset', 'Any');
    expect(_entry('standalone'), findsOneWidget);
    expect(_entry('linked'), findsNothing);
    await _selectFilter(tester, 'tag', 'earnings');
    expect(find.text('No journal entries'), findsOneWidget);
    await _selectFilter(tester, 'rating', 'Any');
    expect(_entry('standalone'), findsNothing);
    expect(_entry('linked'), findsOneWidget);
  });

  testWidgets('an entry without a transaction keeps its identity when edited', (
    tester,
  ) async {
    final repository = _JournalRepository()..trades.clear();
    await _pumpJournal(tester, repository);

    expect(find.text('Needs a note'), findsNothing);
    await tester.tap(_entry('standalone'));
    await tester.pumpAndSettle();
    expect(find.text('Gross amount'), findsNothing);
    expect(find.text('Trade journal'), findsOneWidget);
    await tester.enterText(_note, 'Updated older journal');
    await tester.tap(_save);
    await tester.pumpAndSettle();
    expect(find.text('Updated older journal'), findsOneWidget);
    final saved = repository.entries.singleWhere(
      (entry) => entry.id == 'standalone',
    );
    expect(saved.transactionId, isNull);
    expect(saved.memo, 'Updated older journal');
    expect(repository.entries, hasLength(2));
  });

  testWidgets('offline cache opens recorded and unjournaled rows read-only', (
    tester,
  ) async {
    final repository = _JournalRepository(readOnly: true);
    await _pumpJournal(tester, repository);

    for (final row in [_needsNote('sell'), _entry('linked')]) {
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('Offline · read-only journal'), findsOneWidget);
      expect(tester.widget<TextField>(_note).readOnly, isTrue);
      expect(tester.widget<FilledButton>(_save).onPressed, isNull);
      expect(find.text('Gross amount'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }
    expect(repository.writes, 0);
  });

  testWidgets('empty journal hides the prompt and shows the empty state', (
    tester,
  ) async {
    final repository = _JournalRepository()
      ..trades.clear()
      ..entries.clear();
    await _pumpJournal(tester, repository);
    expect(find.text('Needs a note'), findsNothing);
    expect(find.text('No journal entries'), findsOneWidget);
  });
}

Finder _needsNote(String id) => find.byKey(ValueKey('journal-needs-note-$id'));
Finder _entry(String id) => find.byKey(ValueKey('journal-entry-$id'));
final _note = find.byKey(const Key('transaction-journal-note-field'));
final _save = find.byKey(const Key('transaction-journal-save-button'));

Future<void> _pumpJournal(
  WidgetTester tester,
  _JournalRepository repository,
) async {
  await pumpScreen(
    tester,
    JournalScreen(repository: repository),
    size: const Size(1100, 800),
  );
  await tester.pumpAndSettle();
}

Future<void> _selectFilter(
  WidgetTester tester,
  String filter,
  String option,
) async {
  final dropdown = find.byKey(Key('journal-$filter-filter'));
  await tester.tap(dropdown);
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).hitTestable().last);
  await tester.pumpAndSettle();
}

Note _freeNote(
  String title, {
  Asset? asset,
  int day = 1,
  String tag = 'review',
}) => Note(
  id: title,
  asset: asset,
  date: DateTime.utc(2026, 8, day),
  title: title,
  body: 'First line\nSecond line',
  tags: [tag],
);

Future<void> _tapText(WidgetTester tester, String label) async {
  final target = find.text(label).hitTestable().last;
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _selectNoteFilter(
  WidgetTester tester,
  String filter,
  String option,
) async {
  await tester.tap(find.byKey(Key('notes-$filter-filter')));
  await tester.pumpAndSettle();
  await _tapText(tester, option);
}

const _researchFund = Asset(
  ticker: 'VOO',
  name: 'Vanguard S&P 500 ETF',
  type: AssetType.etf,
  market: 'US',
  sector: '',
);

class _JournalRepository extends MockInvestmentRepository {
  @override
  Future<List<Asset>> searchMarketAssets(String query) async =>
      query.toUpperCase() == 'VOO' ? [_researchFund] : [];

  _JournalRepository({this.readOnly = false, this.cachedNotes})
    : super.seeded() {
    final apple = allAssets.firstWhere((asset) => asset.ticker == 'AAPL');
    final microsoft = allAssets.firstWhere((asset) => asset.ticker == 'MSFT');
    final nvidia = allAssets.firstWhere((asset) => asset.ticker == 'NVDA');
    final now = DateTime.now();
    DateTime daysAgo(int days) => now.subtract(Duration(days: days));

    final linked = testTransaction(
      id: 'linked',
      asset: microsoft,
      date: daysAgo(4),
    );
    trades.addAll([
      testTransaction(
        id: 'buy',
        asset: apple,
        date: daysAgo(89),
        quantity: 2,
        price: 50,
      ),
      linked,
      testTransaction(
        id: 'sell',
        asset: apple,
        type: TransactionType.sell,
        date: daysAgo(1),
        quantity: 2,
        fees: 2,
        memo: 'Original sell memo',
      ),
      testTransaction(id: 'old', asset: nvidia, date: daysAgo(91)),
      testTransaction(id: 'future', asset: nvidia, date: daysAgo(-1)),
      testTransaction(
        id: 'dividend',
        asset: microsoft,
        type: TransactionType.dividend,
        date: daysAgo(2),
      ),
    ]);
    entries.addAll([
      TradeJournalEntry(
        id: 'standalone',
        asset: apple,
        side: TransactionType.buy,
        date: daysAgo(120),
        memo: '',
        investmentRationale: 'First rationale line\nSecond rationale line',
        postTradeEvaluation: '',
        tags: const ['review'],
      ),
      TradeJournalEntry(
        id: 'linked',
        transactionId: linked.id,
        asset: linked.asset,
        side: linked.type,
        date: linked.date,
        memo: 'First memo line\nSecond memo line',
        investmentRationale: '',
        postTradeEvaluation: '',
        rating: TradeJournalRating.good,
        tags: const ['review', 'earnings'],
      ),
    ]);
  }

  final bool readOnly;
  final List<Note>? cachedNotes;

  @override
  Future<List<Note>> getNotes() async => cachedNotes ?? await super.getNotes();
  final trades = <TransactionRecord>[];
  final entries = <TradeJournalEntry>[];
  int writes = 0;

  @override
  RepositoryStorageStatus get storageStatus => readOnly
      ? const RepositoryStorageStatus(
          label: 'Offline cache',
          isServerBacked: true,
          isReadOnlyCache: true,
        )
      : super.storageStatus;

  @override
  Future<List<TransactionRecord>> getTransactions() async => List.of(trades);

  @override
  Future<List<TradeJournalEntry>> getEntries() async => List.of(entries);

  @override
  Future<void> saveEntry(TradeJournalEntry entry) async {
    writes++;
    entries.removeWhere((saved) => saved.id == entry.id);
    entries.add(entry);
  }
}
