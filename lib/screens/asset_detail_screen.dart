import 'package:flutter/material.dart';

import '../charts/asset_price_history_chart.dart';
import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../services/price_history_session.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/formatters.dart';
import '../widgets/data_state_views.dart';
import '../widgets/freshness_status.dart';
import '../widgets/price_history_panel.dart';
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
  late String _assetName;

  @override
  void initState() {
    super.initState();
    _assetName = _catalogName(widget.asset);
    _future = _load();
  }

  @override
  void didUpdateWidget(AssetDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository ||
        oldWidget.asset.ticker != widget.asset.ticker) {
      _assetName = _catalogName(widget.asset);
      _future = _load();
    }
  }

  Future<_AssetDetailData> _load() async {
    final repository = widget.repository;
    final requestedAsset = widget.asset;
    final results = await Future.wait<Object?>([
      repository.getSnapshot(),
      repository.getTransactions(),
      repository.getAssetProfile(requestedAsset.ticker),
      repository.getNotes(),
    ]);
    final snapshot = results[0] as PortfolioSnapshot;
    final allTransactions = results[1] as List<TransactionRecord>;
    final profile = results[2] as AssetProfile?;
    final ticker = requestedAsset.ticker.toUpperCase();

    Holding? position;
    for (final holding in snapshot.holdings) {
      if (holding.asset.ticker.toUpperCase() == ticker) {
        position = holding;
        break;
      }
    }

    var asset = position?.asset ?? requestedAsset;
    for (final catalogAsset in repository.allAssets) {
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

    final notes = results[3] as List<Note>;
    final markers = <PriceHistoryMarker>[
      for (final trade in transactions)
        if (trade.asset.ticker.toUpperCase() == ticker &&
            (trade.type == TransactionType.buy ||
                trade.type == TransactionType.sell))
          (
            date: _kstDate(trade.date),
            kind: trade.type == TransactionType.buy
                ? PriceHistoryMarkerKind.buy
                : PriceHistoryMarkerKind.sell,
            text:
                '${trade.typeLabel} ${formatQuantity(trade.quantity)} @ ${formatTransactionPrice(trade)}',
          ),
      for (final note in notes)
        if (note.asset?.ticker.toUpperCase() == ticker)
          (
            date: _kstDate(note.date),
            kind: PriceHistoryMarkerKind.note,
            text: '${formatDate(_kstDate(note.date))} ${note.title}',
          ),
    ];
    final realized =
        PortfolioAccounting.project(
              openingHoldings: const [],
              openingCashBalances: const {},
              transactions: allTransactions,
              exchangeRates: snapshot.exchangeRates,
            ).realizedEvents
            .where((event) => event.asset.ticker.toUpperCase() == ticker)
            .fold<double>(0, (sum, event) => sum + event.realizedGainLoss);

    final data = _AssetDetailData(
      asset: asset,
      snapshot: snapshot,
      position: position,
      transactions: transactions.take(_recentTransactionLimit).toList(),
      profile: profile,
      markers: markers,
      realized: realized,
    );
    final name = _catalogName(asset);
    if (mounted &&
        repository == widget.repository &&
        requestedAsset.ticker == widget.asset.ticker &&
        _assetName != name) {
      setState(() => _assetName = name);
    }
    return data;
  }

  void _retry() {
    setState(() {
      _future = _load();
    });
  }

  Future<void> _openAssetSettings(_AssetDetailData data) async {
    final repository = widget.repository;
    final isReadOnly = repository.storageStatus.isReadOnlyCache;
    final saved = await showDialog<AssetProfile>(
      context: context,
      builder: (context) => _AssetProfileDialog(
        asset: data.asset,
        profile: data.profile,
        isReadOnly: isReadOnly,
        onSave: (memo) async {
          final ticker = data.asset.ticker;
          final profile = await repository.getAssetProfile(ticker);
          return repository.saveAssetProfile(
            assetTicker: ticker,
            nameOverride: profile?.nameOverride,
            sectorOverride: profile?.sectorOverride,
            memo: memo,
          );
        },
      ),
    );
    if (saved == null || !mounted || repository != widget.repository) return;
    setState(() {
      _future = Future.value(
        _AssetDetailData(
          asset: data.asset,
          snapshot: data.snapshot,
          position: data.position,
          transactions: data.transactions,
          profile: saved,
          markers: data.markers,
          realized: data.realized,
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
          _assetName,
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
}

DateTime _kstDate(DateTime time) {
  final korea = time.toUtc().add(const Duration(hours: 9));
  return DateTime.utc(korea.year, korea.month, korea.day);
}

String _catalogName(Asset asset) {
  final name = asset.name.trim();
  return name.isEmpty ? asset.ticker : name;
}

class _AssetDetailData {
  const _AssetDetailData({
    required this.asset,
    required this.snapshot,
    required this.position,
    required this.transactions,
    required this.profile,
    required this.markers,
    required this.realized,
  });

  final Asset asset;
  final PortfolioSnapshot snapshot;
  final Holding? position;
  final List<TransactionRecord> transactions;
  final AssetProfile? profile;
  final List<PriceHistoryMarker> markers;
  final double realized;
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                key: const Key('asset-detail-top-row'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PriceHistoryPanel(
                    key: ValueKey((repository, data.asset.ticker)),
                    ticker: data.asset.ticker,
                    session: PriceHistorySession.of(repository),
                    markers: data.markers,
                    loadHistory: (range) => repository.fetchAssetPriceHistory(
                      data.asset,
                      range: range,
                    ),
                    buildHeader: (history) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _AssetHeader(
                          asset: data.asset,
                          name: _catalogName(data.asset),
                          holding: data.position,
                          candles: history?.candles ?? const [],
                          onOpenSettings: onOpenSettings,
                        ),
                        SizedBox(height: layout.sectionGap),
                        Text(
                          'Price history',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: AppTheme.space12),
                      ],
                    ),
                  ),
                  SizedBox(height: layout.sectionGap),
                  SectionPanel(
                    title: 'Current position',
                    child: _PositionSummary(data: data),
                  ),
                ],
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
                            title: Text('${data.asset.ticker} transactions'),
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
        );
      },
    );
  }
}

class _AssetHeader extends StatelessWidget {
  const _AssetHeader({
    required this.asset,
    required this.name,
    required this.holding,
    required this.candles,
    required this.onOpenSettings,
  });

  final Asset asset;
  final String name;
  final Holding? holding;
  final List<AssetPriceCandle> candles;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final price = holding?.latestPrice ?? candles.lastOrNull?.close;
    final previous = candles.length < 2
        ? null
        : candles[candles.length - 2].close;
    final percent = holding != null
        ? holding!.dayChangePercent
        : price == null || previous == null || previous == 0
        ? null
        : (price - previous) / previous;
    final change = price == null || percent == null || percent <= -1
        ? null
        : holding == null
        ? price - previous!
        : price - price / (1 + percent);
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
          if (price != null) ...[
            const SizedBox(height: AppTheme.space8),
            Wrap(
              spacing: AppTheme.space12,
              runSpacing: AppTheme.space4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  formatCurrency(price, currency: asset.currency),
                  key: const Key('asset-latest-price'),
                  style: textTheme.titleLarge,
                ),
                if (change != null)
                  Text(
                    '${formatSignedCurrency(change, currency: asset.currency)} (${formatSignedPercent(percent!)})',
                    key: const Key('asset-day-change'),
                    style: textTheme.bodyMedium?.copyWith(
                      color: AppTheme.changeColor(change),
                    ),
                  ),
              ],
            ),
          ],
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

class _PositionSummary extends StatelessWidget {
  const _PositionSummary({required this.data});

  final _AssetDetailData data;

  @override
  Widget build(BuildContext context) {
    final holding = data.position;
    final snapshot = data.snapshot;
    final currency = data.asset.currency.toUpperCase();
    final rate = ExchangeRateHelper.rateFor(currency, snapshot.exchangeRates);
    final valueInBase = holding?.marketValueInBase(snapshot.exchangeRates);
    final rank = valueInBase == null
        ? null
        : 1 +
              snapshot.holdings
                  .where(
                    (other) =>
                        other.marketValueInBase(snapshot.exchangeRates) >
                        valueInBase,
                  )
                  .length;
    final weight = valueInBase == null || snapshot.totalValue == 0
        ? null
        : valueInBase / snapshot.totalValue;
    const missing = '–';
    final values = <Widget>[
      _PositionSummaryValue(
        label: 'Quantity',
        value: holding == null ? missing : formatQuantity(holding.quantity),
        valueKey: const Key('asset-position-quantity'),
      ),
      _PositionSummaryValue(
        label: 'Avg cost',
        value: holding == null
            ? missing
            : formatCurrency(holding.averagePrice, currency: currency),
        valueKey: const Key('asset-position-average-cost'),
      ),
      _PositionSummaryValue(
        label: 'Market value',
        value: holding == null
            ? missing
            : formatCurrency(holding.marketValue, currency: currency),
        valueKey: const Key('asset-position-market-value'),
        secondary: currency == 'KRW' || valueInBase == null
            ? null
            : formatCurrency(valueInBase),
        showStaleMarker: holding != null && snapshot.hasStaleValuation,
      ),
      _PositionSummaryValue(
        label: 'Unrealized P&L',
        value: holding == null
            ? missing
            : formatSignedCurrency(holding.gainLoss, currency: currency),
        valueKey: const Key('asset-position-unrealized-pnl'),
        valueColor: holding == null
            ? null
            : AppTheme.changeColor(holding.gainLoss),
        secondary: holding == null
            ? null
            : formatSignedPercent(holding.gainLossPercent),
        secondaryKey: const Key('asset-position-unrealized-pnl-percent'),
      ),
      _PositionSummaryValue(
        label: 'Realized P&L',
        value: formatSignedCurrency(data.realized, currency: currency),
        valueKey: const Key('asset-position-realized-pnl'),
        valueColor: AppTheme.changeColor(data.realized),
        secondary: currency == 'KRW'
            ? null
            : formatSignedCurrency(data.realized * rate),
      ),
      _PositionSummaryValue(
        label: 'Weight',
        value: weight == null ? missing : formatPercent(weight),
        valueKey: const Key('asset-position-weight'),
        secondary: rank == null
            ? null
            : '#$rank of ${snapshot.holdings.length}',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (holding == null) ...[
          const _NoCurrentPosition(),
          const SizedBox(height: AppTheme.space12),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = AppTheme.space16;
            final width = constraints.maxWidth;
            final columns = width >= 940
                ? 6
                : width >= 655
                ? 4
                : width >= 470
                ? 3
                : width >= 260
                ? 2
                : 1;
            final itemWidth = (width - gap * (columns - 1)) / columns;
            return Wrap(
              key: const Key('asset-current-position-summary'),
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final value in values)
                  SizedBox(width: itemWidth - .01, child: value),
              ],
            );
          },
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
    this.secondary,
    this.secondaryKey,
    this.showStaleMarker = false,
  });

  final String label;
  final String value;
  final Key valueKey;
  final Color? valueColor;
  final String? secondary;
  final Key? secondaryKey;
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
        if (secondary case final detail?)
          Text(detail, key: secondaryKey, style: textTheme.bodySmall),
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
