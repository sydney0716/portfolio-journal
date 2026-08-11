import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../services/market_refresh_preferences_store.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import 'dashboard_screen.dart';
import 'portfolio_screen.dart';
import 'settings_screen.dart';
import 'transactions_screen.dart';

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.repository,
    required this.refreshPreferencesStore,
    required this.initialRefreshPreferences,
  });

  final InvestmentRepository repository;
  final MarketRefreshPreferencesStore refreshPreferencesStore;
  final MarketRefreshPreferences initialRefreshPreferences;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  static const _compactPreviewWidth = 390.0;
  static const _windowChannel = MethodChannel('portfolio_journal/window');

  var _selectedIndex = 0;
  var _navigationMode = SettingsNavigationMode.auto;
  bool? _navigationRailExpandedOverride;
  var _showStatusChip = true;
  var _twoLineCompactHoldings = true;
  var _compactPreview = false;
  late MarketRefreshPreferences _refreshPreferences;
  Timer? _autoRefreshTimer;
  bool _autoRefreshInFlight = false;
  bool _appIsResumed = true;
  var _marketDataRevision = 0;

  late final List<_Destination> _destinations = [
    _Destination(
      label: 'Dashboard',
      tooltip: 'Dashboard overview',
      icon: Icons.dashboard_outlined,
      selectedIcon: Icons.dashboard,
      builder: () => DashboardScreen(
        key: ValueKey('dashboard-$_marketDataRevision'),
        repository: widget.repository,
        onRefreshAttempted: _recordManualRefreshAttempt,
      ),
    ),
    _Destination(
      label: 'Portfolio',
      tooltip: 'Portfolio holdings',
      icon: Icons.pie_chart_outline,
      selectedIcon: Icons.pie_chart,
      builder: () => PortfolioScreen(
        key: ValueKey('portfolio-$_marketDataRevision'),
        repository: widget.repository,
        twoLineCompactRows: _twoLineCompactHoldings,
      ),
    ),
    _Destination(
      label: 'Transactions',
      tooltip: 'Manual transaction records',
      icon: Icons.receipt_long_outlined,
      selectedIcon: Icons.receipt_long,
      builder: () => TransactionsScreen(repository: widget.repository),
    ),
    _Destination(
      label: 'Settings',
      tooltip: 'App settings and status',
      icon: Icons.settings_outlined,
      selectedIcon: Icons.settings,
      builder: () => SettingsScreen(
        repository: widget.repository,
        navigationMode: _navigationMode,
        onNavigationModeChanged: (value) {
          setState(() {
            _navigationMode = value;
            _navigationRailExpandedOverride = null;
          });
        },
        showStatusChip: _showStatusChip,
        onShowStatusChipChanged: (value) {
          setState(() => _showStatusChip = value);
        },
        twoLineCompactHoldings: _twoLineCompactHoldings,
        onTwoLineCompactHoldingsChanged: (value) {
          setState(() => _twoLineCompactHoldings = value);
        },
        refreshPreferences: _refreshPreferences,
        onRefreshPreferencesChanged: _updateRefreshPreferences,
        onRefreshAttempted: _recordManualRefreshAttempt,
      ),
    ),
  ];

  @override
  void initState() {
    super.initState();
    _refreshPreferences = widget.initialRefreshPreferences;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scheduleNextAutomaticRefresh();
    });
  }

  @override
  void dispose() {
    _autoRefreshTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appIsResumed = state == AppLifecycleState.resumed;
    if (_appIsResumed) {
      _scheduleNextAutomaticRefresh();
    } else {
      _autoRefreshTimer?.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _destinations[_selectedIndex];
    return LayoutBuilder(
      builder: (context, constraints) {
        final useCompactPreview =
            _compactPreview && constraints.maxWidth > _compactPreviewWidth;
        final layout = AdaptiveLayout.of(
          context,
          width: useCompactPreview
              ? _compactPreviewWidth
              : constraints.maxWidth,
        );
        final useRail = layout.useNavigationRail;
        final defaultExtendedRail = _extendedRailFor(layout);
        final extendedRail =
            layout.width >= 900 &&
            (_navigationRailExpandedOverride ?? defaultExtendedRail);
        final railLabelType = _railLabelTypeFor(
          extendedRail: extendedRail,
          railExpandedOverride: _navigationRailExpandedOverride,
        );
        final railExpanded =
            extendedRail || _navigationRailExpandedOverride == true;
        final content = Scaffold(
          appBar: AppBar(
            toolbarHeight: layout.appBarHeight,
            title: Text(selected.label),
            actions: _showStatusChip
                ? [
                    Padding(
                      padding: const EdgeInsets.only(right: 16),
                      child: _ModeChip(
                        compact: layout.isCompact,
                        compactPreview: useCompactPreview,
                        storageStatus: widget.repository.effectiveStorageStatus,
                        onPressed: _toggleCompactPreview,
                      ),
                    ),
                  ]
                : null,
          ),
          drawer: useRail
              ? null
              : NavigationDrawer(
                  selectedIndex: _selectedIndex,
                  onDestinationSelected: (index) {
                    Navigator.of(context).maybePop();
                    setState(() => _selectedIndex = index);
                  },
                  children: [
                    const _DrawerHeader(),
                    const Divider(height: 1),
                    const SizedBox(height: 8),
                    for (final destination in _destinations)
                      NavigationDrawerDestination(
                        icon: Icon(destination.icon, semanticLabel: null),
                        selectedIcon: Icon(
                          destination.selectedIcon,
                          semanticLabel: null,
                        ),
                        label: Text(destination.label),
                      ),
                  ],
                ),
          body: SafeArea(top: false, child: selected.builder()),
        );

        if (!useRail) {
          return useCompactPreview
              ? _CompactPreviewFrame(
                  width: _compactPreviewWidth,
                  child: content,
                )
              : content;
        }

        return Scaffold(
          body: Row(
            children: [
              NavigationRail(
                selectedIndex: _selectedIndex,
                onDestinationSelected: (index) {
                  setState(() => _selectedIndex = index);
                },
                extended: extendedRail,
                labelType: extendedRail
                    ? NavigationRailLabelType.none
                    : railLabelType,
                groupAlignment: -1,
                scrollable: true,
                leading: _RailHeader(
                  extended: extendedRail,
                  expanded: railExpanded,
                  onToggleExpanded: () {
                    setState(() {
                      _navigationRailExpandedOverride = !railExpanded;
                    });
                  },
                ),
                destinations: [
                  for (final destination in _destinations)
                    NavigationRailDestination(
                      icon: _RailIcon(
                        icon: destination.icon,
                        tooltip: destination.tooltip,
                      ),
                      selectedIcon: _RailIcon(
                        icon: destination.selectedIcon,
                        tooltip: destination.tooltip,
                        selected: true,
                      ),
                      label: Text(destination.label),
                    ),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: content),
            ],
          ),
        );
      },
    );
  }

  Future<void> _toggleCompactPreview() async {
    final enabled = !_compactPreview;
    setState(() => _compactPreview = enabled);
    try {
      await _windowChannel.invokeMethod<void>('setCompactPreview', {
        'enabled': enabled,
      });
    } on MissingPluginException {
      // Non-macOS targets do not provide a native window to resize.
    }
  }

  void _updateRefreshPreferences(MarketRefreshPreferences preferences) {
    if (!mounted) return;
    setState(() => _refreshPreferences = preferences);
    unawaited(_saveRefreshPreferences(preferences));
    _scheduleNextAutomaticRefresh();
  }

  void _recordManualRefreshAttempt() {
    if (!mounted) return;
    final preferences = _refreshPreferences.recordAttempt(
      allMarketDataCategories,
      DateTime.now().toUtc(),
    );
    setState(() => _refreshPreferences = preferences);
    unawaited(_saveRefreshPreferences(preferences));
    _scheduleNextAutomaticRefresh();
  }

  Future<void> _saveRefreshPreferences(
    MarketRefreshPreferences preferences,
  ) async {
    try {
      await widget.refreshPreferencesStore.save(preferences);
    } catch (_) {
      // Preference writes are best-effort.
    }
  }

  void _scheduleNextAutomaticRefresh() {
    _autoRefreshTimer?.cancel();
    if (!_appIsResumed || _autoRefreshInFlight) return;

    final now = DateTime.now().toUtc();
    final dueCategories = <MarketDataCategory>{};
    DateTime? nextRefreshAt;
    for (final category in MarketDataCategory.values) {
      final duration = _refreshPreferences.intervalFor(category).duration;
      if (duration == null) continue;
      final lastAttempt = _refreshPreferences.lastAttemptAtFor(category);
      final refreshAt = lastAttempt?.add(duration) ?? now;
      if (!refreshAt.isAfter(now)) {
        dueCategories.add(category);
      } else if (nextRefreshAt == null || refreshAt.isBefore(nextRefreshAt)) {
        nextRefreshAt = refreshAt;
      }
    }

    if (dueCategories.isNotEmpty) {
      unawaited(_runAutomaticRefresh(dueCategories));
      return;
    }
    if (nextRefreshAt == null) return;
    _autoRefreshTimer = Timer(
      nextRefreshAt.difference(now),
      _scheduleNextAutomaticRefresh,
    );
  }

  Future<void> _runAutomaticRefresh(Set<MarketDataCategory> categories) async {
    if (_autoRefreshInFlight || !_appIsResumed) return;
    _autoRefreshInFlight = true;
    final preferences = _refreshPreferences.recordAttempt(
      categories,
      DateTime.now().toUtc(),
    );
    if (mounted) {
      setState(() => _refreshPreferences = preferences);
    } else {
      _refreshPreferences = preferences;
    }
    try {
      await _saveRefreshPreferences(preferences);
      try {
        await widget.repository.refreshSelectedMarketData(
          categories: categories,
        );
        if (mounted) {
          setState(() => _marketDataRevision += 1);
        }
      } catch (_) {
        // Keep the cached valuation if refresh fails.
      }
    } finally {
      _autoRefreshInFlight = false;
      if (mounted) _scheduleNextAutomaticRefresh();
    }
  }

  bool _extendedRailFor(AdaptiveLayout layout) {
    return switch (_navigationMode) {
      SettingsNavigationMode.auto => layout.useExtendedRail,
      SettingsNavigationMode.icons => false,
      SettingsNavigationMode.labels => layout.width >= 900,
    };
  }

  NavigationRailLabelType _railLabelTypeFor({
    required bool extendedRail,
    required bool? railExpandedOverride,
  }) {
    if (extendedRail || railExpandedOverride == false) {
      return NavigationRailLabelType.none;
    }
    if (railExpandedOverride == true) return NavigationRailLabelType.all;
    return switch (_navigationMode) {
      SettingsNavigationMode.auto => NavigationRailLabelType.selected,
      SettingsNavigationMode.icons => NavigationRailLabelType.none,
      SettingsNavigationMode.labels => NavigationRailLabelType.all,
    };
  }
}

class _DrawerHeader extends StatelessWidget {
  const _DrawerHeader();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.fromLTRB(24, 22, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.insights, color: AppTheme.accent),
          SizedBox(height: 12),
          Text(
            'Portfolio Journal',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          SizedBox(height: 4),
          Text(
            'Portfolio workspace',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _RailHeader extends StatelessWidget {
  const _RailHeader({
    required this.extended,
    required this.expanded,
    required this.onToggleExpanded,
  });

  final bool extended;
  final bool expanded;
  final VoidCallback onToggleExpanded;

  @override
  Widget build(BuildContext context) {
    if (!extended) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(0, 18, 0, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.insights, color: AppTheme.accent),
            const SizedBox(height: 10),
            _RailFoldButton(expanded: expanded, onPressed: onToggleExpanded),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 6, 18),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.insights, color: AppTheme.accent),
          const SizedBox(width: 12),
          const SizedBox(
            width: 102,
            child: Text(
              'Portfolio Journal',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 4),
          _RailFoldButton(expanded: expanded, onPressed: onToggleExpanded),
        ],
      ),
    );
  }
}

class _RailFoldButton extends StatelessWidget {
  const _RailFoldButton({required this.expanded, required this.onPressed});

  final bool expanded;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: expanded ? 'Fold navigation menu' : 'Unfold navigation menu',
      icon: Icon(
        expanded
            ? Icons.keyboard_double_arrow_left
            : Icons.keyboard_double_arrow_right,
        size: 18,
      ),
      onPressed: onPressed,
    );
  }
}

class _RailIcon extends StatelessWidget {
  const _RailIcon({
    required this.icon,
    required this.tooltip,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Icon(
        icon,
        color: selected ? AppTheme.accent : null,
        semanticLabel: tooltip,
      ),
    );
  }
}

class _CompactPreviewFrame extends StatelessWidget {
  const _CompactPreviewFrame({required this.width, required this.child});

  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return ColoredBox(
          color: AppTheme.background,
          child: Center(
            child: SizedBox(
              width: width,
              height: constraints.maxHeight,
              child: MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(size: Size(width, constraints.maxHeight)),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({
    required this.compact,
    required this.compactPreview,
    required this.storageStatus,
    required this.onPressed,
  });

  final bool compact;
  final bool compactPreview;
  final RepositoryStorageStatus storageStatus;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tooltip = compactPreview
        ? 'Switch to macOS layout'
        : 'Switch to small Android layout';
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 8 : 10,
              vertical: 6,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  compactPreview
                      ? Icons.phone_android
                      : storageStatus.isReadOnlyCache
                      ? Icons.cloud_off_outlined
                      : storageStatus.isServerBacked
                      ? Icons.cloud_done_outlined
                      : Icons.storage_outlined,
                  size: 14,
                ),
                if (!compact) ...[
                  const SizedBox(width: 6),
                  Text(
                    compactPreview
                        ? 'Compact preview'
                        : storageStatus.isReadOnlyCache
                        ? 'Offline cache'
                        : storageStatus.isServerBacked
                        ? 'Server'
                        : 'Local',
                    style: const TextStyle(
                      color: AppTheme.textMuted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Destination {
  const _Destination({
    required this.label,
    required this.tooltip,
    required this.icon,
    required this.selectedIcon,
    required this.builder,
  });

  final String label;
  final String tooltip;
  final IconData icon;
  final IconData selectedIcon;
  final Widget Function() builder;
}
