import 'package:flutter/material.dart';

import '../charts/asset_price_history_chart.dart';
import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/formatters.dart';
import '../widgets/data_state_views.dart';
import '../widgets/freshness_status.dart';
import '../widgets/section_panel.dart';

const _recentTransactionLimit = 10;

class AssetDetailScreen extends StatefulWidget {
  const AssetDetailScreen({
    super.key,
    required this.repository,
    required this.asset,
  });

  final InvestmentRepository repository;
  final Asset asset;

  @override
  State<AssetDetailScreen> createState() => _AssetDetailScreenState();
}

class _AssetDetailScreenState extends State<AssetDetailScreen> {
  late Future<_AssetDetailData> _future;
  late String _effectiveName;

  @override
  void initState() {
    super.initState();
    _effectiveName = _catalogName(widget.asset);
    _future = _load();
  }

  @override
  void didUpdateWidget(AssetDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository ||
        oldWidget.asset.ticker != widget.asset.ticker) {
      _effectiveName = _catalogName(widget.asset);
      _future = _load();
    }
  }

  Future<_AssetDetailData> _load() async {
    final results = await Future.wait<Object?>([
      widget.repository.getSnapshot(),
      widget.repository.getTransactions(),
      widget.repository.getAssetProfile(widget.asset.ticker),
    ]);
    final snapshot = results[0] as PortfolioSnapshot;
    final allTransactions = results[1] as List<TransactionRecord>;
    final profile = results[2] as AssetProfile?;
    final ticker = widget.asset.ticker.toUpperCase();

    Holding? position;
    for (final holding in snapshot.holdings) {
      if (holding.asset.ticker.toUpperCase() == ticker) {
        position = holding;
        break;
      }
    }

    var asset = position?.asset ?? widget.asset;
    for (final catalogAsset in widget.repository.allAssets) {
      if (catalogAsset.ticker.toUpperCase() == ticker) {
        asset = catalogAsset;
        break;
      }
    }

    final transactions =
        allTransactions
            .where(
              (transaction) =>
                  transaction.asset.ticker.toUpperCase() == ticker ||
                  transaction.linkedAsset?.ticker.toUpperCase() == ticker,
            )
            .toList()
          ..sort((a, b) {
            final dateComparison = b.date.compareTo(a.date);
            if (dateComparison != 0) return dateComparison;
            return b.id.compareTo(a.id);
          });

    final data = _AssetDetailData(
      asset: asset,
      snapshot: snapshot,
      position: position,
      transactions: transactions.take(_recentTransactionLimit).toList(),
      profile: profile,
    );
    if (mounted && _effectiveName != data.effectiveName) {
      setState(() => _effectiveName = data.effectiveName);
    }
    return data;
  }

  void _retry() {
    setState(() {
      _future = _load();
    });
  }

  Future<void> _openAssetSettings(_AssetDetailData data) async {
    final isReadOnly = widget.repository.effectiveStorageStatus.isReadOnlyCache;
    final edits = await showDialog<_AssetProfileEdits>(
      context: context,
      builder: (context) => _AssetProfileDialog(
        asset: data.asset,
        profile: data.profile,
        effectiveName: data.effectiveName,
        effectiveSector: data.effectiveSector,
        isReadOnly: isReadOnly,
      ),
    );
    if (edits == null || !mounted || isReadOnly) return;
    try {
      final saved = await widget.repository.saveAssetProfile(
        assetTicker: data.asset.ticker,
        nameOverride: edits.nameOverride,
        sectorOverride: edits.sectorOverride,
        memo: edits.memo,
      );
      if (!mounted) return;
      setState(() {
        _effectiveName = saved.nameOverride ?? _catalogName(data.asset);
        _future = Future.value(
          _AssetDetailData(
            asset: data.asset,
            snapshot: data.snapshot,
            position: data.position,
            transactions: data.transactions,
            profile: saved,
          ),
        );
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Asset profile saved.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Asset profile could not be saved: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _effectiveName,
          key: const Key('asset-detail-appbar-name'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: FutureBuilder<_AssetDetailData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError && !snapshot.hasData) {
            return DataLoadErrorView(
              title: 'Asset details could not be loaded',
              error: snapshot.error,
              onRetry: _retry,
            );
          }
          if (!snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(
                key: Key('asset-detail-loading'),
              ),
            );
          }
          return _AssetDetailContent(
            repository: widget.repository,
            data: snapshot.data!,
            onOpenSettings: () => _openAssetSettings(snapshot.data!),
          );
        },
      ),
    );
  }

  static String _catalogName(Asset asset) {
    final name = asset.name.trim();
    return name.isEmpty ? asset.ticker : name;
  }
}

class _AssetDetailData {
  const _AssetDetailData({
    required this.asset,
    required this.snapshot,
    required this.position,
    required this.transactions,
    required this.profile,
  });

  final Asset asset;
  final PortfolioSnapshot snapshot;
  final Holding? position;
  final List<TransactionRecord> transactions;
  final AssetProfile? profile;

  String get effectiveName {
    final catalogName = asset.name.trim();
    return profile?.nameOverride ??
        (catalogName.isEmpty ? asset.ticker : catalogName);
  }

  String get effectiveSector => profile?.sectorOverride ?? asset.sector;
}

class _AssetDetailContent extends StatelessWidget {
  const _AssetDetailContent({
    required this.repository,
    required this.data,
    required this.onOpenSettings,
  });

  final InvestmentRepository repository;
  final _AssetDetailData data;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = AdaptiveLayout.of(context, width: constraints.maxWidth);
        return SingleChildScrollView(
          padding: layout.screenPadding,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _AssetHeader(
                    asset: data.asset,
                    name: data.effectiveName,
                    onOpenSettings: onOpenSettings,
                  ),
                  SizedBox(height: layout.sectionGap),
                  _AssetOverviewRow(
                    repository: repository,
                    data: data,
                    gap: layout.sectionGap,
                  ),
                  if (data.position != null)
                    SizedBox(height: layout.sectionGap),
                  if (data.position != null) ...[
                    ValuationFreshnessNotice(snapshot: data.snapshot),
                    if (hasValuationFreshnessProblem(data.snapshot))
                      SizedBox(height: layout.sectionGap),
                  ],
                  SectionPanel(
                    title: 'Recent transactions',
                    child: data.transactions.isEmpty
                        ? const _NoRecentTransactions()
                        : _RecentTransactions(transactions: data.transactions),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _AssetHeader extends StatelessWidget {
  const _AssetHeader({
    required this.asset,
    required this.name,
    required this.onOpenSettings,
  });

  final Asset asset;
  final String name;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final titleBlock = Semantics(
      header: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            key: const Key('asset-detail-header-name'),
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 6),
          Text(
            asset.ticker,
            style: const TextStyle(
              color: AppTheme.textMuted,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
    final settingsButton = OutlinedButton.icon(
      key: const Key('asset-edit-profile'),
      onPressed: onOpenSettings,
      icon: const Icon(Icons.tune_outlined),
      label: const Text('Asset settings'),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 560) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [titleBlock, const SizedBox(height: 14), settingsButton],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: titleBlock),
            const SizedBox(width: 16),
            settingsButton,
          ],
        );
      },
    );
  }
}

class _AssetOverviewRow extends StatelessWidget {
  const _AssetOverviewRow({
    required this.repository,
    required this.data,
    required this.gap,
  });

  final InvestmentRepository repository;
  final _AssetDetailData data;
  final double gap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final chart = SectionPanel(
          title: 'Price history',
          child: _AssetPriceHistoryPanel(
            repository: repository,
            asset: data.asset,
          ),
        );
        final position = SectionPanel(
          title: 'Current position',
          child: data.position == null
              ? const _NoCurrentPosition()
              : _PositionSummary(holding: data.position!),
        );
        if (constraints.maxWidth >= 840) {
          return KeyedSubtree(
            key: const Key('asset-detail-top-row'),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: chart),
                SizedBox(width: gap),
                SizedBox(width: 320, child: position),
              ],
            ),
          );
        }
        return KeyedSubtree(
          key: const Key('asset-detail-top-row'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              chart,
              SizedBox(height: gap),
              position,
            ],
          ),
        );
      },
    );
  }
}

class _AssetPriceHistoryPanel extends StatefulWidget {
  const _AssetPriceHistoryPanel({
    required this.repository,
    required this.asset,
  });

  final InvestmentRepository repository;
  final Asset asset;

  @override
  State<_AssetPriceHistoryPanel> createState() =>
      _AssetPriceHistoryPanelState();
}

class _AssetPriceHistoryPanelState extends State<_AssetPriceHistoryPanel> {
  var _range = MarketHistoryRange.sixMonths;
  late Future<AssetPriceHistory> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(_AssetPriceHistoryPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository ||
        oldWidget.asset.ticker != widget.asset.ticker) {
      _range = MarketHistoryRange.sixMonths;
      _future = _load();
    }
  }

  Future<AssetPriceHistory> _load() {
    return widget.repository.fetchPriceHistory(widget.asset, range: _range);
  }

  void _selectRange(Set<MarketHistoryRange> selected) {
    final next = selected.single;
    if (next == _range) return;
    setState(() {
      _range = next;
      _future = _load();
    });
  }

  void _retry() {
    setState(() {
      _future = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxWidth < 520 ? 220.0 : 300.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _HistoryRangeSelector(
              range: _range,
              onSelectionChanged: _selectRange,
            ),
            const SizedBox(height: 12),
            FutureBuilder<AssetPriceHistory>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.hasError && !snapshot.hasData) {
                  return _HistoryMessagePanel(
                    key: const Key('asset-price-history-error'),
                    asset: widget.asset,
                    height: height,
                    icon: Icons.error_outline,
                    title: 'Price history could not be loaded',
                    message: snapshot.error.toString(),
                    action: FilledButton(
                      key: const Key('asset-history-retry'),
                      onPressed: _retry,
                      child: const Text('Retry'),
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return _HistoryMessagePanel(
                    key: const Key('asset-price-history-loading'),
                    asset: widget.asset,
                    height: height,
                    icon: Icons.show_chart_outlined,
                    title: 'Loading price history',
                    message:
                        'Fetching daily candles from the market data server.',
                    progress: true,
                  );
                }
                final history = snapshot.data!;
                final status = history.freshness.status;
                if (status == DataFreshnessStatus.unavailable ||
                    status == DataFreshnessStatus.failed) {
                  return _HistoryMessagePanel(
                    key: const Key('asset-price-history-placeholder'),
                    asset: widget.asset,
                    height: height,
                    icon: Icons.show_chart_outlined,
                    title: 'Price history unavailable',
                    message:
                        history.freshness.message ??
                        'No reliable historical price source is connected yet.',
                    footer: AssetPriceHistoryMetadata(history: history),
                  );
                }
                if (!history.hasCandles) {
                  return _HistoryMessagePanel(
                    key: const Key('asset-price-history-placeholder'),
                    asset: widget.asset,
                    height: height,
                    icon: Icons.show_chart_outlined,
                    title: 'No candle data returned',
                    message:
                        history.freshness.message ??
                        'The provider returned no daily candles for this range.',
                    footer: AssetPriceHistoryMetadata(history: history),
                  );
                }
                return AssetPriceHistoryChart(history: history, height: height);
              },
            ),
          ],
        );
      },
    );
  }
}

class _HistoryRangeSelector extends StatelessWidget {
  const _HistoryRangeSelector({
    required this.range,
    required this.onSelectionChanged,
  });

  final MarketHistoryRange range;
  final ValueChanged<Set<MarketHistoryRange>> onSelectionChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<MarketHistoryRange>(
      key: const Key('asset-history-range-selector'),
      segments: [
        for (final value in MarketHistoryRange.values)
          ButtonSegment(
            value: value,
            label: Text(
              value.label,
              key: Key('asset-history-range-${value.label}'),
            ),
          ),
      ],
      selected: {range},
      onSelectionChanged: onSelectionChanged,
      showSelectedIcon: false,
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        textStyle: WidgetStateProperty.all(
          const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
    );
  }
}

class _HistoryMessagePanel extends StatelessWidget {
  const _HistoryMessagePanel({
    super.key,
    required this.asset,
    required this.height,
    required this.icon,
    required this.title,
    required this.message,
    this.progress = false,
    this.action,
    this.footer,
  });

  final Asset asset;
  final double height;
  final IconData icon;
  final String title;
  final String message;
  final bool progress;
  final Widget? action;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$title for ${asset.ticker}. $message',
      child: Container(
        height: height,
        width: double.infinity,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppTheme.surface,
          border: Border.all(color: AppTheme.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Stack(
          children: [
            const Positioned.fill(child: AssetPriceHistoryPlaceholderGrid()),
            Positioned(
              left: 16,
              top: 14,
              child: Text(
                '${asset.ticker} price history',
                style: const TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (progress)
                      const SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      )
                    else
                      Icon(icon, color: AppTheme.textMuted, size: 34),
                    const SizedBox(height: 12),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (action != null) ...[
                      const SizedBox(height: 14),
                      action!,
                    ],
                    if (footer != null) ...[
                      const SizedBox(height: 14),
                      footer!,
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PositionSummary extends StatelessWidget {
  const _PositionSummary({required this.holding});

  final Holding holding;

  @override
  Widget build(BuildContext context) {
    final gainLossColor = holding.gainLoss >= 0
        ? AppTheme.positive
        : AppTheme.negative;
    final gainLoss = formatCurrency(
      holding.gainLoss,
      currency: holding.asset.currency,
    );
    final signedGainLoss = holding.gainLoss > 0 ? '+$gainLoss' : gainLoss;

    return DecoratedBox(
      key: const Key('asset-current-position-summary'),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border.all(color: AppTheme.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _PositionSummaryValue(
              label: 'Market value',
              value: formatCurrency(
                holding.marketValue,
                currency: holding.asset.currency,
              ),
              valueKey: const Key('asset-position-market-value'),
            ),
            const Divider(height: 28, color: AppTheme.border),
            _PositionSummaryValue(
              label: 'Unrealized P&L',
              value: signedGainLoss,
              valueColor: gainLossColor,
              valueKey: const Key('asset-position-unrealized-pnl'),
            ),
            const Divider(height: 28, color: AppTheme.border),
            _PositionSummaryValue(
              label: 'Unrealized P&L %',
              value: formatSignedPercent(holding.gainLossPercent),
              valueColor: gainLossColor,
              valueKey: const Key('asset-position-unrealized-pnl-percent'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PositionSummaryValue extends StatelessWidget {
  const _PositionSummaryValue({
    required this.label,
    required this.value,
    required this.valueKey,
    this.valueColor,
  });

  final String label;
  final String value;
  final Key valueKey;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            key: valueKey,
            style: TextStyle(
              color: valueColor,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );
  }
}

class _NoCurrentPosition extends StatelessWidget {
  const _NoCurrentPosition();

  @override
  Widget build(BuildContext context) {
    return const _DetailEmptyState(
      icon: Icons.inventory_2_outlined,
      title: 'No current position',
      message:
          'This asset is not currently held. Its recorded transaction history remains available below.',
    );
  }
}

class _NoRecentTransactions extends StatelessWidget {
  const _NoRecentTransactions();

  @override
  Widget build(BuildContext context) {
    return const _DetailEmptyState(
      icon: Icons.receipt_long_outlined,
      title: 'No transactions for this asset',
      message: 'Ledger entries for this ticker will appear here.',
    );
  }
}

class _DetailEmptyState extends StatelessWidget {
  const _DetailEmptyState({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border.all(color: AppTheme.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: AppTheme.textMuted),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 5),
                Text(
                  message,
                  style: const TextStyle(color: AppTheme.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecentTransactions extends StatelessWidget {
  const _RecentTransactions({required this.transactions});

  final List<TransactionRecord> transactions;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: AppTheme.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          for (var index = 0; index < transactions.length; index++) ...[
            _RecentTransactionRow(transaction: transactions[index]),
            if (index < transactions.length - 1)
              const Divider(height: 1, color: AppTheme.border),
          ],
        ],
      ),
    );
  }
}

class _RecentTransactionRow extends StatelessWidget {
  const _RecentTransactionRow({required this.transaction});

  final TransactionRecord transaction;

  @override
  Widget build(BuildContext context) {
    final amount = formatCurrency(
      transaction.grossAmount,
      currency: transaction.asset.currency,
    );
    final details = transaction.type.requiresQuantity
        ? '${formatQuantity(transaction.quantity)} @ ${formatCurrency(transaction.price, currency: transaction.asset.currency)}'
        : amount;
    final memo = transaction.memo.trim();

    return Semantics(
      container: true,
      label:
          '${transaction.typeLabel}, ${formatDate(transaction.date)}, $details',
      child: Padding(
        key: Key('asset-transaction-${transaction.id}'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: AppTheme.surfaceAlt,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                transaction.typeLabel,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    details,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (memo.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      memo,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppTheme.textMuted),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              formatDate(transaction.date),
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfileValue extends StatelessWidget {
  const _ProfileValue({
    required this.label,
    required this.value,
    required this.usesCatalog,
    this.valueKey,
  });

  final String label;
  final String value;
  final bool usesCatalog;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 240,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 5),
          Text(
            value.trim().isEmpty ? '—' : value,
            key: valueKey,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          if (usesCatalog)
            const Text(
              'From asset catalog',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
        ],
      ),
    );
  }
}

class _AssetProfileEdits {
  const _AssetProfileEdits({
    required this.nameOverride,
    required this.sectorOverride,
    required this.memo,
  });

  final String? nameOverride;
  final String? sectorOverride;
  final String memo;
}

class _AssetProfileDialog extends StatefulWidget {
  const _AssetProfileDialog({
    required this.asset,
    required this.profile,
    required this.effectiveName,
    required this.effectiveSector,
    required this.isReadOnly,
  });

  final Asset asset;
  final AssetProfile? profile;
  final String effectiveName;
  final String effectiveSector;
  final bool isReadOnly;

  @override
  State<_AssetProfileDialog> createState() => _AssetProfileDialogState();
}

class _AssetProfileDialogState extends State<_AssetProfileDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _sectorController;
  late final TextEditingController _memoController;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.profile?.nameOverride ?? '',
    );
    _sectorController = TextEditingController(
      text: widget.profile?.sectorOverride ?? '',
    );
    _memoController = TextEditingController(text: widget.profile?.memo ?? '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _sectorController.dispose();
    _memoController.dispose();
    super.dispose();
  }

  String? _validateOverride(String? value, int maxLength) {
    if ((value ?? '').trim().runes.length > maxLength) {
      return 'Use $maxLength characters or fewer.';
    }
    return null;
  }

  void _save() {
    if (widget.isReadOnly) return;
    if (!_formKey.currentState!.validate()) return;
    String? normalize(String value) {
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    Navigator.of(context).pop(
      _AssetProfileEdits(
        nameOverride: normalize(_nameController.text),
        sectorOverride: normalize(_sectorController.text),
        memo: _memoController.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dialogWidth = MediaQuery.sizeOf(context).width < 560
        ? double.maxFinite
        : 520.0;
    return AlertDialog(
      key: const Key('asset-settings-dialog'),
      title: Text('${widget.asset.ticker} asset settings'),
      content: SizedBox(
        width: dialogWidth,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceAlt,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${widget.asset.ticker} · ${widget.asset.displayType} · '
                    '${widget.asset.market} · ${widget.asset.currency}\n'
                    'Ticker, type, market, currency, and accounting data are read-only.',
                    style: const TextStyle(color: AppTheme.textMuted),
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 20,
                  runSpacing: 12,
                  children: [
                    _ProfileValue(
                      label: 'Display name',
                      value: widget.effectiveName,
                      usesCatalog: widget.profile?.nameOverride == null,
                      valueKey: const Key('asset-detail-settings-name'),
                    ),
                    _ProfileValue(
                      label: 'Sector',
                      value: widget.effectiveSector,
                      usesCatalog: widget.profile?.sectorOverride == null,
                      valueKey: const Key('asset-detail-settings-sector'),
                    ),
                  ],
                ),
                if (widget.isReadOnly) ...[
                  const SizedBox(height: 16),
                  const Row(
                    children: [
                      Icon(Icons.cloud_off_outlined, color: AppTheme.textMuted),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Connect to the portfolio server before editing this asset profile.',
                          style: TextStyle(color: AppTheme.textMuted),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                TextFormField(
                  key: const Key('asset-name-override'),
                  controller: _nameController,
                  enabled: !widget.isReadOnly,
                  maxLength: AssetProfile.maxNameLength,
                  decoration: InputDecoration(
                    labelText: 'Display name override',
                    helperText:
                        'Leave blank to use catalog name: ${widget.asset.name}',
                  ),
                  validator: (value) =>
                      _validateOverride(value, AssetProfile.maxNameLength),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  key: const Key('asset-sector-override'),
                  controller: _sectorController,
                  enabled: !widget.isReadOnly,
                  maxLength: AssetProfile.maxSectorLength,
                  decoration: InputDecoration(
                    labelText: 'Sector override',
                    helperText:
                        'Leave blank to use catalog sector: ${widget.asset.sector}',
                  ),
                  validator: (value) =>
                      _validateOverride(value, AssetProfile.maxSectorLength),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  key: const Key('asset-profile-memo'),
                  controller: _memoController,
                  enabled: !widget.isReadOnly,
                  minLines: 4,
                  maxLines: 8,
                  maxLength: AssetProfile.maxMemoLength,
                  decoration: const InputDecoration(
                    labelText: 'Asset note',
                    alignLabelWithHint: true,
                  ),
                  validator: (value) {
                    if ((value ?? '').runes.length >
                        AssetProfile.maxMemoLength) {
                      return 'Use ${AssetProfile.maxMemoLength} characters or fewer.';
                    }
                    return null;
                  },
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('asset-profile-reset-overrides'),
                    onPressed: widget.isReadOnly
                        ? null
                        : () {
                            _nameController.clear();
                            _sectorController.clear();
                          },
                    icon: const Icon(Icons.restart_alt),
                    label: const Text('Reset overrides to catalog'),
                  ),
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
          key: const Key('asset-profile-save'),
          onPressed: widget.isReadOnly ? null : _save,
          child: const Text('Save profile'),
        ),
      ],
    );
  }
}
