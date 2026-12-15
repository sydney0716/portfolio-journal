import 'dart:convert';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/formatters.dart';
import '../utils/transaction_pnl.dart';
import '../widgets/data_state_views.dart';
import '../widgets/note_markdown.dart';
import 'note_editor.dart';
import 'transaction_dialogs/transaction_journal_dialog.dart';

part 'journal_notes_tab.dart';

class JournalScreen extends StatefulWidget {
  const JournalScreen({
    super.key,
    required this.repository,
    this.dataRevision = 0,
    this.onLedgerChanged,
  });

  final InvestmentRepository repository;
  final int dataRevision;
  final VoidCallback? onLedgerChanged;

  @override
  State<JournalScreen> createState() => _JournalScreenState();
}

class _JournalScreenState extends State<JournalScreen> {
  late Future<_JournalData> _future;
  String? _assetTicker;
  TradeJournalRating? _rating;
  String? _tag;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(JournalScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      _assetTicker = null;
      _rating = null;
      _tag = null;
    }
    if (oldWidget.repository != widget.repository ||
        oldWidget.dataRevision != widget.dataRevision) {
      _future = _load();
    }
  }

  Future<_JournalData> _load() async {
    final repository = widget.repository;
    final transactions = await repository.getTransactions();
    final entries = await repository.getEntries();
    final snapshot = await repository.getSnapshot();
    return _JournalData(
      transactions: {
        for (final transaction in transactions) transaction.id: transaction,
      },
      entries: [...entries]..sort((a, b) => b.date.compareTo(a.date)),
      pnl: TransactionPnL.byTransactionId(transactions, snapshot.exchangeRates),
    );
  }

  void _reload() {
    final future = _load();
    setState(() {
      _future = future;
    });
  }

  Future<void> _openJournal({
    TransactionRecord? transaction,
    TradeJournalEntry? entry,
    TransactionPnL? pnl,
  }) async {
    final repository = widget.repository;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => TransactionJournalDialog(
        transaction: transaction,
        entry: entry,
        pnl: pnl,
        isReadOnly: repository.storageStatus.isReadOnlyCache,
        onSave: repository.saveEntry,
      ),
    );
    if (saved != true || !mounted || repository != widget.repository) return;
    _reload();
    widget.onLedgerChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          const TabBar(
            tabs: [
              Tab(text: 'Trades'),
              Tab(text: 'Notes'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _buildTrades(),
                _JournalNotesTab(
                  repository: widget.repository,
                  dataRevision: widget.dataRevision,
                  onLedgerChanged: widget.onLedgerChanged,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTrades() {
    return FutureBuilder<_JournalData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return DataLoadErrorView(
            title: 'Could not load journal',
            error: snapshot.error,
            onRetry: _reload,
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return _buildJournal(context, snapshot.data!);
      },
    );
  }

  Widget _buildJournal(BuildContext context, _JournalData data) {
    final needsNote = data.needsNote(DateTime.now());
    final assets = {
      for (final entry in data.entries) entry.asset.ticker: entry.asset.name,
    };
    final orderedTickers = assets.keys.toList()
      ..sort((a, b) => assets[a]!.compareTo(assets[b]!));
    final tags = {for (final entry in data.entries) ...entry.tags}.toList()
      ..sort();
    final assetTicker = assets.containsKey(_assetTicker) ? _assetTicker : null;
    final tag = tags.contains(_tag) ? _tag : null;
    final entries = data.entries.where((entry) {
      return (assetTicker == null || entry.asset.ticker == assetTicker) &&
          (_rating == null || entry.rating == _rating) &&
          (tag == null || entry.tags.contains(tag));
    }).toList();

    final layout = AdaptiveLayout.of(context);
    final titleStyle = Theme.of(context).textTheme.titleMedium;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: layout.screenPadding,
          sliver: SliverMainAxisGroup(
            slivers: [
              if (needsNote.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Text('Needs a note', style: titleStyle),
                ),
                SliverList.builder(
                  itemCount: needsNote.length,
                  itemBuilder: (context, index) {
                    final trade = needsNote[index];
                    final summary =
                        '${formatTransactionQuantity(trade)} @ '
                        '${formatTransactionPrice(trade)}';
                    return ListTile(
                      key: ValueKey('journal-needs-note-${trade.id}'),
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${formatDate(trade.date)} · ${trade.typeLabel} · '
                        '${trade.asset.name} · $summary',
                      ),
                      onTap: () => _openJournal(
                        transaction: trade,
                        pnl: data.pnl[trade.id],
                      ),
                    );
                  },
                ),
                SliverToBoxAdapter(child: SizedBox(height: layout.sectionGap)),
              ],
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (data.entries.isNotEmpty) ...[
                      const SizedBox(height: AppTheme.space12),
                      Wrap(
                        spacing: AppTheme.space12,
                        runSpacing: AppTheme.space8,
                        children: [
                          _JournalFilter<String>(
                            key: const Key('journal-asset-filter'),
                            label: 'Asset',
                            value: assetTicker,
                            options: {
                              for (final ticker in orderedTickers)
                                ticker: assets[ticker]!,
                            },
                            onChanged: (value) =>
                                setState(() => _assetTicker = value),
                          ),
                          _JournalFilter<TradeJournalRating>(
                            key: const Key('journal-rating-filter'),
                            label: 'Rating',
                            value: _rating,
                            options: {
                              for (final rating in TradeJournalRating.values)
                                rating: rating.label,
                            },
                            onChanged: (value) =>
                                setState(() => _rating = value),
                          ),
                          _JournalFilter<String>(
                            key: const Key('journal-tag-filter'),
                            label: 'Tag',
                            value: tag,
                            options: {for (final tag in tags) tag: tag},
                            onChanged: (value) => setState(() => _tag = value),
                          ),
                        ],
                      ),
                    ],
                    if (entries.isEmpty) ...[
                      const SizedBox(height: AppTheme.space16),
                      const Text('No journal entries'),
                    ],
                  ],
                ),
              ),
              SliverList.builder(
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  final memo = entry.memo.trim();
                  final preview = const LineSplitter()
                      .convert(
                        memo.isEmpty ? entry.investmentRationale.trim() : memo,
                      )
                      .firstOrNull;
                  return ListTile(
                    key: ValueKey('journal-entry-${entry.id}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${formatDate(entry.date)} · ${entry.side.label} · ${entry.asset.name}',
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text([entry.rating.label, ...entry.tags].join(' · ')),
                        if (preview != null)
                          Text(
                            preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                    onTap: () => _openJournal(
                      transaction: data.transactions[entry.transactionId],
                      entry: entry,
                      pnl: data.pnl[entry.transactionId],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _JournalData {
  const _JournalData({
    required this.transactions,
    required this.entries,
    required this.pnl,
  });

  final Map<String, TransactionRecord> transactions;
  final List<TradeJournalEntry> entries;
  final Map<String, TransactionPnL> pnl;

  List<TransactionRecord> needsNote(DateTime now) {
    final cutoff = now.subtract(const Duration(days: 90));
    final journaledIds = {for (final entry in entries) entry.transactionId};
    return [
      for (final transaction in transactions.values)
        if ((transaction.type == TransactionType.buy ||
                transaction.type == TransactionType.sell) &&
            !transaction.date.isBefore(cutoff) &&
            !transaction.date.isAfter(now) &&
            !journaledIds.contains(transaction.id))
          transaction,
    ]..sort((a, b) => b.date.compareTo(a.date));
  }
}

class _JournalFilter<T> extends StatelessWidget {
  const _JournalFilter({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final T? value;
  final Map<T, String> options;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 200,
      child: InputDecorator(
        decoration: InputDecoration(labelText: label),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            value: value,
            isExpanded: true,
            isDense: true,
            items: [
              const DropdownMenuItem(child: Text('Any')),
              for (final option in options.entries)
                DropdownMenuItem(
                  value: option.key,
                  child: Text(option.value, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: onChanged,
          ),
        ),
      ),
    );
  }
}
