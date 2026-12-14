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
import 'transactions_screen.dart';

part 'assets/asset_profile_dialog.dart';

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
    final saved = await showDialog<AssetProfile>(
      context: context,
      builder: (context) => _AssetProfileDialog(
        asset: data.asset,
        profile: data.profile,
        effectiveName: data.effectiveName,
        effectiveSector: data.effectiveSector,
        isReadOnly: isReadOnly,
        onSave: (edits) => widget.repository.saveAssetProfile(
          assetTicker: data.asset.ticker,
          nameOverride: edits.nameOverride,
          sectorOverride: edits.sectorOverride,
          memo: edits.memo,
        ),
      ),
    );
    if (saved == null || !mounted) return;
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
                  SizedBox(height: layout.sectionGap),
                  SectionPanel(
                    title: 'Recent transactions',
                    actions: [
                      TextButton(
                        key: const Key('asset-view-all-transactions'),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (context) => Scaffold(
                              appBar: AppBar(
                                title: Text(
                                  '${data.asset.ticker} transactions',
                                ),
                              ),
                              body: TransactionsScreen(
                                repository: repository,
                                initialTicker: data.asset.ticker,
                              ),
                            ),
                          ),
                        ),
                        child: const Text('View all transactions'),
                      ),
                    ],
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
    final textTheme = Theme.of(context).textTheme;
    final titleBlock = Semantics(
      header: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            key: const Key('asset-detail-header-name'),
            style: textTheme.headlineMedium,
          ),
          const SizedBox(height: AppTheme.space4),
          Text(
            asset.ticker,
            style: textTheme.bodyLarge?.copyWith(color: AppTheme.textMuted),
          ),
        ],
      ),
    );
    final settingsButton = OutlinedButton(
      key: const Key('asset-edit-profile'),
      onPressed: onOpenSettings,
      child: const Text('Asset settings'),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 560) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              titleBlock,
              const SizedBox(height: AppTheme.space16),
              settingsButton,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: titleBlock),
            const SizedBox(width: AppTheme.space16),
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
              : _PositionSummary(
                  holding: data.position!,
                  hasStaleValuation: data.snapshot.hasStaleValuation,
                ),
        );
        if (constraints.maxWidth >= 840) {
          return KeyedSubtree(
            key: const Key('asset-detail-top-row'),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: chart),
                SizedBox(width: gap),
                Expanded(flex: 2, child: position),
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
            const SizedBox(height: AppTheme.space12),
            FutureBuilder<AssetPriceHistory>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.hasError && !snapshot.hasData) {
                  return _HistoryMessagePanel(
                    key: const Key('asset-price-history-error'),
                    asset: widget.asset,
                    height: height,
                    title: 'Price history could not be loaded',
                    message:
                        'Check the connection and try loading this range again.',
                    action: FilledButton(
                      key: const Key('asset-history-retry'),
                      onPressed: _retry,
                      child: const Text('Retry'),
                    ),
                  );
                }
                if (snapshot.connectionState == ConnectionState.waiting ||
                    !snapshot.hasData) {
                  return _HistoryMessagePanel(
                    key: const Key('asset-price-history-loading'),
                    asset: widget.asset,
                    height: height,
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
    );
  }
}

class _HistoryMessagePanel extends StatelessWidget {
  const _HistoryMessagePanel({
    super.key,
    required this.asset,
    required this.height,
    required this.title,
    required this.message,
    this.progress = false,
    this.action,
    this.footer,
  });

  final Asset asset;
  final double height;
  final String title;
  final String message;
  final bool progress;
  final Widget? action;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      label: '$title for ${asset.ticker}. $message',
      child: Container(
        constraints: BoxConstraints(minHeight: height),
        width: double.infinity,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppTheme.surface,
          border: Border.all(color: AppTheme.border),
          borderRadius: BorderRadius.circular(AppTheme.radius),
        ),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            const Positioned.fill(child: AssetPriceHistoryPlaceholderGrid()),
            Padding(
              padding: const EdgeInsets.all(AppTheme.space16),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${asset.ticker} price history',
                      style: textTheme.labelMedium,
                    ),
                    const SizedBox(height: AppTheme.space16),
                    Expanded(
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (progress) ...[
                              const SizedBox.square(
                                dimension: AppTheme.space24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.4,
                                ),
                              ),
                              const SizedBox(height: AppTheme.space12),
                            ],
                            Text(
                              title,
                              textAlign: TextAlign.center,
                              style: textTheme.titleMedium,
                            ),
                            const SizedBox(height: AppTheme.space8),
                            Text(
                              message,
                              textAlign: TextAlign.center,
                              style: textTheme.labelMedium,
                            ),
                            if (action != null) ...[
                              const SizedBox(height: AppTheme.space12),
                              action!,
                            ],
                            if (footer != null) ...[
                              const SizedBox(height: AppTheme.space12),
                              footer!,
                            ],
                          ],
                        ),
                      ),
                    ),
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
  const _PositionSummary({
    required this.holding,
    required this.hasStaleValuation,
  });

  final Holding holding;
  final bool hasStaleValuation;

  @override
  Widget build(BuildContext context) {
    final gainLossPercent = holding.gainLossPercent;
    final gainLoss = formatCurrency(
      holding.gainLoss,
      currency: holding.asset.currency,
    );
    final signedGainLoss = holding.gainLoss > 0 ? '+$gainLoss' : gainLoss;

    return Wrap(
      key: const Key('asset-current-position-summary'),
      spacing: AppTheme.space32,
      runSpacing: AppTheme.space16,
      children: [
        _PositionSummaryValue(
          label: 'Market value',
          value: formatCurrency(
            holding.marketValue,
            currency: holding.asset.currency,
          ),
          valueKey: const Key('asset-position-market-value'),
          showStaleMarker: hasStaleValuation,
        ),
        _PositionSummaryValue(
          label: 'Unrealized P&L',
          value: signedGainLoss,
          valueColor: AppTheme.changeColor(holding.gainLoss),
          valueKey: const Key('asset-position-unrealized-pnl'),
        ),
        _PositionSummaryValue(
          label: 'Unrealized P&L %',
          value: formatSignedPercent(gainLossPercent),
          valueColor: AppTheme.changeColor(gainLossPercent),
          valueKey: const Key('asset-position-unrealized-pnl-percent'),
        ),
      ],
    );
  }
}

class _PositionSummaryValue extends StatelessWidget {
  const _PositionSummaryValue({
    required this.label,
    required this.value,
    required this.valueKey,
    this.valueColor,
    this.showStaleMarker = false,
  });

  final String label;
  final String value;
  final Key valueKey;
  final Color? valueColor;
  final bool showStaleMarker;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showStaleMarker)
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(child: Text(label, style: textTheme.labelMedium)),
              const SizedBox(width: AppTheme.space8),
              const StaleMarker(key: Key('valuation-stale-marker')),
            ],
          )
        else
          Text(label, style: textTheme.labelMedium),
        const SizedBox(height: AppTheme.space8),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            key: valueKey,
            style: textTheme.titleLarge?.copyWith(color: valueColor),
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
      title: 'No transactions for this asset',
      message: 'Ledger entries for this ticker will appear here.',
    );
  }
}

class _DetailEmptyState extends StatelessWidget {
  const _DetailEmptyState({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: textTheme.titleMedium),
        const SizedBox(height: AppTheme.space4),
        Text(
          message,
          style: textTheme.bodyMedium?.copyWith(color: AppTheme.textMuted),
        ),
      ],
    );
  }
}

class _RecentTransactions extends StatelessWidget {
  const _RecentTransactions({required this.transactions});

  final List<TransactionRecord> transactions;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var index = 0; index < transactions.length; index++) ...[
          _RecentTransactionRow(transaction: transactions[index]),
          if (index < transactions.length - 1)
            const Divider(height: 1, thickness: 1, color: AppTheme.border),
        ],
      ],
    );
  }
}

class _RecentTransactionRow extends StatelessWidget {
  const _RecentTransactionRow({required this.transaction});

  final TransactionRecord transaction;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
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
        padding: const EdgeInsets.symmetric(vertical: AppTheme.space12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(transaction.typeLabel, style: textTheme.labelMedium),
            const SizedBox(width: AppTheme.space12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(details, style: textTheme.bodyMedium),
                  if (memo.isNotEmpty) ...[
                    const SizedBox(height: AppTheme.space4),
                    Text(
                      memo,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: AppTheme.space12),
            Text(formatDate(transaction.date), style: textTheme.labelMedium),
          ],
        ),
      ),
    );
  }
}
