import 'package:flutter/material.dart';

import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../services/broker_import.dart';
import '../services/portfolio_server_client.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../widgets/freshness_status.dart';
import '../widgets/section_panel.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.repository,
    required this.showStatusChip,
    required this.onShowStatusChipChanged,
    required this.twoLineCompactHoldings,
    required this.onTwoLineCompactHoldingsChanged,
    required this.refreshPreferences,
    required this.onRefreshPreferencesChanged,
    this.onRefreshAttempted,
    this.onBrokerSynced,
    this.serverHost,
    this.onChangeServer,
  });

  final InvestmentRepository repository;
  final bool showStatusChip;
  final ValueChanged<bool> onShowStatusChipChanged;
  final bool twoLineCompactHoldings;
  final ValueChanged<bool> onTwoLineCompactHoldingsChanged;
  final MarketRefreshPreferences refreshPreferences;
  final ValueChanged<MarketRefreshPreferences> onRefreshPreferencesChanged;
  final VoidCallback? onRefreshAttempted;
  final VoidCallback? onBrokerSynced;
  final String? serverHost;
  final VoidCallback? onChangeServer;

  @override
  State<SettingsScreen> createState() => SettingsScreenState();
}

class SettingsScreenState extends State<SettingsScreen> {
  bool _refreshing = false;
  RefreshOutcome? _refreshOutcome;
  bool _syncingBrokers = false;
  BrokerSyncResult? _brokerResult;
  String? _brokerError;

  bool get isRefreshing => _refreshing;

  Future<void> _syncBrokers() async {
    setState(() {
      _syncingBrokers = true;
      _brokerResult = null;
      _brokerError = null;
    });
    try {
      final result = await widget.repository.syncBrokers(
        confirmReplacement: _confirmBrokerReplacement,
      );
      if (!mounted) return;
      setState(() => _brokerResult = result);
      if (result != null) widget.onBrokerSynced?.call();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _brokerError = switch (error) {
          BrokerImportException() => error.message,
          PortfolioServerException() => error.message,
          FormatException() => error.message,
          _ => 'Broker sync failed.',
        };
      });
    } finally {
      if (mounted) setState(() => _syncingBrokers = false);
    }
  }

  Future<bool> _confirmBrokerReplacement(int count) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Replace all $count transactions with broker history?'),
            content: const Text('Opening cash balances will be set to zero.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Replace'),
              ),
            ],
          ),
        ) ??
        false;
  }

  void _showBrokerDetails(BrokerSyncResult result) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Broker sync'),
        scrollable: true,
        content: Text(
          [
            'Skipped records',
            for (final reason in BrokerSkipReason.values)
              '${reason.label} · ${result.skipped[reason] ?? 0}',
            if (result.holdingsMismatches.isNotEmpty) ...[
              '',
              'Holdings mismatches',
              for (final mismatch in result.holdingsMismatches)
                '${mismatch.ticker} · ledger ${mismatch.ledgerQuantity} · broker ${mismatch.brokerQuantity}',
            ],
          ].join('\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _refreshMarketData() async {
    setState(() {
      _refreshing = true;
      _refreshOutcome = null;
    });
    try {
      final snapshot = await widget.repository.refresh();
      if (!mounted) return;
      setState(() {
        _refreshing = false;
        _refreshOutcome = snapshot.refreshOutcome;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(refreshOutcomeMessage(snapshot.refreshOutcome))),
      );
    } catch (_) {
      if (!mounted) return;
      final outcome = RefreshOutcome.failed(
        attemptedAt: DateTime.now().toUtc(),
        source: 'local-cache',
        message: 'Latest price refresh failed.',
      );
      setState(() {
        _refreshing = false;
        _refreshOutcome = outcome;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(refreshOutcomeMessage(outcome))));
    } finally {
      widget.onRefreshAttempted?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final storageStatus = widget.repository.storageStatus;
    final bodyStyle = Theme.of(context).textTheme.bodyMedium;
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = AdaptiveLayout.of(context, width: constraints.maxWidth);
        return SingleChildScrollView(
          padding: layout.screenPadding,
          child: Column(
            children: [
              if (widget.serverHost case final host?) ...[
                SectionPanel(
                  title: 'Server',
                  child: _SettingsList(
                    children: [
                      _SettingsTile(
                        label: host,
                        control: OutlinedButton(
                          onPressed: _syncingBrokers
                              ? null
                              : widget.onChangeServer,
                          child: const Text('Change server'),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: layout.sectionGap),
              ],
              SectionPanel(
                title: 'Brokers',
                child: _SettingsList(
                  children: [
                    _SettingsTile(
                      label: 'Toss and KIS',
                      control: FilledButton(
                        onPressed:
                            _syncingBrokers ||
                                !storageStatus.isServerBacked ||
                                storageStatus.isReadOnlyCache
                            ? null
                            : _syncBrokers,
                        child: _syncingBrokers
                            ? const SizedBox.square(
                                dimension: AppTheme.space16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  semanticsLabel: 'Syncing brokers',
                                ),
                              )
                            : const Text('Sync'),
                      ),
                    ),
                    if (_brokerResult case final result?)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () => _showBrokerDetails(result),
                          child: Text(
                            'Imported ${result.imported} · skipped ${result.skippedCount}'
                            '${result.holdingsMismatches.isEmpty ? '' : ' · mismatches ${result.holdingsMismatches.length}'}',
                          ),
                        ),
                      ),
                    if (_brokerError case final message?)
                      Text(
                        message,
                        style: bodyStyle?.copyWith(color: AppTheme.negative),
                      ),
                  ],
                ),
              ),
              SizedBox(height: layout.sectionGap),
              SectionPanel(
                title: 'Data',
                child: _SettingsList(
                  children: [
                    _SettingsTile(
                      label: 'Portfolio storage',
                      control: Text(
                        storageStatus.label,
                        textAlign: TextAlign.end,
                        style: bodyStyle?.copyWith(color: AppTheme.textMuted),
                      ),
                    ),
                    _SettingsTile(
                      label: 'Latest price refresh',
                      control: FilledButton(
                        key: const Key('settings-refresh-button'),
                        onPressed: _refreshing ? null : _refreshMarketData,
                        child: _refreshing
                            ? const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox.square(
                                    dimension: AppTheme.space16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                  SizedBox(width: AppTheme.space8),
                                  Flexible(child: Text('Refreshing')),
                                ],
                              )
                            : const Text('Refresh latest'),
                      ),
                    ),
                    for (final category in MarketDataCategory.values)
                      _SettingsTile(
                        label: '${category.label} refresh',
                        control: DropdownButton<MarketRefreshInterval>(
                          key: Key(
                            'settings-refresh-interval-${category.name}',
                          ),
                          value: widget.refreshPreferences.intervalFor(
                            category,
                          ),
                          items: [
                            for (final interval in MarketRefreshInterval.values)
                              DropdownMenuItem(
                                value: interval,
                                child: Text(interval.label),
                              ),
                          ],
                          onChanged: (interval) {
                            if (interval == null) return;
                            widget.onRefreshPreferencesChanged(
                              widget.refreshPreferences.withInterval(
                                category,
                                interval,
                              ),
                            );
                          },
                        ),
                      ),
                    if (_refreshOutcome != null && _refreshOutcome!.isProblem)
                      _SettingsTile(
                        label: 'Refresh state',
                        control: Text(
                          refreshOutcomeMessage(_refreshOutcome),
                          textAlign: TextAlign.end,
                          style: bodyStyle?.copyWith(color: AppTheme.negative),
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(height: layout.sectionGap),
              SectionPanel(
                title: 'Display',
                child: _SettingsList(
                  children: [
                    _SwitchSettingsTile(
                      label: 'Status chip',
                      value: widget.showStatusChip,
                      onChanged: widget.onShowStatusChipChanged,
                    ),
                    _SwitchSettingsTile(
                      label: 'Compact holdings rows',
                      value: widget.twoLineCompactHoldings,
                      onChanged: widget.onTwoLineCompactHoldingsChanged,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SettingsList extends StatelessWidget {
  const _SettingsList({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var index = 0; index < children.length; index++) ...[
          children[index],
          if (index != children.length - 1) const Divider(height: 1),
        ],
      ],
    );
  }
}

class _SettingsTile extends StatelessWidget {
  const _SettingsTile({required this.label, required this.control, this.onTap});

  final String label;
  final Widget control;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final labelText = Text(
      label,
      style: Theme.of(context).textTheme.bodyMedium,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 560;
        final child = compact
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  labelText,
                  const SizedBox(height: AppTheme.space8),
                  Align(alignment: Alignment.centerLeft, child: control),
                ],
              )
            : Row(
                children: [
                  Expanded(child: labelText),
                  const SizedBox(width: AppTheme.space16),
                  Flexible(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: control,
                    ),
                  ),
                ],
              );

        return InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppTheme.space12),
            child: child,
          ),
        );
      },
    );
  }
}

class _SwitchSettingsTile extends StatelessWidget {
  const _SwitchSettingsTile({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return _SettingsTile(
      label: label,
      onTap: () => onChanged(!value),
      control: Switch(value: value, onChanged: onChanged),
    );
  }
}
