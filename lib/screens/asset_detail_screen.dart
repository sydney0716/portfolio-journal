import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../charts/asset_price_history_chart.dart';
import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../services/price_history_session.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/formatters.dart';
import '../utils/transaction_pnl.dart';
import '../widgets/chart_detail_app_bar.dart';
import '../widgets/data_state_views.dart';
import '../widgets/freshness_status.dart';
import '../widgets/price_history_panel.dart';
import '../widgets/section_panel.dart';
import 'note_editor.dart';
import 'transaction_dialogs/transaction_journal_dialog.dart';
import 'transactions_screen.dart';

part 'assets/asset_profile_dialog.dart';

part 'assets/asset_journal_timeline.dart';

class AssetDetailScreen extends StatefulWidget {
  const AssetDetailScreen({
    super.key,
    required this.repository,
    required this.asset,
  });

  static const routeName = 'asset_detail';

  static MaterialPageRoute<void> route({
    required InvestmentRepository repository,
    required Asset asset,
  }) => MaterialPageRoute<void>(
    settings: const RouteSettings(name: routeName),
    builder: (context) =>
        AssetDetailScreen(repository: repository, asset: asset),
  );

  final InvestmentRepository repository;
  final Asset asset;

  @override
  State<AssetDetailScreen> createState() => _AssetDetailScreenState();
}

class _AssetDetailScreenState extends State<AssetDetailScreen> {
  late Future<_AssetDetailData> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(AssetDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository ||
        oldWidget.asset.ticker != widget.asset.ticker) {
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
      repository.getEntries(),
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

    final notes = results[3] as List<Note>;
    final entries = results[4] as List<TradeJournalEntry>;
    final entriesByTrade = {
      for (final entry in entries) ?entry.transactionId: entry,
    };
    final pnl = TransactionPnL.byTransactionId(
      allTransactions,
      snapshot.exchangeRates,
    );
    final timeline =
        [
          for (final trade in allTransactions)
            if (trade.asset.ticker.toUpperCase() == ticker &&
                (trade.type == TransactionType.buy ||
                    trade.type == TransactionType.sell))
              _AssetJournalItem(
                trade: trade,
                entry: entriesByTrade[trade.id],
                pnl: pnl[trade.id],
              ),
          for (final entry in entries)
            if (entry.transactionId == null &&
                entry.asset.ticker.toUpperCase() == ticker)
              _AssetJournalItem(entry: entry),
          for (final note in notes)
            if (note.asset?.ticker.toUpperCase() == ticker)
              _AssetJournalItem(note: note),
        ]..sort((a, b) {
          final date = b.date.compareTo(a.date);
          if (date != 0) return date;
          final type = (a.trade == null ? 1 : 0).compareTo(
            b.trade == null ? 1 : 0,
          );
          if (type != 0) return type;
          return a.id.compareTo(b.id);
        });
    final realized = pnl.values
        .where((event) => event.asset.ticker.toUpperCase() == ticker)
        .fold<double>(0, (sum, event) => sum + event.amount);

    return _AssetDetailData(
      asset: asset,
      snapshot: snapshot,
      position: position,
      timeline: timeline,
      profile: profile,
      realized: realized,
    );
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
          timeline: data.timeline,
          profile: saved,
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
    return FutureBuilder<_AssetDetailData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.data case final data?) {
          return _AssetDetailContent(
            key: ValueKey((widget.repository, data.asset.ticker)),
            repository: widget.repository,
            data: data,
            onOpenSettings: () => _openAssetSettings(data),
            onJournalSaved: _retry,
          );
        }

        return Scaffold(
          appBar: ChartDetailAppBar(
            context: context,
            title: _AssetTitle(asset: widget.asset),
            session: PriceHistorySession.of(widget.repository),
          ),
          body: snapshot.hasError
              ? DataLoadErrorView(
                  title: 'Asset details could not be loaded',
                  error: snapshot.error,
                  onRetry: _retry,
                )
              : const Center(
                  child: CircularProgressIndicator(
                    key: Key('asset-detail-loading'),
                  ),
                ),
        );
      },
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
    required this.timeline,
    required this.profile,
    required this.realized,
  });

  final Asset asset;
  final PortfolioSnapshot snapshot;
  final Holding? position;
  final List<_AssetJournalItem> timeline;
  final AssetProfile? profile;
  final double realized;
}

class _AssetDetailContent extends StatefulWidget {
  const _AssetDetailContent({
    super.key,
    required this.repository,
    required this.data,
    required this.onOpenSettings,
    required this.onJournalSaved,
  });

  final InvestmentRepository repository;
  final _AssetDetailData data;
  final VoidCallback onOpenSettings;

  final VoidCallback onJournalSaved;

  @override
  State<_AssetDetailContent> createState() => _AssetDetailContentState();
}

class _AssetDetailContentState extends State<_AssetDetailContent> {
  _AssetJournalFilter _filter = _AssetJournalFilter.all;
  final _markerAnchor = GlobalKey();
  Set<PriceHistoryMarker> _highlighted = const {};
  Timer? _highlightTimer;

  @override
  void dispose() {
    _highlightTimer?.cancel();
    super.dispose();
  }

  void _showMarkerRows(List<PriceHistoryMarker> markers) {
    _highlightTimer?.cancel();
    setState(() {
      _filter = _AssetJournalFilter.all;
      _highlighted = markers.toSet();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _markerAnchor.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
    });
    _highlightTimer = Timer(const Duration(seconds: 2), () {
      setState(() => _highlighted = const {});
    });
  }

  Future<void> _openJournalItem(_AssetJournalItem item) async {
    final repository = widget.repository;
    final note = item.note;
    final saved = note != null
        ? await showNoteEditor(context, repository, note: note)
        : await showDialog<bool>(
            context: context,
            builder: (context) => TransactionJournalDialog(
              transaction: item.trade,
              entry: item.entry,
              pnl: item.pnl,
              isReadOnly: repository.storageStatus.isReadOnlyCache,
              onSave: repository.saveEntry,
            ),
          );
    if (saved == true && mounted) widget.onJournalSaved();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final repository = widget.repository;
    final markers = [for (final item in data.timeline) ?item.marker];
    final firstHighlighted = data.timeline
        .where((item) => _highlighted.contains(item.marker))
        .firstOrNull;
    final session = PriceHistorySession.of(repository);
    return PriceHistoryPanel(
      ticker: data.asset.ticker,
      session: session,
      averageCost: data.position?.averagePrice,
      markers: markers,
      onMarkerTap: _showMarkerRows,
      loadHistory: (range) =>
          repository.fetchAssetPriceHistory(data.asset, range: range),
      builder: (buildChart, history, range, onRangeChanged) => Scaffold(
        appBar: ChartDetailAppBar(
          context: context,
          title: _AssetTitle(
            asset: data.asset,
            holding: onRangeChanged == null ? null : data.position,
            candles: onRangeChanged == null ? const [] : history!.candles,
          ),
          session: session,
          range: range,
          onRangeChanged: onRangeChanged,
          trailing: onRangeChanged == null
              ? null
              : IconButton(
                  key: const Key('asset-edit-profile'),
                  tooltip: 'Asset settings',
                  onPressed: widget.onOpenSettings,
                  icon: const Icon(Icons.settings_outlined, size: 20),
                ),
        ),
        body: ValueListenableBuilder(
          valueListenable: session.expandedAssetChart,
          builder: (context, expanded, _) => LayoutBuilder(
            builder: (context, constraints) {
              final layout = AdaptiveLayout.of(
                context,
                width: constraints.maxWidth,
              );
              final wide = constraints.maxWidth >= 900;
              final split = wide && !expanded;
              const positionWidth = 300.0;
              final chartWidth =
                  constraints.maxWidth -
                  layout.screenPadding.horizontal -
                  (split ? positionWidth + layout.sectionGap : 0);
              return SingleChildScrollView(
                padding: layout.screenPadding.copyWith(top: 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Flex(
                      direction: split ? Axis.horizontal : Axis.vertical,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: layout.sectionGap,
                      children: [
                        SizedBox(
                          key: const Key('asset-detail-top-row'),
                          width: chartWidth,
                          child: buildChart(
                            pricePaneHeight: wide
                                ? constraints.maxHeight - 80 - layout.sectionGap
                                : null,
                            expanded: wide ? expanded : null,
                          ),
                        ),
                        SizedBox(
                          width: split ? positionWidth : chartWidth,
                          child: SectionPanel(
                            title: 'Current position',
                            child: _PositionSummary(data: data),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: layout.sectionGap),
                    SectionPanel(
                      title: 'Journal',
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
                                  sourceAsset: data.asset,
                                ),
                              ),
                            ),
                          ),
                          child: const Text('View all transactions'),
                        ),
                      ],
                      child: _AssetJournalTimeline(
                        items: data.timeline,
                        filter: _filter,
                        onFilterChanged: (filter) =>
                            setState(() => _filter = filter),
                        highlighted: _highlighted,
                        firstHighlighted: firstHighlighted,
                        markerAnchor: _markerAnchor,
                        onOpen: _openJournalItem,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The toolbar's name, price and day change: the ticker for US assets and
/// the name for Korean ones, with the other on hover.
class _AssetTitle extends StatelessWidget {
  const _AssetTitle({
    required this.asset,
    this.holding,
    this.candles = const [],
  });

  final Asset asset;
  final Holding? holding;
  final List<AssetPriceCandle> candles;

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
    final name = _catalogName(asset);
    final korean = asset.market.toUpperCase() == 'KR';
    final color = change == null ? null : AppTheme.changeColor(change);
    return Semantics(
      header: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Flexible(
            child: Tooltip(
              message: korean ? asset.ticker : name,
              child: Text(
                korean ? name : asset.ticker,
                key: const Key('asset-detail-header-name'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleMedium,
              ),
            ),
          ),
          if (price != null) ...[
            const SizedBox(width: AppTheme.space12),
            Flexible(
              flex: 2,
              child: Tooltip(
                message: change == null
                    ? ''
                    : formatSignedCurrency(change, currency: asset.currency),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: formatCurrency(price, currency: asset.currency),
                        style: textTheme.titleMedium?.copyWith(color: color),
                      ),
                      if (change != null)
                        TextSpan(
                          text: '  ${formatSignedPercent(percent!)}',
                          style: textTheme.bodyMedium?.copyWith(color: color),
                        ),
                    ],
                  ),
                  key: const Key('asset-latest-price'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ],
      ),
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
            : formatSignedPercent(holding.gainLossPercent),
        valueKey: const Key('asset-position-unrealized-pnl-percent'),
        valueColor: holding == null
            ? null
            : AppTheme.changeColor(holding.gainLoss),
        secondary: holding == null
            ? null
            : formatSignedCurrency(holding.gainLoss, currency: currency),
        secondaryKey: const Key('asset-position-unrealized-pnl'),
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
