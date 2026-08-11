import 'package:flutter/material.dart';

import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/formatters.dart';
import '../widgets/section_panel.dart';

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
  const TransactionsScreen({super.key, required this.repository});

  final InvestmentRepository repository;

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
    _future = _loadData();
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
    return _TransactionsData(
      transactions: transactions,
      journalEntries: journalEntries,
      realizedPnLByTransactionId: _realizedPnLByTransactionId(transactions),
    );
  }

  Map<String, _TransactionPnL> _realizedPnLByTransactionId(
    List<TransactionRecord> transactions,
  ) {
    try {
      final result = PortfolioAccounting.project(
        openingHoldings: const [],
        openingCashBalances: const {},
        transactions: transactions,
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

    final transaction = await showDialog<TransactionRecord>(
      context: context,
      builder: (context) => _TransactionDialog(
        assets: widget.repository.allAssets,
        availableQuantities: {
          for (final holding in snapshot.holdings)
            holding.asset.ticker: holding.quantity,
        },
      ),
    );
    if (transaction != null) {
      try {
        await widget.repository.addTransaction(transaction);
        if (!mounted) return;
        _reload();
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save ledger entry: $error')),
        );
      }
    }
  }

  Future<void> _showJournalDialog(
    TransactionRecord transaction,
    TradeJournalEntry? entry,
    _TransactionPnL? pnl,
  ) async {
    if (widget.repository.effectiveStorageStatus.isReadOnlyCache) {
      _showReadOnlyCacheMessage();
      return;
    }
    final updated = await showDialog<TradeJournalEntry>(
      context: context,
      builder: (context) => _TransactionJournalDialog(
        transaction: transaction,
        entry: entry,
        pnl: pnl,
      ),
    );
    if (updated == null) return;
    try {
      await widget.repository.saveEntry(updated);
      if (!mounted) return;
      _refreshCurrentWindow();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save journal entry: $error')),
      );
    }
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
          return _buildPanel(
            _TransactionStateMessage(
              icon: Icons.error_outline,
              title: 'Could not load transactions',
              message: snapshot.error.toString(),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final data = snapshot.data!;
        final transactions = data.transactions;
        final filteredTransactions = _filter.apply(transactions);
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
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        textStyle: WidgetStateProperty.all(
          const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
      ),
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
  });

  final DateTime? fromDate;
  final DateTime? toDate;
  final DateTime? exactDate;
  final String tickerQuery;

  bool get isActive {
    return fromDate != null ||
        toDate != null ||
        exactDate != null ||
        tickerQuery.trim().isNotEmpty;
  }

  List<TransactionRecord> apply(List<TransactionRecord> transactions) {
    return transactions.where(matches).toList();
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
    return transaction.asset.ticker.toUpperCase().contains(query) ||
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
          assetName: entry.value.first.asset.name,
          transactions: entry.value,
        ),
    ];
  }
}

class _AssetTransactionGroupData {
  const _AssetTransactionGroupData({
    required this.ticker,
    required this.assetName,
    required this.transactions,
  });

  final String ticker;
  final String assetName;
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
      currency: transaction.asset.currency,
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
                  child: _CompactTransactionField(
                    label: 'Type',
                    value: transaction.typeLabel,
                    valueColor: typeColor,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 3,
                  child: _CompactTransactionField(
                    label: 'Qty',
                    value: _TransactionsTable._formatQuantity(transaction),
                    textAlign: TextAlign.right,
                    crossAxisAlignment: CrossAxisAlignment.end,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 4,
                  child: _CompactTransactionField(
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
              _CompactTransactionField(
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

class _CompactTransactionField extends StatelessWidget {
  const _CompactTransactionField({
    required this.label,
    required this.value,
    this.valueColor,
    this.textAlign = TextAlign.left,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final TextAlign textAlign;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    final alignment = textAlign == TextAlign.right
        ? Alignment.centerRight
        : Alignment.centerLeft;
    return Column(
      crossAxisAlignment: crossAxisAlignment,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: textAlign,
          style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
        ),
        const SizedBox(height: 3),
        Align(
          alignment: alignment,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: alignment,
            child: Text(
              value,
              maxLines: 1,
              textAlign: textAlign,
              style: TextStyle(
                color: valueColor,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _TransactionJournalDialog extends StatefulWidget {
  const _TransactionJournalDialog({
    required this.transaction,
    this.entry,
    this.pnl,
  });

  final TransactionRecord transaction;
  final TradeJournalEntry? entry;
  final _TransactionPnL? pnl;

  @override
  State<_TransactionJournalDialog> createState() =>
      _TransactionJournalDialogState();
}

class _TransactionJournalDialogState extends State<_TransactionJournalDialog> {
  late final TextEditingController _note = TextEditingController(
    text: _initialNote,
  );
  late final TextEditingController _assessment = TextEditingController(
    text: widget.entry?.postTradeEvaluation ?? '',
  );
  late TradeJournalRating _rating =
      widget.entry?.rating ?? TradeJournalRating.moderate;

  String get _initialNote {
    final journalNote = widget.entry?.memo.trim() ?? '';
    if (journalNote.isNotEmpty) return journalNote;
    return widget.transaction.memo;
  }

  @override
  void dispose() {
    _note.dispose();
    _assessment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final transaction = widget.transaction;
    return AlertDialog(
      title: const Text('Trade journal'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                transaction.asset.name,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 16,
                runSpacing: 10,
                children: [
                  _JournalFact(
                    label: 'Date',
                    value: formatDate(transaction.date),
                  ),
                  _JournalFact(
                    label: 'Quantity',
                    value: _TransactionsTable._formatQuantity(transaction),
                  ),
                  _JournalFact(
                    label: 'Price',
                    value: _TransactionsTable._formatPrice(transaction),
                  ),
                  if (widget.pnl != null)
                    _JournalFact(
                      label: 'P&L',
                      value: _TransactionsTable.formatPnL(widget.pnl!),
                      valueColor: widget.pnl!.amount > 0
                          ? AppTheme.positive
                          : widget.pnl!.amount < 0
                          ? AppTheme.negative
                          : AppTheme.textMuted,
                    ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('transaction-journal-note-field'),
                controller: _note,
                decoration: const InputDecoration(labelText: 'Note'),
                maxLines: 5,
              ),
              const SizedBox(height: 16),
              Text('Result', style: Theme.of(context).textTheme.labelMedium),
              const SizedBox(height: 8),
              SegmentedButton<TradeJournalRating>(
                key: const Key('transaction-journal-rating-control'),
                showSelectedIcon: false,
                segments: [
                  for (final rating in TradeJournalRating.values)
                    ButtonSegment<TradeJournalRating>(
                      value: rating,
                      label: Text(rating.label),
                    ),
                ],
                selected: {_rating},
                onSelectionChanged: (selected) {
                  setState(() => _rating = selected.single);
                },
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  textStyle: WidgetStateProperty.all(
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('transaction-journal-assessment-field'),
                controller: _assessment,
                decoration: const InputDecoration(labelText: 'Assessment'),
                maxLines: 4,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('transaction-journal-save-button'),
          onPressed: () => Navigator.of(context).pop(_updatedEntry()),
          child: const Text('Save'),
        ),
      ],
    );
  }

  TradeJournalEntry _updatedEntry() {
    final transaction = widget.transaction;
    final entry = widget.entry;
    if (entry != null) {
      return entry.copyWith(
        memo: _note.text.trim(),
        postTradeEvaluation: _assessment.text.trim(),
        rating: _rating,
      );
    }
    return TradeJournalEntry(
      id: 'journal-${transaction.id}',
      transactionId: transaction.id,
      asset: transaction.asset,
      side: transaction.type,
      date: transaction.date,
      memo: _note.text.trim(),
      investmentRationale: '',
      postTradeEvaluation: _assessment.text.trim(),
      tags: const [],
      rating: _rating,
    );
  }
}

class _JournalFact extends StatelessWidget {
  const _JournalFact({
    required this.label,
    required this.value,
    this.valueColor,
  });

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: TextStyle(fontWeight: FontWeight.w700, color: valueColor),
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
      content: SizedBox(
        width: 420,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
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

class _TransactionDialog extends StatefulWidget {
  const _TransactionDialog({
    required this.assets,
    required this.availableQuantities,
  });

  final List<Asset> assets;
  final Map<String, double> availableQuantities;

  @override
  State<_TransactionDialog> createState() => _TransactionDialogState();
}

class _TransactionDialogState extends State<_TransactionDialog> {
  final _formKey = GlobalKey<FormState>();
  Asset? _asset;
  var _creatingAsset = false;
  var _assetType = AssetType.stock;
  TransactionType _type = TransactionType.buy;
  late final TextEditingController _date = TextEditingController(
    text: formatDate(DateTime.now()),
  );
  final _assetTicker = TextEditingController();
  final _assetName = TextEditingController();
  final _assetMarket = TextEditingController(text: 'US');
  final _assetSector = TextEditingController(text: 'Other');
  final _quantity = TextEditingController();
  final _price = TextEditingController();
  final _fees = TextEditingController(text: '0');
  final _tax = TextEditingController(text: '0');
  final _memo = TextEditingController();
  String _assetCurrency = 'USD';
  String _currency = 'KRW';
  String _linkedCurrency = 'USD';

  @override
  void initState() {
    super.initState();
    if (widget.assets.isEmpty) {
      _creatingAsset = true;
    } else {
      _asset = widget.assets.first;
    }
  }

  bool get _requiresQuantity => _type.requiresQuantity;
  bool get _isCashEntry {
    return _type == TransactionType.deposit ||
        _type == TransactionType.withdrawal ||
        _type == TransactionType.interest ||
        _type == TransactionType.tax ||
        _type == TransactionType.fee ||
        _type == TransactionType.exchange;
  }

  bool get _hasRequiredAsset {
    if (_isCashEntry) return true;
    if (_type == TransactionType.buy && _creatingAsset) return true;
    return _asset != null;
  }

  bool get _allowsLinkedFeesAndTax {
    return switch (_type) {
      TransactionType.buy ||
      TransactionType.sell ||
      TransactionType.dividend ||
      TransactionType.exchange => true,
      TransactionType.deposit ||
      TransactionType.withdrawal ||
      TransactionType.fee ||
      TransactionType.tax ||
      TransactionType.interest => false,
    };
  }

  String get _quantityLabel {
    return switch (_type) {
      TransactionType.dividend => 'Shares held',
      TransactionType.buy || TransactionType.sell => 'Quantity',
      TransactionType.exchange => 'Target Amount',
      TransactionType.deposit ||
      TransactionType.withdrawal ||
      TransactionType.fee ||
      TransactionType.tax ||
      TransactionType.interest => 'Quantity',
    };
  }

  String get _priceLabel {
    return switch (_type) {
      TransactionType.dividend => 'Dividend per share',
      TransactionType.exchange => 'Exchange Rate',
      TransactionType.deposit ||
      TransactionType.withdrawal ||
      TransactionType.fee ||
      TransactionType.tax ||
      TransactionType.interest => 'Amount',
      TransactionType.buy || TransactionType.sell => 'Price',
    };
  }

  @override
  void dispose() {
    _date.dispose();
    _assetTicker.dispose();
    _assetName.dispose();
    _assetMarket.dispose();
    _assetSector.dispose();
    _quantity.dispose();
    _price.dispose();
    _fees.dispose();
    _tax.dispose();
    _memo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Record ledger entry'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  key: const Key('transaction-date-field'),
                  controller: _date,
                  decoration: InputDecoration(
                    labelText: 'Date',
                    suffixIcon: IconButton(
                      tooltip: 'Choose date',
                      onPressed: _pickDate,
                      icon: const Icon(Icons.calendar_today_outlined),
                    ),
                  ),
                  readOnly: true,
                  validator: _validateDate,
                  onTap: _pickDate,
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<TransactionType>(
                  key: const Key('transaction-type-field'),
                  initialValue: _type,
                  decoration: const InputDecoration(labelText: 'Type'),
                  items: [
                    for (final type in TransactionType.values)
                      DropdownMenuItem(value: type, child: Text(type.label)),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() {
                      _type = value;
                      if (value == TransactionType.buy &&
                          widget.assets.isEmpty) {
                        _creatingAsset = true;
                      } else if (value != TransactionType.buy) {
                        _creatingAsset = false;
                      }
                    });
                  },
                ),
                if (_type == TransactionType.exchange) ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    key: const Key('transaction-linked-currency-field'),
                    initialValue: _linkedCurrency,
                    decoration: const InputDecoration(
                      labelText: 'From Currency (Sold)',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'KRW',
                        child: Text('KRW (Korean Won)'),
                      ),
                      DropdownMenuItem(
                        value: 'USD',
                        child: Text('USD (US Dollar)'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _linkedCurrency = value);
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    key: const Key('transaction-currency-field'),
                    initialValue: _currency,
                    decoration: const InputDecoration(
                      labelText: 'To Currency (Bought)',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'KRW',
                        child: Text('KRW (Korean Won)'),
                      ),
                      DropdownMenuItem(
                        value: 'USD',
                        child: Text('USD (US Dollar)'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _currency = value);
                    },
                    validator: (value) {
                      if (value == _linkedCurrency) {
                        return 'Choose different currencies';
                      }
                      return null;
                    },
                  ),
                ] else if (_type == TransactionType.deposit ||
                    _type == TransactionType.withdrawal ||
                    _type == TransactionType.interest ||
                    _type == TransactionType.tax ||
                    _type == TransactionType.fee) ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    key: const Key('transaction-currency-field'),
                    initialValue: _currency,
                    decoration: const InputDecoration(labelText: 'Currency'),
                    items: const [
                      DropdownMenuItem(
                        value: 'KRW',
                        child: Text('KRW (Korean Won)'),
                      ),
                      DropdownMenuItem(
                        value: 'USD',
                        child: Text('USD (US Dollar)'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _currency = value);
                    },
                  ),
                ] else ...[
                  if (_creatingAsset && _type == TransactionType.buy) ...[
                    const SizedBox(height: 10),
                    TextFormField(
                      key: const Key('transaction-new-asset-ticker-field'),
                      controller: _assetTicker,
                      decoration: const InputDecoration(labelText: 'Ticker'),
                      textCapitalization: TextCapitalization.characters,
                      validator: (value) =>
                          _validateRequiredText(value, 'Ticker'),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      key: const Key('transaction-new-asset-name-field'),
                      controller: _assetName,
                      decoration: const InputDecoration(
                        labelText: 'Asset name',
                      ),
                      validator: (value) =>
                          _validateRequiredText(value, 'Asset name'),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<AssetType>(
                      key: const Key('transaction-new-asset-type-field'),
                      initialValue: _assetType,
                      decoration: const InputDecoration(
                        labelText: 'Asset type',
                      ),
                      items: [
                        for (final type in AssetType.values)
                          if (type != AssetType.cash)
                            DropdownMenuItem(
                              value: type,
                              child: Text(_assetTypeLabel(type)),
                            ),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => _assetType = value);
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      key: const Key('transaction-new-asset-market-field'),
                      controller: _assetMarket,
                      decoration: const InputDecoration(labelText: 'Market'),
                      textCapitalization: TextCapitalization.characters,
                      validator: (value) =>
                          _validateRequiredText(value, 'Market'),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      key: const Key('transaction-new-asset-sector-field'),
                      controller: _assetSector,
                      decoration: const InputDecoration(labelText: 'Sector'),
                      validator: (value) =>
                          _validateRequiredText(value, 'Sector'),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      key: const Key('transaction-new-asset-currency-field'),
                      initialValue: _assetCurrency,
                      decoration: const InputDecoration(labelText: 'Currency'),
                      items: const [
                        DropdownMenuItem(
                          value: 'KRW',
                          child: Text('KRW (Korean Won)'),
                        ),
                        DropdownMenuItem(
                          value: 'USD',
                          child: Text('USD (US Dollar)'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _assetCurrency = value);
                        }
                      },
                    ),
                  ] else if (widget.assets.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<Asset>(
                      key: const Key('transaction-asset-field'),
                      initialValue: _asset,
                      decoration: const InputDecoration(labelText: 'Asset'),
                      items: [
                        for (final asset in widget.assets)
                          DropdownMenuItem(
                            value: asset,
                            child: Text('${asset.ticker} ${asset.name}'),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => _asset = value);
                      },
                    ),
                  ] else ...[
                    const SizedBox(height: 10),
                    const Text(
                      'No saved assets are available. Choose Buy to create one.',
                    ),
                  ],
                  if (_type == TransactionType.buy &&
                      widget.assets.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        key: const Key('transaction-toggle-new-asset-button'),
                        onPressed: () {
                          setState(() {
                            _creatingAsset = !_creatingAsset;
                            _asset ??= widget.assets.first;
                          });
                        },
                        icon: Icon(
                          _creatingAsset
                              ? Icons.list_alt_outlined
                              : Icons.add_circle_outline,
                        ),
                        label: Text(
                          _creatingAsset
                              ? 'Choose saved asset'
                              : 'Create new asset',
                        ),
                      ),
                    ),
                  ],
                ],
                if (_requiresQuantity) ...[
                  const SizedBox(height: 10),
                  TextFormField(
                    key: const Key('transaction-quantity-field'),
                    controller: _quantity,
                    decoration: InputDecoration(labelText: _quantityLabel),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    validator: _validateQuantity,
                  ),
                ],
                const SizedBox(height: 10),
                TextFormField(
                  key: const Key('transaction-price-field'),
                  controller: _price,
                  decoration: InputDecoration(labelText: _priceLabel),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (value) =>
                      _validatePositiveNumber(value, _priceLabel),
                ),
                if (_allowsLinkedFeesAndTax) ...[
                  const SizedBox(height: 10),
                  TextFormField(
                    key: const Key('transaction-fees-field'),
                    controller: _fees,
                    decoration: const InputDecoration(labelText: 'Fees'),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    validator: (value) =>
                        _validateNonNegativeNumber(value, 'Fees'),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    key: const Key('transaction-tax-field'),
                    controller: _tax,
                    decoration: const InputDecoration(labelText: 'Tax'),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    validator: (value) =>
                        _validateNonNegativeNumber(value, 'Tax'),
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  key: const Key('transaction-memo-field'),
                  controller: _memo,
                  decoration: const InputDecoration(labelText: 'Memo'),
                  maxLines: 3,
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('transaction-save-button'),
          onPressed: _hasRequiredAsset ? _save : null,
          child: const Text('Save entry'),
        ),
      ],
    );
  }

  Future<void> _pickDate() async {
    final today = _dateOnly(DateTime.now());
    final initialDate = _parseDateInput(_date.text);
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate == null || initialDate.isAfter(today)
          ? today
          : initialDate,
      firstDate: DateTime(1970),
      lastDate: today,
    );
    if (picked != null) {
      setState(() {
        _date.text = formatDate(picked);
      });
    }
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;

    final targetAsset = _isCashEntry
        ? Asset(
            ticker: _currency,
            name: _currency,
            type: AssetType.cash,
            market: _currency == 'USD' ? 'US' : 'KR',
            sector: 'Cash',
            currency: _currency,
          )
        : _creatingAsset
        ? Asset(
            ticker: _assetTicker.text.trim().toUpperCase(),
            name: _assetName.text.trim(),
            type: _assetType,
            market: _assetMarket.text.trim().toUpperCase(),
            sector: _assetSector.text.trim(),
            currency: _assetCurrency,
          )
        : _asset!;

    final transaction = TransactionRecord(
      id: 'txn-${DateTime.now().microsecondsSinceEpoch}',
      asset: targetAsset,
      type: _type,
      date: _parseDateInput(_date.text)!,
      quantity: _requiresQuantity ? _parseNumber(_quantity.text)! : 1,
      price: _parseNumber(_price.text)!,
      fees: _allowsLinkedFeesAndTax ? _parseNumber(_fees.text)! : 0,
      tax: _allowsLinkedFeesAndTax ? _parseNumber(_tax.text)! : 0,
      memo: _memo.text.trim(),
      linkedAsset: _type == TransactionType.exchange
          ? Asset(
              ticker: _linkedCurrency,
              name: _linkedCurrency,
              type: AssetType.cash,
              market: _linkedCurrency == 'USD' ? 'US' : 'KR',
              sector: 'Cash',
              currency: _linkedCurrency,
            )
          : null,
    );

    Navigator.of(context).pop(transaction);
  }

  String? _validateDate(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Date is required';
    }
    final date = _parseDateInput(value);
    if (date == null) return 'Use YYYY-MM-DD';
    if (date.isAfter(_dateOnly(DateTime.now()))) {
      return 'Date cannot be in the future';
    }
    return null;
  }

  String? _validateRequiredText(String? value, String label) {
    if (value == null || value.trim().isEmpty) return '$label is required';
    return null;
  }

  String? _validatePositiveNumber(String? value, String label) {
    if (value == null || value.trim().isEmpty) {
      return '$label is required';
    }
    final number = _parseNumber(value);
    if (number == null) return '$label must be a number';
    if (!number.isFinite) return '$label must be finite';
    if (number <= 0) return '$label must be greater than zero';
    return null;
  }

  String? _validateQuantity(String? value) {
    final baseError = _validatePositiveNumber(value, _quantityLabel);
    if (baseError != null) return baseError;
    if (_type != TransactionType.sell) return null;

    final quantity = _parseNumber(value!)!;
    final available = widget.availableQuantities[_asset!.ticker] ?? 0;
    if (quantity > available + 0.000001) {
      return 'Cannot sell more than ${available.toStringAsFixed(2)} available shares';
    }
    return null;
  }

  String? _validateNonNegativeNumber(String? value, String label) {
    if (value == null || value.trim().isEmpty) {
      return '$label is required';
    }
    final number = _parseNumber(value);
    if (number == null) return '$label must be a number';
    if (!number.isFinite) return '$label must be finite';
    if (number < 0) return '$label cannot be negative';
    return null;
  }

  double? _parseNumber(String value) {
    return double.tryParse(value.trim().replaceAll(',', ''));
  }

  String _assetTypeLabel(AssetType type) {
    return switch (type) {
      AssetType.stock => 'Stock',
      AssetType.etf => 'ETF',
      AssetType.crypto => 'Crypto',
      AssetType.other => 'Other',
      AssetType.cash => 'Cash',
    };
  }
}
