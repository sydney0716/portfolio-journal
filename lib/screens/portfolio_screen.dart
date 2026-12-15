import 'package:flutter/material.dart';

import '../charts/allocation_bar.dart';
import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/formatters.dart';
import '../utils/transaction_pnl.dart';
import '../widgets/data_state_views.dart';
import '../widgets/freshness_status.dart';
import '../widgets/section_panel.dart';
import 'asset_detail_screen.dart';

class PortfolioScreen extends StatefulWidget {
  const PortfolioScreen({
    super.key,
    required this.repository,
    this.twoLineCompactRows = true,
    this.dataRevision = 0,
    this.holdingsCurrencyMode,
    this.onHoldingsCurrencyChanged,
    this.showCurrencyToggle = true,
  });

  final InvestmentRepository repository;
  final bool twoLineCompactRows;
  final int dataRevision;
  final HoldingsCurrencyMode? holdingsCurrencyMode;
  final ValueChanged<HoldingsCurrencyMode>? onHoldingsCurrencyChanged;
  final bool showCurrencyToggle;

  @override
  State<PortfolioScreen> createState() => _PortfolioScreenState();
}

class _PortfolioScreenState extends State<PortfolioScreen> {
  late Future<_PortfolioData> _portfolioFuture;
  var _holdingsCurrencyMode = HoldingsCurrencyMode.native;

  @override
  void initState() {
    super.initState();
    _portfolioFuture = _loadPortfolio();
  }

  @override
  void didUpdateWidget(PortfolioScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dataRevision != widget.dataRevision ||
        oldWidget.repository != widget.repository) {
      _portfolioFuture = _loadPortfolio();
    }
  }

  void _retry() {
    setState(() {
      _portfolioFuture = _loadPortfolio();
    });
  }

  Future<void> _openAsset(Asset asset) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) =>
            AssetDetailScreen(repository: widget.repository, asset: asset),
      ),
    );
    if (mounted) _retry();
  }

  Future<_PortfolioData> _loadPortfolio() async {
    final repository = widget.repository;
    final snapshot = await repository.getSnapshot();
    final transactions = await repository.getTransactions();
    return _PortfolioData(snapshot, transactions);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_PortfolioData>(
      future: _portfolioFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError && !snapshot.hasData) {
          return DataLoadErrorView(
            title: 'Portfolio data could not be loaded',
            error: snapshot.error,
            onRetry: _retry,
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final data = snapshot.data!;
        final currencyMode =
            widget.holdingsCurrencyMode ?? _holdingsCurrencyMode;
        return LayoutBuilder(
          builder: (context, constraints) {
            final layout = AdaptiveLayout.of(
              context,
              width: constraints.maxWidth,
            );
            return SingleChildScrollView(
              padding: layout.screenPadding,
              child: Column(
                children: [
                  Column(
                    spacing: layout.sectionGap,
                    children: [
                      for (final mode in _AllocationMode.values)
                        AllocationBar(
                          key: ValueKey('allocation-${mode.name}'),
                          label: mode.label,
                          values: mode.allocationsFor(data),
                          total: data.total,
                          currency: data.snapshot.baseCurrency,
                          cashLabels: mode == _AllocationMode.currency
                              ? data.cashInBase.keys.toSet().difference({
                                  for (final holding in data.snapshot.holdings)
                                    if (holding.asset.type != AssetType.cash &&
                                        holding.marketValue != 0)
                                      holding.asset.currency.toUpperCase(),
                                })
                              : const {'Cash'},
                        ),
                    ],
                  ),
                  SizedBox(height: layout.sectionGap),
                  SectionPanel(
                    title: '',
                    actions: [
                      if (data.snapshot.hasStaleValuation ||
                          widget.showCurrencyToggle)
                        Row(
                          children: [
                            if (data.snapshot.hasStaleValuation)
                              const StaleMarker(
                                key: Key('valuation-stale-marker'),
                              ),
                            if (widget.showCurrencyToggle) ...[
                              const Spacer(),
                              HoldingsCurrencyToggle(
                                value: currencyMode,
                                onChanged:
                                    widget.onHoldingsCurrencyChanged ??
                                    (mode) => setState(
                                      () => _holdingsCurrencyMode = mode,
                                    ),
                              ),
                            ],
                          ],
                        ),
                    ],
                    child:
                        data.snapshot.holdings.isEmpty &&
                            data.cashInBase.isEmpty
                        ? const _EmptyHoldingsState()
                        : HoldingsTable._(
                            data,
                            currencyMode: currencyMode,
                            twoLineCompactRows: widget.twoLineCompactRows,
                            onHoldingSelected: (holding) =>
                                _openAsset(holding.asset),
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _PortfolioData {
  _PortfolioData(this.snapshot, List<TransactionRecord> transactions) {
    final exchangeRates = snapshot.exchangeRates;
    for (final entry in snapshot.cashBalances.entries) {
      if (entry.value == 0) continue;
      final currency = entry.key.toUpperCase();
      final amount = entry.value * rateFor(currency);
      cashInBase.update(
        currency,
        (value) => value + amount,
        ifAbsent: () => amount,
      );
    }
    for (final pnl in TransactionPnL.byTransactionId(
      transactions,
      exchangeRates,
    ).values) {
      final ticker = pnl.asset.ticker.toUpperCase();
      realizedByTicker.update(
        ticker,
        (amount) => amount + pnl.amount,
        ifAbsent: () => pnl.amount,
      );
    }
  }

  final PortfolioSnapshot snapshot;
  final cashInBase = <String, double>{};
  final realizedByTicker = <String, double>{};
  late final double total = snapshot.totalValue;

  double rateFor(String currency) =>
      ExchangeRateHelper.rateFor(currency, snapshot.exchangeRates);

  double valueOf(Holding holding) =>
      holding.marketValueInBase(snapshot.exchangeRates);

  double realizedOf(Holding holding) =>
      realizedByTicker[holding.asset.ticker.toUpperCase()] ?? 0;

  double? weightOf(double amount) => total == 0 ? null : amount / total;

  String weight(double amount) {
    final share = weightOf(amount);
    return share == null ? '–' : formatPercent(share);
  }
}

String _marketFor(Asset asset) {
  if (asset.type == AssetType.crypto) return 'Crypto';
  return asset.isKoreanListing ? 'KR' : asset.market.trim().toUpperCase();
}

String _nameFor(Asset asset) =>
    asset.name.trim().isEmpty ? asset.ticker : asset.name;

enum _AllocationMode {
  type('Type'),
  market('Market'),
  sector('Sector'),
  currency('Currency');

  const _AllocationMode(this.label);

  final String label;

  String _labelFor(Asset asset) {
    return switch (this) {
      type => asset.displayType,
      market => asset.type == AssetType.cash ? 'Cash' : _marketFor(asset),
      sector => switch (asset.type) {
        AssetType.cash => 'Cash',
        AssetType.etf => 'ETF',
        _ => asset.sector.trim().isEmpty ? 'Unknown' : asset.sector.trim(),
      },
      currency => asset.currency.toUpperCase(),
    };
  }

  Map<String, double> allocationsFor(_PortfolioData data) {
    final values = this == currency
        ? Map<String, double>.of(data.cashInBase)
        : {'Cash': data.snapshot.cashBalance};
    for (final holding in data.snapshot.holdings) {
      final label = _labelFor(holding.asset);
      final amount = data.valueOf(holding);
      values.update(label, (value) => value + amount, ifAbsent: () => amount);
    }
    return values;
  }
}

enum HoldingsCurrencyMode {
  native(r'$'),
  krw('₩');

  const HoldingsCurrencyMode(this.label);

  final String label;
}

class HoldingsCurrencyToggle extends StatelessWidget {
  const HoldingsCurrencyToggle({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final HoldingsCurrencyMode value;
  final ValueChanged<HoldingsCurrencyMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<HoldingsCurrencyMode>(
      showSelectedIcon: false,
      segments: [
        for (final mode in HoldingsCurrencyMode.values)
          ButtonSegment<HoldingsCurrencyMode>(
            value: mode,
            label: Text(mode.label),
          ),
      ],
      selected: {value},
      onSelectionChanged: (selected) => onChanged(selected.single),
    );
  }
}

class _EmptyHoldingsState extends StatelessWidget {
  const _EmptyHoldingsState();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 520;
        return SizedBox(
          width: double.infinity,
          child: Padding(
            padding: const EdgeInsets.all(AppTheme.space16),
            child: Column(
              crossAxisAlignment: narrow
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                Text('No holdings yet', style: textTheme.titleMedium),
                const SizedBox(height: AppTheme.space8),
                Text(
                  'Record buy transactions in the ledger to build holdings, cost basis, allocation, and concentration.',
                  style: textTheme.bodyMedium?.copyWith(
                    color: AppTheme.textMuted,
                  ),
                  textAlign: narrow ? TextAlign.center : TextAlign.start,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

enum _HoldingColumn {
  asset('Asset'),
  quantity('Qty'),
  averageCost('Avg cost'),
  price('Price'),
  value('Value'),
  weight('Weight'),
  day('Day %'),
  unrealized('Unrealized P&L'),
  realized('Realized P&L');

  const _HoldingColumn(this.label);

  final String label;

  double? amount(Holding holding, _PortfolioData data) => switch (this) {
    asset => null,
    quantity => holding.quantity,
    averageCost => holding.averagePrice * data.rateFor(holding.asset.currency),
    price => holding.latestPrice * data.rateFor(holding.asset.currency),
    value => data.valueOf(holding),
    weight => data.weightOf(data.valueOf(holding)),
    day => holding.dayChangePercent,
    unrealized => holding.gainLoss * data.rateFor(holding.asset.currency),
    realized => data.realizedOf(holding) * data.rateFor(holding.asset.currency),
  };
}

class HoldingsTable extends StatefulWidget {
  HoldingsTable.dashboard({
    super.key,
    required PortfolioSnapshot snapshot,
    required this.currencyMode,
    required this.onHoldingSelected,
  }) : _data = _PortfolioData(snapshot, const []),
       twoLineCompactRows = false,
       showPortfolioColumns = false;

  const HoldingsTable._(
    this._data, {
    required this.currencyMode,
    required this.twoLineCompactRows,
    required this.onHoldingSelected,
  }) : showPortfolioColumns = true;

  final _PortfolioData _data;
  final bool showPortfolioColumns;
  final HoldingsCurrencyMode currencyMode;
  final bool twoLineCompactRows;
  final ValueChanged<Holding> onHoldingSelected;

  @override
  State<HoldingsTable> createState() => _HoldingsTableState();
}

class _HoldingsTableState extends State<HoldingsTable> {
  final _scrollController = ScrollController();
  var _sortColumn = _HoldingColumn.value;
  var _ascending = false;

  _PortfolioData get _data => widget._data;

  List<_HoldingColumn> get _columns => widget.showPortfolioColumns
      ? _HoldingColumn.values
      : const [
          _HoldingColumn.asset,
          _HoldingColumn.quantity,
          _HoldingColumn.averageCost,
          _HoldingColumn.value,
          _HoldingColumn.unrealized,
        ];

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _sortBy(int index, bool ascending) {
    setState(() {
      _sortColumn = _columns[index];
      _ascending = ascending;
    });
  }

  int _compareHoldings(Holding a, Holding b) {
    final byName = _nameFor(
      a.asset,
    ).toLowerCase().compareTo(_nameFor(b.asset).toLowerCase());
    if (_sortColumn == _HoldingColumn.asset && byName != 0) {
      return _ascending ? byName : -byName;
    }
    final first = _sortColumn.amount(a, _data);
    final second = _sortColumn.amount(b, _data);
    if (first == null && second != null) return 1;
    if (first != null && second == null) return -1;
    if (first != null && second != null) {
      final order = first.compareTo(second);
      if (order != 0) return _ascending ? order : -order;
    }
    return byName != 0 ? byName : a.asset.ticker.compareTo(b.asset.ticker);
  }

  String _formatAmount(double value, String currency, {bool signed = false}) {
    if (widget.currencyMode == HoldingsCurrencyMode.krw) {
      value *= _data.rateFor(currency) / _data.rateFor('KRW');
      currency = 'KRW';
    }
    return signed
        ? formatSignedCurrency(value, currency: currency)
        : formatCurrency(value, currency: currency);
  }

  String _formatBase(double value) =>
      formatCurrency(value, currency: _data.snapshot.baseCurrency);

  String _formatCash(MapEntry<String, double> cash) =>
      _formatAmount(cash.value / _data.rateFor(cash.key), cash.key);

  String _formatUnrealized(Holding holding) {
    final amount = _formatAmount(
      holding.gainLoss,
      holding.asset.currency,
      signed: true,
    );
    return '$amount (${formatSignedPercent(holding.gainLossPercent)})';
  }

  Text _changeText(String value, double? change) =>
      Text(value, style: TextStyle(color: AppTheme.changeColor(change ?? 0)));

  Text _dayChange(Holding holding) {
    final day = holding.dayChangePercent;
    return _changeText(day == null ? '–' : formatSignedPercent(day), day);
  }

  Widget _assetName(Holding holding, AdaptiveTableMetrics metrics) {
    return SizedBox(
      width: metrics.assetColumnWidth,
      child: Text(
        _nameFor(holding.asset),
        style: Theme.of(context).textTheme.titleSmall,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  DataRow _groupHeader(String group, double total) {
    final style = Theme.of(context).textTheme.titleSmall;
    return DataRow(
      color: const WidgetStatePropertyAll(AppTheme.surfaceAlt),
      cells: [
        DataCell(Text(group, style: style)),
        DataCell.empty,
        DataCell.empty,
        DataCell.empty,
        DataCell(Text(_formatBase(total), style: style)),
        DataCell(Text(_data.weight(total), style: style)),
        DataCell.empty,
        DataCell.empty,
        DataCell.empty,
      ],
    );
  }

  DataRow _holdingRow(Holding holding, AdaptiveTableMetrics metrics) {
    final currency = holding.asset.currency;
    final realized = _data.realizedOf(holding);
    return DataRow(
      key: ValueKey(holding.asset.ticker),
      onSelectChanged: (_) => widget.onHoldingSelected(holding),
      cells: [
        for (final column in _columns)
          DataCell(switch (column) {
            _HoldingColumn.asset => _assetName(holding, metrics),
            _HoldingColumn.quantity => Text(formatQuantity(holding.quantity)),
            _HoldingColumn.averageCost => Text(
              _formatAmount(holding.averagePrice, currency),
            ),
            _HoldingColumn.price => Text(
              _formatAmount(holding.latestPrice, currency),
            ),
            _HoldingColumn.value => Text(
              _formatAmount(holding.marketValue, currency),
            ),
            _HoldingColumn.weight => Text(_data.weight(_data.valueOf(holding))),
            _HoldingColumn.day => _dayChange(holding),
            _HoldingColumn.unrealized => _changeText(
              _formatUnrealized(holding),
              holding.gainLoss,
            ),
            _HoldingColumn.realized => _changeText(
              realized == 0
                  ? '–'
                  : _formatAmount(realized, currency, signed: true),
              realized,
            ),
          }),
      ],
    );
  }

  DataRow _cashRow(MapEntry<String, double> cash) => DataRow(
    cells: [
      for (final column in _columns)
        switch (column) {
          _HoldingColumn.asset => DataCell(
            Text(widget.showPortfolioColumns ? cash.key : 'Cash (${cash.key})'),
          ),
          _HoldingColumn.value => DataCell(Text(_formatCash(cash))),
          _HoldingColumn.weight => DataCell(Text(_data.weight(cash.value))),
          _ => DataCell.empty,
        },
    ],
  );

  Widget _buildWideTable(
    AdaptiveTableMetrics metrics,
    double minTableWidth,
    Map<String, List<Holding>> markets,
    List<MapEntry<String, double>> cash,
  ) {
    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: minTableWidth),
      child: DataTable(
        showCheckboxColumn: false,
        sortColumnIndex: _columns.indexOf(_sortColumn),
        sortAscending: _ascending,
        columnSpacing: metrics.columnSpacing,
        dataRowMinHeight: metrics.dataRowMinHeight,
        dataRowMaxHeight: double.infinity,
        headingRowHeight: metrics.headingRowHeight,
        horizontalMargin: metrics.horizontalMargin,
        columns: [
          for (final column in _columns)
            DataColumn(
              label: Text(column.label),
              numeric: column != _HoldingColumn.asset,
              onSort: _sortBy,
            ),
        ],
        rows: [
          for (final market in markets.entries) ...[
            if (widget.showPortfolioColumns)
              _groupHeader(market.key, _marketValue(market.value)),
            for (final holding in market.value) _holdingRow(holding, metrics),
          ],
          if (widget.showPortfolioColumns && cash.isNotEmpty)
            _groupHeader('Cash', _data.snapshot.cashBalance),
          for (final balance in cash) _cashRow(balance),
        ],
      ),
    );
  }

  double _marketValue(List<Holding> holdings) =>
      holdings.fold(0.0, (sum, holding) => sum + _data.valueOf(holding));

  Widget _compactGroupHeader(String label, double total) {
    return ColoredBox(
      color: AppTheme.surfaceAlt,
      child: _CompactValueRow(
        label: label,
        value: _formatBase(total),
        weight: _data.weight(total),
      ),
    );
  }

  Widget _buildCompactRows(
    Map<String, List<Holding>> markets,
    List<MapEntry<String, double>> cash,
  ) {
    return Column(
      children: [
        for (final market in markets.entries) ...[
          _compactGroupHeader(market.key, _marketValue(market.value)),
          for (final holding in market.value)
            _CompactHoldingCard(
              key: ValueKey('compact-holding-${holding.asset.ticker}'),
              assetLabel: _nameFor(holding.asset),
              value: _formatAmount(holding.marketValue, holding.asset.currency),
              weight: _data.weight(_data.valueOf(holding)),
              quantityAtPrice:
                  '${formatQuantity(holding.quantity)} @ '
                  '${_formatAmount(holding.latestPrice, holding.asset.currency)}',
              dayChange: _dayChange(holding),
              unrealized: _changeText(
                _formatUnrealized(holding),
                holding.gainLoss,
              ),
              onTap: () => widget.onHoldingSelected(holding),
            ),
        ],
        if (cash.isNotEmpty) ...[
          _compactGroupHeader('Cash', _data.snapshot.cashBalance),
          for (final balance in cash)
            _CompactValueRow(
              label: balance.key,
              value: _formatCash(balance),
              weight: _data.weight(balance.value),
            ),
        ],
      ],
    );
  }

  Map<String, List<Holding>> _marketGroups() {
    final markets = <String, List<Holding>>{};
    for (final holding in _data.snapshot.holdings) {
      markets.putIfAbsent(_marketFor(holding.asset), () => []).add(holding);
    }
    final marketNames = markets.keys.toList()..sort();
    return {
      for (final name in {'US', 'KR', 'Crypto', ...marketNames})
        if (markets[name] case final holdings?)
          name: holdings..sort(_compareHoldings),
    };
  }

  @override
  Widget build(BuildContext context) {
    final orderedMarkets = widget.showPortfolioColumns
        ? _marketGroups()
        : {'': _data.snapshot.holdings.toList()..sort(_compareHoldings)};
    final cash = _data.cashInBase.entries.toList()
      ..sort((a, b) {
        if (_sortColumn == _HoldingColumn.asset) {
          return _ascending ? a.key.compareTo(b.key) : b.key.compareTo(a.key);
        }
        final byValue = _sortColumn == _HoldingColumn.weight && _data.total < 0
            ? a.value.compareTo(b.value)
            : b.value.compareTo(a.value);
        final ascending =
            _ascending &&
            (_sortColumn == _HoldingColumn.value ||
                _sortColumn == _HoldingColumn.weight);
        return byValue == 0
            ? a.key.compareTo(b.key)
            : (ascending ? -byValue : byValue);
      });

    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = AdaptiveLayout.of(context, width: constraints.maxWidth);
        final metrics = layout.tableMetrics;
        if (layout.isCompact && widget.twoLineCompactRows) {
          return _buildCompactRows(orderedMarkets, cash);
        }
        return Scrollbar(
          controller: _scrollController,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _scrollController,
            scrollDirection: Axis.horizontal,
            child: _buildWideTable(
              metrics,
              constraints.maxWidth,
              orderedMarkets,
              cash,
            ),
          ),
        );
      },
    );
  }
}

class _CompactValueRow extends StatelessWidget {
  const _CompactValueRow({
    required this.label,
    required this.value,
    required this.weight,
  });

  final String label;
  final String value;
  final String weight;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppTheme.space8),
      child: Row(
        spacing: AppTheme.space8,
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          Flexible(
            child: FittedBox(fit: BoxFit.scaleDown, child: Text(value)),
          ),
          Text(weight),
        ],
      ),
    );
  }
}

class _CompactHoldingCard extends StatelessWidget {
  const _CompactHoldingCard({
    super.key,
    required this.assetLabel,
    required this.value,
    required this.weight,
    required this.quantityAtPrice,
    required this.dayChange,
    required this.unrealized,
    required this.onTap,
  });

  final String assetLabel;
  final String value;
  final String weight;
  final String quantityAtPrice;
  final Text dayChange;
  final Text unrealized;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Column(
        children: [
          _CompactValueRow(label: assetLabel, value: value, weight: weight),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.space8,
              0,
              AppTheme.space8,
              AppTheme.space8,
            ),
            child: DefaultTextStyle.merge(
              style: Theme.of(context).textTheme.bodySmall,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                spacing: AppTheme.space8,
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(quantityAtPrice),
                    ),
                  ),
                  Semantics(label: 'Day change', child: dayChange),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Semantics(
                        label: 'Unrealized P&L',
                        child: unrealized,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1, thickness: 1, color: AppTheme.border),
        ],
      ),
    );
  }
}
