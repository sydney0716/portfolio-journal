import 'package:flutter/material.dart';

import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/formatters.dart';
import '../widgets/section_panel.dart';
import '../widgets/compact_value_field.dart';
import '../widgets/data_state_views.dart';

part 'transaction_dialogs/transaction_journal_dialog.dart';
part 'transaction_dialogs/transaction_entry_dialog.dart';

const _transactionsPageSize = 20;

String _formatOptionalDate(DateTime? date) {
  return date == null ? '' : formatDate(date);
}

DateTime _dateOnly(DateTime date) {
  return DateTime(date.year, date.month, date.day);
}

bool _isSameDate(DateTime a, DateTime b) {
  return a.year == b.year && a.month == b.month && a.day == b.day;
}

DateTime? _parseDateInput(String value) {
  final text = value.trim();
  if (text.isEmpty) return null;
  final parts = text.split('-');
  if (parts.length != 3) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null) return null;

  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) {
    return null;
  }
  return _dateOnly(date);
}

class TransactionsScreen extends StatefulWidget {
  const TransactionsScreen({
    super.key,
    required this.repository,
    this.initialTicker = '',
    this.dataRevision = 0,
    this.onLedgerChanged,
  });

  final InvestmentRepository repository;
  final String initialTicker;
  final int dataRevision;
  final VoidCallback? onLedgerChanged;

  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen> {
  late Future<_TransactionsData> _future;
  var _filter = const _TransactionFilter();
  var _sortMode = _TransactionSortMode.current;
  var _pageIndex = 0;
  final Set<String> _expandedAssetGroups = {};

  @override
  void initState() {
    super.initState();
    _filter = _TransactionFilter(
      tickerQuery: widget.initialTicker,
      exactTicker: widget.initialTicker.isNotEmpty,
    );
    _future = _loadData();
  }

  @override
  void didUpdateWidget(TransactionsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dataRevision != widget.dataRevision ||
        oldWidget.repository != widget.repository) {
      _future = _loadData();
    }
  }

  void _reload() {
    setState(() {
      _future = _loadData();
      _pageIndex = 0;
    });
  }

  void _refreshCurrentWindow() {
    setState(() {
      _future = _loadData();
    });
  }

  Future<_TransactionsData> _loadData() async {
    final transactions = await widget.repository.getTransactions();
    final journalEntries = await widget.repository.getEntries();
    final snapshot = await widget.repository.getSnapshot();
    return _TransactionsData(
      transactions: transactions,
      journalEntries: journalEntries,
      realizedPnLByTransactionId: _realizedPnLByTransactionId(
        transactions,
        snapshot.exchangeRates,
      ),
    );
  }

  Map<String, _TransactionPnL> _realizedPnLByTransactionId(
    List<TransactionRecord> transactions,
    Map<String, double> exchangeRates,
  ) {
    try {
      final result = PortfolioAccounting.project(
        openingHoldings: const [],
        openingCashBalances: const {},
        transactions: transactions,
        exchangeRates: exchangeRates,
      );
      final grouped = <String, _TransactionPnL>{};
      for (final event in result.realizedEvents) {
        grouped.update(
          event.transactionId,
          (current) => current.add(event),
          ifAbsent: () => _TransactionPnL.fromEvent(event),
        );
      }
      return grouped;
    } on PortfolioAccountingException {
      return const {};
    }
  }

  Future<void> _showFilterDialog() async {
    final filter = await showDialog<_TransactionFilter>(
      context: context,
      builder: (context) => _TransactionFilterDialog(initialFilter: _filter),
    );
    if (filter == null || !mounted) return;
    setState(() {
      _filter = filter;
      _pageIndex = 0;
    });
  }

  void _clearFilters() {
    setState(() {
      _filter = const _TransactionFilter();
      _pageIndex = 0;
    });
  }

  void _setSortMode(_TransactionSortMode sortMode) {
    setState(() {
      _sortMode = sortMode;
      _pageIndex = 0;
      _expandedAssetGroups.clear();
    });
  }

  void _toggleAssetGroup(String ticker) {
    setState(() {
      if (_expandedAssetGroups.contains(ticker)) {
        _expandedAssetGroups.remove(ticker);
      } else {
        _expandedAssetGroups.add(ticker);
      }
    });
  }

  Future<void> _showAddDialog() async {
    if (widget.repository.effectiveStorageStatus.isReadOnlyCache) {
      _showReadOnlyCacheMessage();
      return;
    }
    final PortfolioSnapshot snapshot;
    try {
      snapshot = await widget.repository.getSnapshot();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not prepare transaction form: $error')),
      );
      return;
    }
    if (!mounted) return;

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => _TransactionDialog(
        assets: widget.repository.allAssets,
        availableQuantities: {
          for (final holding in snapshot.holdings)
            holding.asset.ticker: holding.quantity,
        },
        onSave: widget.repository.addTransaction,
      ),
    );
    if (saved == true && mounted) {
      _reload();
      widget.onLedgerChanged?.call();
    }
  }

  Future<void> _showJournalDialog(
    TransactionRecord transaction,
    TradeJournalEntry? entry,
    _TransactionPnL? pnl,
  ) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => _TransactionJournalDialog(
        transaction: transaction,
        entry: entry,
        pnl: pnl,
        isReadOnly: widget.repository.effectiveStorageStatus.isReadOnlyCache,
        onSave: widget.repository.saveEntry,
      ),
    );
    if (saved == true && mounted) _refreshCurrentWindow();
  }

  void _showReadOnlyCacheMessage() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'The server is offline. Cached records are read-only until it '
          'reconnects.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_TransactionsData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return DataLoadErrorView(
            title: 'Could not load transactions',
            error: snapshot.error,
            onRetry: _refreshCurrentWindow,
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final data = snapshot.data!;
        final transactions = data.transactions;
        final filteredTransactions = _filter.apply(
          transactions,
          data.journalEntriesByTransactionId,
        );
        return _buildPanel(
          transactions.isEmpty
              ? const _TransactionStateMessage(
                  icon: Icons.receipt_long_outlined,
                  title: 'No ledger entries yet',
                  message:
                      'Add a settled buy, sell, dividend, cash movement, fee, or tax entry.',
                )
              : filteredTransactions.isEmpty
              ? const _TransactionStateMessage(
                  icon: Icons.search_off_outlined,
                  title: 'No matching entries',
                  message: 'Clear filters or change the search.',
                )
              : _TransactionsWindow(
                  transactions: filteredTransactions,
                  journalEntriesByTransactionId:
                      data.journalEntriesByTransactionId,
                  realizedPnLByTransactionId: data.realizedPnLByTransactionId,
                  sortMode: _sortMode,
                  pageIndex: _pageIndex,
                  expandedAssetGroups: _expandedAssetGroups,
                  onEditJournal: _showJournalDialog,
                  onToggleAssetGroup: _toggleAssetGroup,
                  onPageChanged: (pageIndex) {
                    setState(() => _pageIndex = pageIndex);
                  },
                ),
        );
      },
    );
  }

  Widget _buildPanel(Widget child) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = AdaptiveLayout.of(context, width: constraints.maxWidth);
        return SingleChildScrollView(
          padding: layout.screenPadding,
          child: SectionPanel(
            title: '',
            actions: [
              _TransactionSortToggle(value: _sortMode, onChanged: _setSortMode),
              OutlinedButton.icon(
                key: const Key('transaction-filter-button'),
                onPressed: _showFilterDialog,
                icon: const Icon(Icons.filter_list),
                label: const Text('Filter'),
              ),
              if (_filter.isActive)
                IconButton(
                  key: const Key('transaction-clear-filter-button'),
                  tooltip: 'Clear filters',
                  onPressed: _clearFilters,
                  icon: const Icon(Icons.filter_list_off),
                ),
              FilledButton.icon(
                onPressed: _showAddDialog,
                icon: const Icon(Icons.add),
                label: const Text('Add entry'),
              ),
            ],
            child: child,
          ),
        );
      },
    );
  }
}

enum _TransactionSortMode {
  current('Current'),
  asset('Asset');

  const _TransactionSortMode(this.label);

  final String label;
}

class _TransactionSortToggle extends StatelessWidget {
  const _TransactionSortToggle({required this.value, required this.onChanged});

  final _TransactionSortMode value;
  final ValueChanged<_TransactionSortMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<_TransactionSortMode>(
      key: const Key('transaction-sort-toggle'),
      showSelectedIcon: false,
      segments: [
        for (final mode in _TransactionSortMode.values)
          ButtonSegment<_TransactionSortMode>(
            value: mode,
            label: Text(mode.label),
          ),
      ],
      selected: {value},
      onSelectionChanged: (selected) => onChanged(selected.single),
    );
  }
}

class _TransactionsData {
  const _TransactionsData({
    required this.transactions,
    required this.journalEntries,
    required this.realizedPnLByTransactionId,
  });

  final List<TransactionRecord> transactions;
  final List<TradeJournalEntry> journalEntries;
  final Map<String, _TransactionPnL> realizedPnLByTransactionId;

  Map<String, TradeJournalEntry> get journalEntriesByTransactionId {
    return {
      for (final entry in journalEntries)
        if (entry.transactionId != null) entry.transactionId!: entry,
    };
  }
}

class _TransactionPnL {
  const _TransactionPnL({
    required this.asset,
    required this.amount,
    required this.costBasis,
  });

  factory _TransactionPnL.fromEvent(RealizedPnLEvent event) {
    return _TransactionPnL(
      asset: event.asset,
      amount: event.realizedGainLoss,
      costBasis: event.costBasis,
    );
  }

  final Asset asset;
  final double amount;
  final double costBasis;

  double get percent => costBasis == 0 ? 0 : amount / costBasis;

  _TransactionPnL add(RealizedPnLEvent event) {
    return _TransactionPnL(
      asset: asset,
      amount: amount + event.realizedGainLoss,
      costBasis: costBasis + event.costBasis,
    );
  }
}

typedef _EditJournalCallback =
    void Function(
      TransactionRecord transaction,
      TradeJournalEntry? entry,
      _TransactionPnL? pnl,
    );

class _TransactionFilter {
  const _TransactionFilter({
    this.fromDate,
    this.toDate,
    this.exactDate,
    this.tickerQuery = '',
    this.exactTicker = false,
    this.tagQuery = '',
    this.rating,
  });

  final DateTime? fromDate;
  final DateTime? toDate;
  final DateTime? exactDate;
  final String tickerQuery;
  final bool exactTicker;
  final String tagQuery;
  final TradeJournalRating? rating;

  bool get isActive {
    return rating != null ||
        tagQuery.trim().isNotEmpty ||
        fromDate != null ||
        toDate != null ||
        exactDate != null ||
        tickerQuery.trim().isNotEmpty;
  }

  List<TransactionRecord> apply(
    List<TransactionRecord> transactions,
    Map<String, TradeJournalEntry> entries,
  ) {
    return transactions.where((transaction) {
      final entry = entries[transaction.id];
      if (rating != null && entry?.rating != rating) return false;
      final tag = tagQuery.trim().toLowerCase();
      if (tag.isNotEmpty &&
          !(entry?.tags.any((value) => value.toLowerCase().contains(tag)) ??
              false)) {
        return false;
      }
      return matches(transaction);
    }).toList();
  }

  bool matches(TransactionRecord transaction) {
    final transactionDate = _dateOnly(transaction.date);
    if (exactDate != null && !_isSameDate(transactionDate, exactDate!)) {
      return false;
    }
    if (exactDate == null) {
      if (fromDate != null && transactionDate.isBefore(fromDate!)) {
        return false;
      }
      if (toDate != null && transactionDate.isAfter(toDate!)) {
        return false;
      }
    }

    final query = tickerQuery.trim().toUpperCase();
    if (query.isEmpty) return true;
    if (exactTicker) {
      return transaction.asset.ticker.toUpperCase() == query ||
          transaction.linkedAsset?.ticker.toUpperCase() == query;
    }
    return (transaction.linkedAsset?.ticker.toUpperCase().contains(query) ??
            false) ||
        transaction.asset.ticker.toUpperCase().contains(query) ||
        transaction.asset.name.toUpperCase().contains(query);
  }
}

class _TransactionsWindow extends StatelessWidget {
  const _TransactionsWindow({
    required this.transactions,
    required this.journalEntriesByTransactionId,
    required this.realizedPnLByTransactionId,
    required this.sortMode,
    required this.pageIndex,
    required this.expandedAssetGroups,
    required this.onEditJournal,
    required this.onToggleAssetGroup,
    required this.onPageChanged,
  });

  final List<TransactionRecord> transactions;
  final Map<String, TradeJournalEntry> journalEntriesByTransactionId;
  final Map<String, _TransactionPnL> realizedPnLByTransactionId;
  final _TransactionSortMode sortMode;
  final int pageIndex;
  final Set<String> expandedAssetGroups;
  final _EditJournalCallback onEditJournal;
  final ValueChanged<String> onToggleAssetGroup;
  final ValueChanged<int> onPageChanged;

  @override
  Widget build(BuildContext context) {
    final sortedTransactions = _sortedTransactions();
    final pageCount = (sortedTransactions.length / _transactionsPageSize)
        .ceil();
    final effectivePageIndex = pageIndex.clamp(0, pageCount - 1).toInt();
    final startIndex = effectivePageIndex * _transactionsPageSize;
    final endIndex = (startIndex + _transactionsPageSize)
        .clamp(0, sortedTransactions.length)
        .toInt();
    final visibleTransactions = sortedTransactions.sublist(
      startIndex,
      endIndex,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TransactionWindowControls(
          startIndex: startIndex,
          endIndex: endIndex,
          totalCount: sortedTransactions.length,
          hasPrevious: effectivePageIndex > 0,
          hasNext: effectivePageIndex < pageCount - 1,
          onPrevious: () => onPageChanged(effectivePageIndex - 1),
          onNext: () => onPageChanged(effectivePageIndex + 1),
        ),
        const SizedBox(height: 10),
        if (sortMode == _TransactionSortMode.asset)
          _GroupedTransactionsView(
            transactions: visibleTransactions,
            journalEntriesByTransactionId: journalEntriesByTransactionId,
            realizedPnLByTransactionId: realizedPnLByTransactionId,
            expandedAssetGroups: expandedAssetGroups,
            onToggleAssetGroup: onToggleAssetGroup,
            onEditJournal: onEditJournal,
          )
        else
          _TransactionsTable(
            transactions: visibleTransactions,
            journalEntriesByTransactionId: journalEntriesByTransactionId,
            realizedPnLByTransactionId: realizedPnLByTransactionId,
            onEditJournal: onEditJournal,
          ),
      ],
    );
  }

  List<TransactionRecord> _sortedTransactions() {
    if (sortMode == _TransactionSortMode.current) return transactions;
    final sorted = [...transactions];
    sorted.sort((a, b) {
      final assetCompare = a.asset.ticker.compareTo(b.asset.ticker);
      if (assetCompare != 0) return assetCompare;
      final dateCompare = b.date.compareTo(a.date);
      if (dateCompare != 0) return dateCompare;
      return b.id.compareTo(a.id);
    });
    return sorted;
  }
}

class _GroupedTransactionsView extends StatelessWidget {
  const _GroupedTransactionsView({
    required this.transactions,
    required this.journalEntriesByTransactionId,
    required this.realizedPnLByTransactionId,
    required this.expandedAssetGroups,
    required this.onToggleAssetGroup,
    required this.onEditJournal,
  });

  final List<TransactionRecord> transactions;
  final Map<String, TradeJournalEntry> journalEntriesByTransactionId;
  final Map<String, _TransactionPnL> realizedPnLByTransactionId;
  final Set<String> expandedAssetGroups;
  final ValueChanged<String> onToggleAssetGroup;
  final _EditJournalCallback onEditJournal;

  @override
  Widget build(BuildContext context) {
    final groups = _groups();
    return Column(
      children: [
        for (var index = 0; index < groups.length; index++) ...[
          if (index > 0) const Divider(height: 1, color: AppTheme.border),
          _AssetTransactionGroup(
            group: groups[index],
            expanded: expandedAssetGroups.contains(groups[index].ticker),
            journalEntriesByTransactionId: journalEntriesByTransactionId,
            realizedPnLByTransactionId: realizedPnLByTransactionId,
            onToggle: () => onToggleAssetGroup(groups[index].ticker),
            onEditJournal: onEditJournal,
          ),
        ],
      ],
    );
  }

  List<_AssetTransactionGroupData> _groups() {
    final grouped = <String, List<TransactionRecord>>{};
    for (final transaction in transactions) {
      grouped.putIfAbsent(transaction.asset.ticker, () => []).add(transaction);
    }
    return [
      for (final entry in grouped.entries)
        _AssetTransactionGroupData(
          ticker: entry.key,
          transactions: entry.value,
        ),
    ];
  }
}

class _AssetTransactionGroupData {
  const _AssetTransactionGroupData({
    required this.ticker,
    required this.transactions,
  });

  final String ticker;
  final List<TransactionRecord> transactions;
}

class _AssetTransactionGroup extends StatelessWidget {
  const _AssetTransactionGroup({
    required this.group,
    required this.expanded,
    required this.journalEntriesByTransactionId,
    required this.realizedPnLByTransactionId,
    required this.onToggle,
    required this.onEditJournal,
  });

  final _AssetTransactionGroupData group;
  final bool expanded;
  final Map<String, TradeJournalEntry> journalEntriesByTransactionId;
  final Map<String, _TransactionPnL> realizedPnLByTransactionId;
  final VoidCallback onToggle;
  final _EditJournalCallback onEditJournal;

  @override
  Widget build(BuildContext context) {
    final count = group.transactions.length;
    return Column(
      children: [
        InkWell(
          key: Key('transaction-asset-group-${group.ticker}'),
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Icon(
                  expanded
                      ? Icons.keyboard_arrow_down
                      : Icons.keyboard_arrow_right,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    group.ticker,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '$count ${count == 1 ? 'transaction' : 'transactions'}',
                  style: const TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.only(left: 18, bottom: 8),
            child: _TransactionsTable(
              transactions: group.transactions,
              journalEntriesByTransactionId: journalEntriesByTransactionId,
              realizedPnLByTransactionId: realizedPnLByTransactionId,
              onEditJournal: onEditJournal,
            ),
          ),
      ],
    );
  }
}

class _TransactionWindowControls extends StatelessWidget {
  const _TransactionWindowControls({
    required this.startIndex,
    required this.endIndex,
    required this.totalCount,
    required this.hasPrevious,
    required this.hasNext,
    required this.onPrevious,
    required this.onNext,
  });

  final int startIndex;
  final int endIndex;
  final int totalCount;
  final bool hasPrevious;
  final bool hasNext;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Text(
          '${startIndex + 1}-$endIndex of $totalCount',
          style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
        ),
        const SizedBox(width: 8),
        IconButton(
          key: const Key('transaction-window-previous-button'),
          tooltip: 'Previous transaction window',
          onPressed: hasPrevious ? onPrevious : null,
          icon: const Icon(Icons.chevron_left),
        ),
        IconButton(
          key: const Key('transaction-window-next-button'),
          tooltip: 'Next transaction window',
          onPressed: hasNext ? onNext : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }
}

class _TransactionsTable extends StatelessWidget {
  const _TransactionsTable({
    required this.transactions,
    required this.journalEntriesByTransactionId,
    required this.realizedPnLByTransactionId,
    required this.onEditJournal,
  });

  final List<TransactionRecord> transactions;
  final Map<String, TradeJournalEntry> journalEntriesByTransactionId;
  final Map<String, _TransactionPnL> realizedPnLByTransactionId;
  final _EditJournalCallback onEditJournal;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = AdaptiveLayout.of(context, width: constraints.maxWidth);
        final metrics = layout.tableMetrics;
        if (layout.isCompact) {
          return _CompactTransactionsList(
            transactions: transactions,
            journalEntriesByTransactionId: journalEntriesByTransactionId,
            realizedPnLByTransactionId: realizedPnLByTransactionId,
            onEditJournal: onEditJournal,
          );
        }

        final targetMinWidth = metrics.minWidth(
          compact: 640,
          wide: 860,
          desktop: 1000,
        );
        final minTableWidth = constraints.maxWidth < targetMinWidth
            ? targetMinWidth
            : constraints.maxWidth;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: minTableWidth),
            child: DataTable(
              showCheckboxColumn: false,
              columnSpacing: metrics.columnSpacing,
              dataRowMinHeight: metrics.dataRowMinHeight,
              dataRowMaxHeight: metrics.dataRowMaxHeight,
              headingRowHeight: metrics.headingRowHeight,
              horizontalMargin: metrics.horizontalMargin,
              headingTextStyle: metrics.headingTextStyle,
              dataTextStyle: metrics.dataTextStyle,
              columns: const [
                DataColumn(label: Text('Date')),
                DataColumn(label: Text('Type')),
                DataColumn(label: Text('Asset')),
                DataColumn(label: Text('Qty'), numeric: true),
                DataColumn(label: Text('Price'), numeric: true),
                DataColumn(label: Text('P&L'), numeric: true),
                DataColumn(label: Text('Note')),
              ],
              rows: [
                for (final transaction in transactions)
                  DataRow(
                    onSelectChanged: (_) => onEditJournal(
                      transaction,
                      journalEntriesByTransactionId[transaction.id],
                      realizedPnLByTransactionId[transaction.id],
                    ),
                    cells: [
                      DataCell(Text(formatDate(transaction.date))),
                      DataCell(
                        Text(
                          transaction.typeLabel,
                          style: TextStyle(
                            color: _cashImpactColor(transaction),
                          ),
                        ),
                      ),
                      DataCell(Text(transaction.asset.ticker)),
                      DataCell(Text(_formatQuantity(transaction))),
                      DataCell(Text(_formatPrice(transaction))),
                      DataCell(
                        _TransactionPnLText(
                          pnl: realizedPnLByTransactionId[transaction.id],
                        ),
                      ),
                      DataCell(
                        _TransactionNoteCell(
                          transaction: transaction,
                          entry: journalEntriesByTransactionId[transaction.id],
                          pnl: realizedPnLByTransactionId[transaction.id],
                          width: metrics.memoColumnWidth,
                          onEditJournal: onEditJournal,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  static String _formatQuantity(TransactionRecord transaction) {
    if (!transaction.hasQuantity) return '-';
    return formatQuantity(transaction.quantity);
  }

  static String _formatPrice(TransactionRecord transaction) {
    return formatCurrency(
      transaction.price,
      currency: transaction.linkedAsset?.currency ?? transaction.asset.currency,
    );
  }

  static String formatPnL(_TransactionPnL pnl) {
    final formattedAmount = formatCurrency(
      pnl.amount,
      currency: pnl.asset.currency,
    );
    final signedAmount = pnl.amount > 0 ? '+$formattedAmount' : formattedAmount;
    final formattedPercent = formatPercent(pnl.percent);
    final signedPercent = pnl.percent > 0
        ? '+$formattedPercent'
        : formattedPercent;
    return '$signedAmount ($signedPercent)';
  }

  static Color _cashImpactColor(TransactionRecord transaction) {
    if (transaction.cashImpact > 0) return AppTheme.positive;
    if (transaction.cashImpact < 0) return AppTheme.negative;
    return AppTheme.textMuted;
  }

  static String noteFor(
    TransactionRecord transaction,
    TradeJournalEntry? entry,
  ) {
    final journalMemo = entry?.memo.trim() ?? '';
    if (journalMemo.isNotEmpty) return journalMemo;
    final transactionMemo = transaction.memo.trim();
    if (transactionMemo.isNotEmpty) return transactionMemo;
    return 'No note';
  }
}

class _TransactionPnLText extends StatelessWidget {
  const _TransactionPnLText({required this.pnl});

  final _TransactionPnL? pnl;

  @override
  Widget build(BuildContext context) {
    final value = pnl;
    if (value == null) {
      return const Text('-', style: TextStyle(color: AppTheme.textMuted));
    }
    return Text(
      _TransactionsTable.formatPnL(value),
      style: TextStyle(
        color: value.amount > 0
            ? AppTheme.positive
            : value.amount < 0
            ? AppTheme.negative
            : AppTheme.textMuted,
      ),
    );
  }
}

class _CompactTransactionsList extends StatelessWidget {
  const _CompactTransactionsList({
    required this.transactions,
    required this.journalEntriesByTransactionId,
    required this.realizedPnLByTransactionId,
    required this.onEditJournal,
  });

  final List<TransactionRecord> transactions;
  final Map<String, TradeJournalEntry> journalEntriesByTransactionId;
  final Map<String, _TransactionPnL> realizedPnLByTransactionId;
  final _EditJournalCallback onEditJournal;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var index = 0; index < transactions.length; index++) ...[
          if (index > 0) const Divider(height: 1, color: AppTheme.border),
          _CompactTransactionRow(
            transaction: transactions[index],
            entry: journalEntriesByTransactionId[transactions[index].id],
            pnl: realizedPnLByTransactionId[transactions[index].id],
            onEditJournal: onEditJournal,
          ),
        ],
      ],
    );
  }
}

class _TransactionNoteCell extends StatelessWidget {
  const _TransactionNoteCell({
    required this.transaction,
    required this.entry,
    required this.pnl,
    required this.width,
    required this.onEditJournal,
  });

  final TransactionRecord transaction;
  final TradeJournalEntry? entry;
  final _TransactionPnL? pnl;
  final double width;
  final _EditJournalCallback onEditJournal;

  @override
  Widget build(BuildContext context) {
    final note = _TransactionsTable.noteFor(transaction, entry);
    final isEmpty = note == 'No note';
    return SizedBox(
      width: width,
      child: Row(
        children: [
          Expanded(
            child: Text(
              note,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: isEmpty ? AppTheme.textMuted : null),
            ),
          ),
          SizedBox(
            width: 32,
            height: 32,
            child: IconButton(
              key: Key('transaction-journal-button-${transaction.id}'),
              tooltip: 'Open trade journal',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              onPressed: () => onEditJournal(transaction, entry, pnl),
              icon: const Icon(Icons.note_alt_outlined, size: 18),
            ),
          ),
        ],
      ),
    );
  }
}

class _CompactTransactionRow extends StatelessWidget {
  const _CompactTransactionRow({
    required this.transaction,
    required this.entry,
    required this.pnl,
    required this.onEditJournal,
  });

  final TransactionRecord transaction;
  final TradeJournalEntry? entry;
  final _TransactionPnL? pnl;
  final _EditJournalCallback onEditJournal;

  @override
  Widget build(BuildContext context) {
    final typeColor = _TransactionsTable._cashImpactColor(transaction);
    final note = _TransactionsTable.noteFor(transaction, entry);
    final isEmptyNote = note == 'No note';
    return Semantics(
      container: true,
      label:
          '${transaction.typeLabel} ${transaction.asset.ticker}, ${formatDate(transaction.date)}, quantity ${_TransactionsTable._formatQuantity(transaction)}, price ${_TransactionsTable._formatPrice(transaction)}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    transaction.asset.ticker,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  formatDate(transaction.date),
                  style: const TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 4,
                  child: CompactValueField(
                    label: 'Type',
                    value: transaction.typeLabel,
                    valueColor: typeColor,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 3,
                  child: CompactValueField(
                    label: 'Qty',
                    value: _TransactionsTable._formatQuantity(transaction),
                    textAlign: TextAlign.right,
                    crossAxisAlignment: CrossAxisAlignment.end,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 4,
                  child: CompactValueField(
                    label: 'Price',
                    value: _TransactionsTable._formatPrice(transaction),
                    textAlign: TextAlign.right,
                    crossAxisAlignment: CrossAxisAlignment.end,
                  ),
                ),
              ],
            ),
            if (pnl != null) ...[
              const SizedBox(height: 8),
              CompactValueField(
                label: 'P&L',
                value: _TransactionsTable.formatPnL(pnl!),
                valueColor: pnl!.amount > 0
                    ? AppTheme.positive
                    : pnl!.amount < 0
                    ? AppTheme.negative
                    : AppTheme.textMuted,
              ),
            ],
            const SizedBox(height: 8),
            _CompactTransactionNoteRow(
              transaction: transaction,
              entry: entry,
              pnl: pnl,
              note: note,
              isEmptyNote: isEmptyNote,
              onEditJournal: onEditJournal,
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactTransactionNoteRow extends StatelessWidget {
  const _CompactTransactionNoteRow({
    required this.transaction,
    required this.entry,
    required this.pnl,
    required this.note,
    required this.isEmptyNote,
    required this.onEditJournal,
  });

  final TransactionRecord transaction;
  final TradeJournalEntry? entry;
  final _TransactionPnL? pnl;
  final String note;
  final bool isEmptyNote;
  final _EditJournalCallback onEditJournal;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            note,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: isEmptyNote ? AppTheme.textMuted : null,
              fontSize: 12,
            ),
          ),
        ),
        IconButton(
          key: Key('transaction-journal-button-${transaction.id}'),
          tooltip: 'Open trade journal',
          visualDensity: VisualDensity.compact,
          onPressed: () => onEditJournal(transaction, entry, pnl),
          icon: const Icon(Icons.note_alt_outlined, size: 18),
        ),
      ],
    );
  }
}

class _TransactionFilterDialog extends StatefulWidget {
  const _TransactionFilterDialog({required this.initialFilter});

  final _TransactionFilter initialFilter;

  @override
  State<_TransactionFilterDialog> createState() =>
      _TransactionFilterDialogState();
}

class _TransactionFilterDialogState extends State<_TransactionFilterDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _tag = TextEditingController(text: widget.initialFilter.tagQuery);
  late TradeJournalRating? _rating = widget.initialFilter.rating;
  late final TextEditingController _ticker = TextEditingController(
    text: widget.initialFilter.tickerQuery,
  );
  late final TextEditingController _exactDate = TextEditingController(
    text: _formatOptionalDate(widget.initialFilter.exactDate),
  );
  late final TextEditingController _fromDate = TextEditingController(
    text: _formatOptionalDate(widget.initialFilter.fromDate),
  );
  late final TextEditingController _toDate = TextEditingController(
    text: _formatOptionalDate(widget.initialFilter.toDate),
  );

  @override
  void dispose() {
    _tag.dispose();
    _ticker.dispose();
    _exactDate.dispose();
    _fromDate.dispose();
    _toDate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Filter transactions'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<TradeJournalRating>(
                key: const Key('transaction-filter-rating'),
                initialValue: _rating,
                decoration: const InputDecoration(labelText: 'Journal rating'),
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('Any rating'),
                  ),
                  for (final rating in TradeJournalRating.values)
                    DropdownMenuItem(value: rating, child: Text(rating.label)),
                ],
                onChanged: (value) => setState(() => _rating = value),
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: const Key('transaction-filter-tag'),
                controller: _tag,
                decoration: const InputDecoration(labelText: 'Journal tag'),
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: const Key('transaction-filter-ticker-field'),
                controller: _ticker,
                decoration: const InputDecoration(labelText: 'Ticker'),
                textCapitalization: TextCapitalization.characters,
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: const Key('transaction-filter-exact-date-field'),
                controller: _exactDate,
                decoration: const InputDecoration(labelText: 'Day'),
                keyboardType: TextInputType.datetime,
                validator: _validateOptionalDate,
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      key: const Key('transaction-filter-from-date-field'),
                      controller: _fromDate,
                      decoration: const InputDecoration(labelText: 'From'),
                      keyboardType: TextInputType.datetime,
                      validator: _validateOptionalDate,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      key: const Key('transaction-filter-to-date-field'),
                      controller: _toDate,
                      decoration: const InputDecoration(labelText: 'To'),
                      keyboardType: TextInputType.datetime,
                      validator: _validateToDate,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('transaction-filter-clear-button'),
          onPressed: () =>
              Navigator.of(context).pop(const _TransactionFilter()),
          child: const Text('Clear'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('transaction-filter-apply-button'),
          onPressed: _apply,
          child: const Text('Apply'),
        ),
      ],
    );
  }

  void _apply() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      _TransactionFilter(
        tickerQuery: _ticker.text.trim(),
        tagQuery: _tag.text.trim(),
        rating: _rating,
        exactDate: _parseDateInput(_exactDate.text),
        fromDate: _parseDateInput(_fromDate.text),
        toDate: _parseDateInput(_toDate.text),
      ),
    );
  }

  String? _validateOptionalDate(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    return _parseDateInput(text) == null ? 'Use YYYY-MM-DD' : null;
  }

  String? _validateToDate(String? value) {
    final dateError = _validateOptionalDate(value);
    if (dateError != null) return dateError;
    final fromDate = _parseDateInput(_fromDate.text);
    final toDate = _parseDateInput(value ?? '');
    if (fromDate != null && toDate != null && toDate.isBefore(fromDate)) {
      return 'Before from date';
    }
    return null;
  }
}

class _TransactionStateMessage extends StatelessWidget {
  const _TransactionStateMessage({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 220),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: AppTheme.textMuted),
              const SizedBox(height: 12),
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppTheme.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
