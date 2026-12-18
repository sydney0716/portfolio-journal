part of '../asset_detail_screen.dart';

enum _AssetJournalFilter {
  all('All'),
  buy('Buy'),
  sell('Sell'),
  notes('Notes');

  const _AssetJournalFilter(this.label);

  final String label;
}

class _AssetJournalItem {
  const _AssetJournalItem({this.trade, this.entry, this.note, this.pnl});

  final TransactionRecord? trade;
  final TradeJournalEntry? entry;
  final Note? note;
  final TransactionPnL? pnl;

  String get id => trade?.id ?? note?.id ?? entry!.id;
  DateTime get date => trade?.date ?? note?.date ?? entry!.date;
  String get rowKind => trade != null
      ? 'transaction'
      : note != null
      ? 'note'
      : 'entry';

  _AssetJournalFilter get filter => switch (trade?.type) {
    TransactionType.buy => _AssetJournalFilter.buy,
    TransactionType.sell => _AssetJournalFilter.sell,
    _ => _AssetJournalFilter.notes,
  };

  String get preview => _firstLine(
    note?.title ?? entry?.investmentRationale ?? trade?.memo ?? '',
  );

  List<String> get tags => note?.tags ?? entry?.tags ?? const [];

  String get tradeDetails {
    final transaction = trade!;
    return '${formatQuantity(transaction.quantity)} @ '
        '${formatCurrency(transaction.price, currency: transaction.asset.currency)}';
  }

  PriceHistoryMarker? get marker {
    if (trade case final transaction?) {
      return (
        date: _kstDate(date),
        kind: filter == _AssetJournalFilter.buy
            ? PriceHistoryMarkerKind.buy
            : PriceHistoryMarkerKind.sell,
        text: '${transaction.typeLabel} $tradeDetails',
      );
    }
    if (note case final item?) {
      return (
        date: _kstDate(date),
        kind: PriceHistoryMarkerKind.note,
        text: '${formatDate(_kstDate(date))} ${item.title}',
      );
    }
    return null;
  }
}

String _firstLine(String value) =>
    const LineSplitter().convert(value).firstOrNull?.trim() ?? '';

class _AssetJournalTimeline extends StatelessWidget {
  const _AssetJournalTimeline({
    required this.items,
    required this.filter,
    required this.onFilterChanged,
    required this.highlighted,
    required this.firstHighlighted,
    required this.markerAnchor,
    required this.onOpen,
  });

  final List<_AssetJournalItem> items;
  final _AssetJournalFilter filter;
  final ValueChanged<_AssetJournalFilter> onFilterChanged;
  final Set<PriceHistoryMarker> highlighted;
  final _AssetJournalItem? firstHighlighted;
  final GlobalKey markerAnchor;
  final ValueChanged<_AssetJournalItem> onOpen;

  @override
  Widget build(BuildContext context) {
    final counts = <_AssetJournalFilter, int>{
      _AssetJournalFilter.all: items.length,
    };
    for (final item in items) {
      counts.update(item.filter, (count) => count + 1, ifAbsent: () => 1);
    }
    final visible = filter == _AssetJournalFilter.all
        ? items
        : items.where((item) => item.filter == filter).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: AppTheme.space8,
          runSpacing: AppTheme.space4,
          children: [
            for (final tab in _AssetJournalFilter.values)
              ChoiceChip(
                label: Text('${tab.label} (${counts[tab] ?? 0})'),
                selected: filter == tab,
                showCheckmark: false,
                onSelected: (_) => onFilterChanged(tab),
              ),
          ],
        ),
        const SizedBox(height: AppTheme.space8),
        if (visible.isEmpty)
          Text(
            'No journal items',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        for (final (index, item) in visible.indexed) ...[
          if (index > 0) const Divider(height: 1, color: AppTheme.border),
          KeyedSubtree(
            key: Key('asset-${item.rowKind}-${item.id}'),
            child: _AssetJournalRow(
              key: identical(item, firstHighlighted) ? markerAnchor : null,
              item: item,
              highlighted: highlighted.contains(item.marker),
              onTap: () => onOpen(item),
            ),
          ),
        ],
      ],
    );
  }
}

class _AssetJournalRow extends StatelessWidget {
  const _AssetJournalRow({
    super.key,
    required this.item,
    required this.highlighted,
    required this.onTap,
  });

  final _AssetJournalItem item;
  final bool highlighted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final styles = Theme.of(context).textTheme;
    final trade = item.trade;
    final sideColor = switch (item.filter) {
      _AssetJournalFilter.buy => AppTheme.positive,
      _AssetJournalFilter.sell => AppTheme.negative,
      _ => AppTheme.textMuted,
    };
    final money = switch (item.filter) {
      _AssetJournalFilter.buy => formatCurrency(
        trade!.grossAmount,
        currency: trade.asset.currency,
      ),
      _AssetJournalFilter.sell => item.pnl?.formatted ?? '–',
      _ => null,
    };
    final amount = money == null
        ? null
        : _line(
            money,
            styles.bodyMedium?.copyWith(
              color: item.pnl == null
                  ? null
                  : AppTheme.changeColor(item.pnl!.amount),
            ),
            align: TextAlign.end,
          );
    final preview = item.preview;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppTheme.space4,
      children: [
        Row(
          children: [
            _line(formatDate(_kstDate(item.date)), styles.labelMedium),
            const SizedBox(width: AppTheme.space8),
            DecoratedBox(
              decoration: BoxDecoration(
                color: AppTheme.surfaceAlt,
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.space8,
                  vertical: AppTheme.space4,
                ),
                child: _line(
                  trade?.typeLabel ?? 'Note',
                  styles.labelMedium?.copyWith(color: sideColor),
                ),
              ),
            ),
          ],
        ),
        if (trade != null) _line(item.tradeDetails, styles.bodyMedium),
        if (preview.isNotEmpty)
          _line(preview, trade == null ? styles.bodyMedium : styles.bodySmall),
        if (item.tags.isNotEmpty)
          _line(item.tags.join(', '), styles.labelMedium),
      ],
    );
    return Material(
      color: highlighted ? AppTheme.surfaceAlt : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppTheme.space8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (amount == null) return details;
              if (constraints.maxWidth < 480) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppTheme.space4,
                  children: [details, amount],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: details),
                  const SizedBox(width: AppTheme.space12),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * .4,
                    ),
                    child: amount,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _line(String text, TextStyle? style, {TextAlign? align}) => Text(
    text,
    style: style,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    textAlign: align,
  );
}
