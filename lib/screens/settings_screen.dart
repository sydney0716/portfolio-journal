import 'package:flutter/material.dart';

import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../widgets/freshness_status.dart';
import '../widgets/section_panel.dart';

enum SettingsNavigationMode {
  auto('Auto'),
  icons('Icons'),
  labels('Labels');

  const SettingsNavigationMode(this.label);

  final String label;
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.repository,
    required this.navigationMode,
    required this.onNavigationModeChanged,
    required this.showStatusChip,
    required this.onShowStatusChipChanged,
    required this.twoLineCompactHoldings,
    required this.onTwoLineCompactHoldingsChanged,
    required this.refreshPreferences,
    required this.onRefreshPreferencesChanged,
    this.onRefreshAttempted,
  });

  final InvestmentRepository repository;
  final SettingsNavigationMode navigationMode;
  final ValueChanged<SettingsNavigationMode> onNavigationModeChanged;
  final bool showStatusChip;
  final ValueChanged<bool> onShowStatusChipChanged;
  final bool twoLineCompactHoldings;
  final ValueChanged<bool> onTwoLineCompactHoldingsChanged;
  final MarketRefreshPreferences refreshPreferences;
  final ValueChanged<MarketRefreshPreferences> onRefreshPreferencesChanged;
  final VoidCallback? onRefreshAttempted;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _refreshing = false;
  RefreshOutcome? _refreshOutcome;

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
    final storageStatus = widget.repository.effectiveStorageStatus;
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = AdaptiveLayout.of(context, width: constraints.maxWidth);
        return SingleChildScrollView(
          padding: layout.screenPadding,
          child: Column(
            children: [
              SectionPanel(
                title: 'Data',
                child: _SettingsList(
                  children: [
                    _SettingsTile(
                      icon: storageStatus.isServerBacked
                          ? Icons.cloud_done_outlined
                          : Icons.storage_outlined,
                      label: 'Portfolio storage',
                      control: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            storageStatus.label,
                            textAlign: TextAlign.end,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            storageStatus.detail,
                            textAlign: TextAlign.end,
                            style: TextStyle(
                              color: storageStatus.isReadOnlyCache
                                  ? AppTheme.negative
                                  : AppTheme.textMuted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _SettingsTile(
                      icon: Icons.sync_outlined,
                      label: 'Latest price refresh',
                      control: FilledButton.icon(
                        key: const Key('settings-refresh-button'),
                        onPressed: _refreshing ? null : _refreshMarketData,
                        icon: _refreshing
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.refresh),
                        label: Text(
                          _refreshing ? 'Refreshing' : 'Refresh latest',
                        ),
                      ),
                    ),
                    for (final category in MarketDataCategory.values)
                      _SettingsTile(
                        icon: _refreshIconFor(category),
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
                        icon: Icons.error_outline,
                        label: 'Refresh state',
                        control: Text(
                          refreshOutcomeMessage(_refreshOutcome),
                          textAlign: TextAlign.end,
                          style: const TextStyle(color: AppTheme.negative),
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
                    _SettingsTile(
                      icon: Icons.view_sidebar_outlined,
                      label: 'Navigation labels',
                      control: SegmentedButton<SettingsNavigationMode>(
                        showSelectedIcon: false,
                        segments: [
                          for (final mode in SettingsNavigationMode.values)
                            ButtonSegment<SettingsNavigationMode>(
                              value: mode,
                              label: Text(mode.label),
                            ),
                        ],
                        selected: {widget.navigationMode},
                        onSelectionChanged: (selected) {
                          widget.onNavigationModeChanged(selected.single);
                        },
                      ),
                    ),
                    _SwitchSettingsTile(
                      icon: Icons.storage_outlined,
                      label: 'Status chip',
                      value: widget.showStatusChip,
                      onChanged: widget.onShowStatusChipChanged,
                    ),
                    _SwitchSettingsTile(
                      icon: Icons.table_rows_outlined,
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

IconData _refreshIconFor(MarketDataCategory category) {
  return switch (category) {
    MarketDataCategory.crypto => Icons.currency_bitcoin,
    MarketDataCategory.securities => Icons.show_chart,
    MarketDataCategory.fx => Icons.currency_exchange,
  };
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
  const _SettingsTile({
    required this.icon,
    required this.label,
    required this.control,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final Widget control;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 560;
        final labelRow = Row(
          children: [
            ExcludeSemantics(
              child: Icon(icon, color: AppTheme.textMuted, size: 18),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        );

        final child = compact
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  labelRow,
                  const SizedBox(height: 10),
                  Align(alignment: Alignment.centerLeft, child: control),
                ],
              )
            : Row(
                children: [
                  Expanded(child: labelRow),
                  const SizedBox(width: 16),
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
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: child,
          ),
        );
      },
    );
  }
}

class _SwitchSettingsTile extends StatelessWidget {
  const _SwitchSettingsTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return _SettingsTile(
      icon: icon,
      label: label,
      onTap: () => onChanged(!value),
      control: Switch(value: value, onChanged: onChanged),
    );
  }
}
