part of '../transactions_screen.dart';

class _TransactionJournalDialog extends StatefulWidget {
  const _TransactionJournalDialog({
    required this.transaction,
    this.entry,
    this.pnl,
    required this.isReadOnly,
    required this.onSave,
  });

  final TransactionRecord transaction;
  final TradeJournalEntry? entry;
  final _TransactionPnL? pnl;
  final bool isReadOnly;
  final Future<void> Function(TradeJournalEntry) onSave;

  @override
  State<_TransactionJournalDialog> createState() =>
      _TransactionJournalDialogState();
}

class _TransactionJournalDialogState extends State<_TransactionJournalDialog> {
  bool _saving = false;
  String? _saveError;
  late final _rationale = TextEditingController(
    text: widget.entry?.investmentRationale ?? '',
  );
  late final _tags = TextEditingController(
    text: widget.entry?.tags.join(', ') ?? '',
  );

  Future<void> _saveJournal() async {
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await widget.onSave(_updatedEntry());
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError =
              'Could not save journal. Your draft is kept here; try again.';
        });
      }
    }
  }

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
    _rationale.dispose();
    _tags.dispose();
    _note.dispose();
    _assessment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final transaction = widget.transaction;
    final pnl = widget.pnl;
    final amountCurrency =
        transaction.linkedAsset?.currency ?? transaction.asset.currency;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: const Text('Trade journal'),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.isReadOnly)
                  const Text('Offline · read-only journal'),
                if (_saveError != null)
                  Text(
                    _saveError!,
                    key: const Key('journal-save-error'),
                    style: textTheme.bodyMedium?.copyWith(
                      color: AppTheme.negative,
                    ),
                  ),
                Text(transaction.asset.name, style: textTheme.titleMedium),
                const SizedBox(height: AppTheme.space12),
                Wrap(
                  spacing: AppTheme.space16,
                  runSpacing: AppTheme.space12,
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
                    _JournalFact(label: 'Type', value: transaction.typeLabel),
                    _JournalFact(
                      label: 'Gross amount',
                      value: formatCurrency(
                        transaction.grossAmount,
                        currency: amountCurrency,
                      ),
                    ),
                    _JournalFact(
                      label: 'Fees',
                      value: formatCurrency(
                        transaction.fees,
                        currency: amountCurrency,
                      ),
                    ),
                    _JournalFact(
                      label: 'Tax',
                      value: formatCurrency(
                        transaction.tax,
                        currency: amountCurrency,
                      ),
                    ),
                    if (transaction.type != TransactionType.exchange)
                      _JournalFact(
                        label: 'Cash impact',
                        value: formatCurrency(
                          transaction.cashImpact,
                          currency: amountCurrency,
                        ),
                      ),
                    if (transaction.type == TransactionType.exchange)
                      _JournalFact(
                        label: 'Source debit',
                        value: formatCurrency(
                          -transaction.totalCost,
                          currency: amountCurrency,
                        ),
                      ),
                    if (transaction.type == TransactionType.exchange)
                      _JournalFact(
                        label: 'Target credit',
                        value: formatCurrency(
                          transaction.quantity,
                          currency: transaction.asset.currency,
                        ),
                      ),
                    if (transaction.memo.isNotEmpty)
                      _JournalFact(
                        label: 'Original transaction memo',
                        value: transaction.memo,
                      ),
                    if (transaction.linkedAsset != null)
                      _JournalFact(
                        label: 'From currency',
                        value: transaction.linkedAsset!.currency,
                      ),
                    if (transaction.linkedAsset != null)
                      _JournalFact(
                        label: 'To currency',
                        value: transaction.asset.currency,
                      ),
                    if (pnl != null)
                      _JournalFact(
                        label: 'P&L',
                        value: _TransactionsTable.formatPnL(pnl),
                        valueColor: AppTheme.changeColor(pnl.amount),
                      ),
                  ],
                ),
                const SizedBox(height: AppTheme.space16),
                TextField(
                  key: const Key('transaction-journal-note-field'),
                  controller: _note,
                  readOnly: widget.isReadOnly || _saving,
                  decoration: const InputDecoration(labelText: 'Note'),
                  maxLines: 5,
                ),
                const SizedBox(height: AppTheme.space16),
                TextField(
                  key: const Key('transaction-journal-rationale-field'),
                  controller: _rationale,
                  readOnly: widget.isReadOnly || _saving,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Investment rationale',
                  ),
                ),
                const SizedBox(height: AppTheme.space16),
                TextField(
                  key: const Key('transaction-journal-tags-field'),
                  controller: _tags,
                  readOnly: widget.isReadOnly || _saving,
                  decoration: const InputDecoration(
                    labelText: 'Tags',
                    helperText: 'Separate tags with commas',
                  ),
                ),
                const SizedBox(height: AppTheme.space16),
                Text('Result', style: textTheme.labelMedium),
                const SizedBox(height: AppTheme.space8),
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
                  onSelectionChanged: widget.isReadOnly || _saving
                      ? null
                      : (selected) {
                          setState(() => _rating = selected.single);
                        },
                ),
                const SizedBox(height: AppTheme.space16),
                TextField(
                  key: const Key('transaction-journal-assessment-field'),
                  controller: _assessment,
                  readOnly: widget.isReadOnly || _saving,
                  decoration: const InputDecoration(labelText: 'Assessment'),
                  maxLines: 4,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('transaction-journal-save-button'),
            onPressed: widget.isReadOnly || _saving ? null : _saveJournal,
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  TradeJournalEntry _updatedEntry() {
    final transaction = widget.transaction;
    final entry = widget.entry;
    if (entry != null) {
      return entry.copyWith(
        memo: _note.text.trim(),
        investmentRationale: _rationale.text.trim(),
        tags: _tags.text
            .split(',')
            .map((tag) => tag.trim())
            .where((tag) => tag.isNotEmpty)
            .toSet()
            .toList(),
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
      investmentRationale: _rationale.text.trim(),
      postTradeEvaluation: _assessment.text.trim(),
      tags: _tags.text
          .split(',')
          .map((tag) => tag.trim())
          .where((tag) => tag.isNotEmpty)
          .toSet()
          .toList(),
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
    final textTheme = Theme.of(context).textTheme;
    final valueStyle = textTheme.bodyMedium
        ?.merge(const TextStyle(fontWeight: FontWeight.w600))
        .copyWith(color: valueColor);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: textTheme.labelSmall),
        const SizedBox(height: AppTheme.space4),
        Text(value, style: valueStyle),
      ],
    );
  }
}
