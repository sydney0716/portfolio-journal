import 'package:flutter/material.dart';

import '../charts/allocation_pie_chart.dart';
import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/formatters.dart';
import '../widgets/data_state_views.dart';
import '../widgets/freshness_status.dart';
import '../widgets/section_panel.dart';
import 'asset_detail_screen.dart';

class PortfolioScreen extends StatefulWidget {
  const PortfolioScreen({
    super.key,
    required this.repository,
    this.twoLineCompactRows = true,
  });

  final InvestmentRepository repository;
  final bool twoLineCompactRows;

  @override
  State<PortfolioScreen> createState() => _PortfolioScreenState();
}

class _PortfolioScreenState extends State<PortfolioScreen> {
  late Future<PortfolioSnapshot> _snapshotFuture;
  var _holdingsCurrencyMode = _HoldingsCurrencyMode.native;
  var _allocationMode = _AllocationMode.type;

  @override
  void initState() {
    super.initState();
    _snapshotFuture = widget.repository.getSnapshot();
  }

  void _retry() {
    setState(() {
      _snapshotFuture = widget.repository.getSnapshot();
    });
  }

  void _openAsset(Asset asset) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) =>
            AssetDetailScreen(repository: widget.repository, asset: asset),
      ),
    );
  }

  void _openAllocationAsset(String ticker, PortfolioSnapshot snapshot) {
    for (final holding in snapshot.holdings) {
      if (holding.asset.ticker.toUpperCase() == ticker.toUpperCase()) {
        _openAsset(holding.asset);
        return;
      }
    }
  }

  List<AllocationPieItem> _assetAllocationItems(PortfolioSnapshot snapshot) {
    return [
      for (final holding in snapshot.holdings)
        AllocationPieItem(
          id: holding.asset.ticker,
          label: holding.asset.chartLabel,
          value: holding.marketValueInBase(snapshot.exchangeRates),
        ),
      if (snapshot.cashBalance > 0)
        AllocationPieItem(
          id: 'portfolio-cash',
          label: 'Cash',
          value: snapshot.cashBalance,
          selectable: false,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PortfolioSnapshot>(
      future: _snapshotFuture,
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
                  ValuationFreshnessNotice(snapshot: data),
                  if (hasValuationFreshnessProblem(data))
                    SizedBox(height: layout.sectionGap),
                  SectionPanel(
                    title: '',
                    actions: [
                      _AllocationModeToggle(
                        value: _allocationMode,
                        onChanged: (value) {
                          setState(() => _allocationMode = value);
                        },
                      ),
                    ],
                    child: AllocationPieChart(
                      allocations: _allocationMode == _AllocationMode.assets
                          ? const {}
                          : _allocationMode.allocationsFor(data),
                      items: _allocationMode == _AllocationMode.assets
                          ? _assetAllocationItems(data)
                          : const [],
                      onAllocationSelected:
                          _allocationMode == _AllocationMode.assets
                          ? (ticker) => _openAllocationAsset(ticker, data)
                          : null,
                    ),
                  ),
                  SizedBox(height: layout.sectionGap),
                  SectionPanel(
                    title: '',
                    actions: [
                      _HoldingsCurrencyToggle(
                        value: _holdingsCurrencyMode,
                        onChanged: (value) {
                          setState(() => _holdingsCurrencyMode = value);
                        },
                      ),
                    ],
                    child: Column(
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            children: [
                              _SummaryPill(
                                label: 'Invested',
                                value: formatCurrency(data.investedValue),
                              ),
                              _SummaryPill(
                                label: 'Cash',
                                value: formatCurrency(data.cashBalance),
                              ),
                              _SummaryPill(
                                label: 'Total',
                                value: formatCurrency(data.totalValue),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(height: layout.sectionGap),
                        if (data.holdings.isEmpty)
                          const _EmptyHoldingsState()
                        else
                          _HoldingsTable(
                            holdings: data.holdings,
                            exchangeRates: data.exchangeRates,
                            currencyMode: _holdingsCurrencyMode,
                            twoLineCompactRows: widget.twoLineCompactRows,
                            onHoldingSelected: (holding) =>
                                _openAsset(holding.asset),
                          ),
                      ],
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

enum _AllocationMode {
  type('Type'),
  currency('Currency'),
  assets('Assets');

  const _AllocationMode(this.label);

  final String label;

  Map<String, double> allocationsFor(PortfolioSnapshot snapshot) {
    return switch (this) {
      _AllocationMode.type => snapshot.allocationByAssetType(),
      _AllocationMode.currency => snapshot.allocationByCurrency(),
      _AllocationMode.assets => snapshot.allocationByAsset(),
    };
  }
}

class _AllocationModeToggle extends StatelessWidget {
  const _AllocationModeToggle({required this.value, required this.onChanged});

  final _AllocationMode value;
  final ValueChanged<_AllocationMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<_AllocationMode>(
      showSelectedIcon: false,
      segments: [
        for (final mode in _AllocationMode.values)
          ButtonSegment<_AllocationMode>(value: mode, label: Text(mode.label)),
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

enum _HoldingsCurrencyMode {
  native(r'$'),
  krw('₩');

  const _HoldingsCurrencyMode(this.label);

  final String label;
}

class _HoldingsCurrencyToggle extends StatelessWidget {
  const _HoldingsCurrencyToggle({required this.value, required this.onChanged});

  final _HoldingsCurrencyMode value;
  final ValueChanged<_HoldingsCurrencyMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<_HoldingsCurrencyMode>(
      showSelectedIcon: false,
      segments: [
        for (final mode in _HoldingsCurrencyMode.values)
          ButtonSegment<_HoldingsCurrencyMode>(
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

class _SummaryPill extends StatelessWidget {
  const _SummaryPill({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 4),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

class _EmptyHoldingsState extends StatelessWidget {
  const _EmptyHoldingsState();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 520;
        final text = Column(
          crossAxisAlignment: narrow
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            Text(
              'No holdings yet',
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: narrow ? TextAlign.center : TextAlign.start,
            ),
            const SizedBox(height: 6),
            Text(
              'Record buy transactions in the ledger to build holdings, cost basis, allocation, and concentration.',
              style: const TextStyle(color: AppTheme.textMuted),
              textAlign: narrow ? TextAlign.center : TextAlign.start,
            ),
          ],
        );
        return SizedBox(
          width: double.infinity,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: narrow
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.account_balance_wallet_outlined,
                        size: 32,
                      ),
                      const SizedBox(height: 12),
                      text,
                    ],
                  )
                : Row(
                    children: [
                      const Icon(
                        Icons.account_balance_wallet_outlined,
                        size: 32,
                      ),
                      const SizedBox(width: 14),
                      Expanded(child: text),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

class _HoldingsTable extends StatefulWidget {
  const _HoldingsTable({
    required this.holdings,
    required this.exchangeRates,
    required this.currencyMode,
    required this.twoLineCompactRows,
    required this.onHoldingSelected,
  });

  final List<Holding> holdings;
  final Map<String, double> exchangeRates;
  final _HoldingsCurrencyMode currencyMode;
  final bool twoLineCompactRows;
  final ValueChanged<Holding> onHoldingSelected;

  @override
  State<_HoldingsTable> createState() => _HoldingsTableState();
}

class _HoldingsTableState extends State<_HoldingsTable> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  String _formatPrice(double value, Holding holding) {
    return switch (widget.currencyMode) {
      _HoldingsCurrencyMode.native => formatCurrency(
        value,
        currency: holding.asset.currency,
      ),
      _HoldingsCurrencyMode.krw => formatCurrency(
        value *
            ExchangeRateHelper.rateFor(
              holding.asset.currency,
              widget.exchangeRates,
            ),
        currency: 'KRW',
      ),
    };
  }

  String _formatMarketValue(Holding holding) {
    return switch (widget.currencyMode) {
      _HoldingsCurrencyMode.native => formatCurrency(
        holding.marketValue,
        currency: holding.asset.currency,
      ),
      _HoldingsCurrencyMode.krw => formatCurrency(
        holding.marketValueInBase(widget.exchangeRates),
        currency: 'KRW',
      ),
    };
  }

  String _formatAmount(double value, Holding holding) {
    return switch (widget.currencyMode) {
      _HoldingsCurrencyMode.native => formatCurrency(
        value,
        currency: holding.asset.currency,
      ),
      _HoldingsCurrencyMode.krw => formatCurrency(
        value *
            ExchangeRateHelper.rateFor(
              holding.asset.currency,
              widget.exchangeRates,
            ),
        currency: 'KRW',
      ),
    };
  }

  String _formatGainLoss(Holding holding) {
    final amount = _formatAmount(holding.gainLoss, holding);
    final signedAmount = holding.gainLoss > 0 ? '+$amount' : amount;
    final percent = holding.gainLossPercent > 0
        ? '+${formatPercent(holding.gainLossPercent)}'
        : formatPercent(holding.gainLossPercent);
    return '$signedAmount ($percent)';
  }

  Widget _assetNameCell(Holding holding, AdaptiveTableMetrics metrics) {
    return SizedBox(
      width: metrics.assetColumnWidth,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          holding.asset.name,
          style: const TextStyle(fontWeight: FontWeight.w800),
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }

  Widget _gainLossCell(Holding holding) {
    return Text(
      formatPercent(holding.gainLossPercent),
      style: TextStyle(
        color: holding.gainLossPercent >= 0
            ? AppTheme.positive
            : AppTheme.negative,
      ),
    );
  }

  Widget _buildCompactCards() {
    return Column(
      children: [
        for (var index = 0; index < widget.holdings.length; index++) ...[
          if (index > 0) const SizedBox(height: 10),
          _CompactHoldingCard(
            key: ValueKey(
              'compact-holding-${widget.holdings[index].asset.ticker}',
            ),
            assetLabel: widget.holdings[index].asset.chartLabel,
            quantity: formatQuantity(widget.holdings[index].quantity),
            value: _formatMarketValue(widget.holdings[index]),
            averageValue: _formatPrice(
              widget.holdings[index].averagePrice,
              widget.holdings[index],
            ),
            gainLoss: _formatGainLoss(widget.holdings[index]),
            gainLossColor: widget.holdings[index].gainLoss >= 0
                ? AppTheme.positive
                : AppTheme.negative,
            currentPrice: _formatPrice(
              widget.holdings[index].latestPrice,
              widget.holdings[index],
            ),
            onTap: () => widget.onHoldingSelected(widget.holdings[index]),
          ),
        ],
      ],
    );
  }

  Widget _buildWideTable({
    required double minTableWidth,
    required AdaptiveTableMetrics metrics,
  }) {
    return ConstrainedBox(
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
          DataColumn(label: Text('Asset')),
          DataColumn(label: Text('Type')),
          DataColumn(label: Text('Sector')),
          DataColumn(label: Text('Qty'), numeric: true),
          DataColumn(label: Text('Avg'), numeric: true),
          DataColumn(label: Text('Last'), numeric: true),
          DataColumn(label: Text('Value'), numeric: true),
          DataColumn(label: Text('P/L'), numeric: true),
        ],
        rows: [
          for (final holding in widget.holdings)
            DataRow(
              onSelectChanged: (_) => widget.onHoldingSelected(holding),
              cells: [
                DataCell(_assetNameCell(holding, metrics)),
                DataCell(Text(holding.asset.displayType)),
                DataCell(Text(holding.asset.sector)),
                DataCell(Text(formatQuantity(holding.quantity))),
                DataCell(Text(_formatPrice(holding.averagePrice, holding))),
                DataCell(Text(_formatPrice(holding.latestPrice, holding))),
                DataCell(Text(_formatMarketValue(holding))),
                DataCell(_gainLossCell(holding)),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = AdaptiveLayout.of(context, width: constraints.maxWidth);
        final metrics = layout.tableMetrics;
        final useCompactRows = layout.isCompact && widget.twoLineCompactRows;
        if (useCompactRows) {
          return _buildCompactCards();
        }
        final targetMinWidth = metrics.minWidth(
          compact: 680,
          wide: 800,
          desktop: 960,
        );
        final minTableWidth = constraints.maxWidth < targetMinWidth
            ? targetMinWidth
            : constraints.maxWidth;
        return Scrollbar(
          controller: _scrollController,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _scrollController,
            scrollDirection: Axis.horizontal,
            child: _buildWideTable(
              minTableWidth: minTableWidth,
              metrics: metrics,
            ),
          ),
        );
      },
    );
  }
}

class _CompactHoldingCard extends StatelessWidget {
  const _CompactHoldingCard({
    super.key,
    required this.assetLabel,
    required this.quantity,
    required this.value,
    required this.averageValue,
    required this.gainLoss,
    required this.gainLossColor,
    required this.currentPrice,
    required this.onTap,
  });

  final String assetLabel;
  final String quantity;
  final String value;
  final String averageValue;
  final String gainLoss;
  final Color gainLossColor;
  final String currentPrice;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      label:
          '$assetLabel, quantity $quantity, value $value, average value $averageValue, P and L $gainLoss, current price $currentPrice',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        assetLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    _CompactHoldingField(
                      label: 'Qty',
                      value: quantity,
                      textAlign: TextAlign.right,
                      crossAxisAlignment: CrossAxisAlignment.end,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _CompactHoldingPair(
                  leftLabel: 'Value',
                  leftValue: value,
                  rightLabel: 'Avg value',
                  rightValue: averageValue,
                ),
                const SizedBox(height: 10),
                _CompactHoldingPair(
                  leftLabel: 'P & L',
                  leftValue: gainLoss,
                  leftColor: gainLossColor,
                  rightLabel: 'Current price',
                  rightValue: currentPrice,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CompactHoldingPair extends StatelessWidget {
  const _CompactHoldingPair({
    required this.leftLabel,
    required this.leftValue,
    required this.rightLabel,
    required this.rightValue,
    this.leftColor,
  });

  final String leftLabel;
  final String leftValue;
  final String rightLabel;
  final String rightValue;
  final Color? leftColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _CompactHoldingField(
            label: leftLabel,
            value: leftValue,
            valueColor: leftColor,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _CompactHoldingField(
            label: rightLabel,
            value: rightValue,
            textAlign: TextAlign.right,
            crossAxisAlignment: CrossAxisAlignment.end,
          ),
        ),
      ],
    );
  }
}

class _CompactHoldingField extends StatelessWidget {
  const _CompactHoldingField({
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
