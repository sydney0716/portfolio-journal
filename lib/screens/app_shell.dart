import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../models/display_preferences.dart';
import '../services/display_preferences_store.dart';
import '../services/price_history_session.dart';
import '../repositories/investment_repository.dart';
import '../services/broker_import.dart';
import '../services/portfolio_server_client.dart';
import '../services/market_refresh_preferences_store.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../widgets/asset_picker.dart';
import '../widgets/refresh_button.dart';
import 'asset_detail_screen.dart';
import 'dashboard_screen.dart';
import 'indicator_detail_screen.dart';
import 'journal_screen.dart';
import 'markets_screen.dart';
import 'portfolio_screen.dart';
import 'settings_screen.dart';
import 'transactions_screen.dart';

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.repository,
    required this.refreshPreferencesStore,
    required this.initialRefreshPreferences,
    this.initialDisplayPreferences = const DisplayPreferences(),
    this.displayPreferencesStore,
  });

  final InvestmentRepository repository;
  final MarketRefreshPreferencesStore refreshPreferencesStore;
  final MarketRefreshPreferences initialRefreshPreferences;
  final DisplayPreferences initialDisplayPreferences;
  final DisplayPreferencesStore? displayPreferencesStore;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  static const _settingsLabel = 'Settings';
  static const _brokerSyncInterval = Duration(hours: 1);
  static const _dashboardIndex = 0;
  static const _portfolioIndex = 1;
  static const _transactionsIndex = 2;
  static const _journalIndex = 3;
  static const _marketsIndex = 4;
  static const _settingsIndex = 5;

  var _selectedIndex = _dashboardIndex;
  var _showStatusChip = true;
  var _twoLineCompactHoldings = true;
  var _holdingsCurrencyMode = HoldingsCurrencyMode.native;
  late MarketRefreshPreferences _refreshPreferences;
  Timer? _autoRefreshTimer;
  bool _autoRefreshInFlight = false;
  bool _manualRefreshInFlight = false;
  bool _appIsResumed = true;
  Timer? _brokerSyncTimer;
  bool _brokerSyncInFlight = false;
  String? _brokerSyncIssue;
  Future<bool>? _reconnection;
  var _marketDataRevision = 0;
  static const _sidebarWidth = 200.0;
  static const _sidebarDividerWidth = 1.0;
  final _contentNavigator = GlobalKey<NavigatorState>();
  late final _chartRoutes = _ChartRouteObserver(() => setState(() {}));
  final _sectionScaffold = GlobalKey<ScaffoldState>();
  final _dashboardKey = GlobalKey<DashboardScreenState>();
  final _transactionsKey = GlobalKey<TransactionsScreenState>();
  final _settingsKey = GlobalKey<SettingsScreenState>();

  late final _menus = [
    PlatformMenu(
      label: 'Portfolio Journal',
      menus: [
        const PlatformProvidedMenuItem(
          type: PlatformProvidedMenuItemType.about,
        ),
        PlatformMenuItem(
          label: 'Settings…',
          shortcut: const SingleActivator(LogicalKeyboardKey.comma, meta: true),
          onSelected: () => _selectDestination(_settingsIndex),
        ),
        const PlatformProvidedMenuItem(
          type: PlatformProvidedMenuItemType.servicesSubmenu,
        ),
        const PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.hide),
        const PlatformProvidedMenuItem(
          type: PlatformProvidedMenuItemType.hideOtherApplications,
        ),
        const PlatformProvidedMenuItem(
          type: PlatformProvidedMenuItemType.showAllApplications,
        ),
        const PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.quit),
      ],
    ),
    PlatformMenu(
      label: 'File',
      menus: [
        PlatformMenuItem(
          label: 'New Transaction',
          shortcut: const SingleActivator(LogicalKeyboardKey.keyN, meta: true),
          onSelected: _newTransaction,
        ),
      ],
    ),
    PlatformMenu(
      label: 'View',
      menus: [
        PlatformMenuItem(
          label: 'Dashboard',
          shortcut: const SingleActivator(
            LogicalKeyboardKey.digit1,
            meta: true,
          ),
          onSelected: () => _selectDestination(_dashboardIndex),
        ),
        PlatformMenuItem(
          label: 'Portfolio',
          shortcut: const SingleActivator(
            LogicalKeyboardKey.digit2,
            meta: true,
          ),
          onSelected: () => _selectDestination(_portfolioIndex),
        ),
        PlatformMenuItem(
          label: 'Transactions',
          shortcut: const SingleActivator(
            LogicalKeyboardKey.digit3,
            meta: true,
          ),
          onSelected: () => _selectDestination(_transactionsIndex),
        ),
        PlatformMenuItem(
          label: 'Journal',
          shortcut: const SingleActivator(
            LogicalKeyboardKey.digit4,
            meta: true,
          ),
          onSelected: () => _selectDestination(_journalIndex),
        ),
        PlatformMenuItem(
          label: 'Markets',
          shortcut: const SingleActivator(
            LogicalKeyboardKey.digit5,
            meta: true,
          ),
          onSelected: () => _selectDestination(_marketsIndex),
        ),
        PlatformMenuItem(
          label: 'Refresh Prices',
          shortcut: const SingleActivator(LogicalKeyboardKey.keyR, meta: true),
          onSelected: _refreshPrices,
        ),
      ],
    ),
    const PlatformMenu(
      label: 'Window',
      menus: [
        PlatformProvidedMenuItem(
          type: PlatformProvidedMenuItemType.minimizeWindow,
        ),
        PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.zoomWindow),
      ],
    ),
  ];

  late final List<_Destination> _destinations = [
    _Destination(
      label: 'Dashboard',
      builder: (_) => DashboardScreen(
        key: _dashboardKey,
        dataRevision: _marketDataRevision,
        repository: widget.repository,
        onRefreshAttempted: _recordManualRefreshAttempt,
        holdingsCurrencyMode: _holdingsCurrencyMode,
      ),
    ),
    _Destination(
      label: 'Portfolio',
      builder: (isCompact) => PortfolioScreen(
        dataRevision: _marketDataRevision,
        repository: widget.repository,
        twoLineCompactRows: _twoLineCompactHoldings,
        holdingsCurrencyMode: _holdingsCurrencyMode,
        onHoldingsCurrencyChanged: _setHoldingsCurrencyMode,
        showCurrencyToggle: isCompact,
      ),
    ),
    _Destination(
      label: 'Transactions',
      builder: (_) => TransactionsScreen(
        key: _transactionsKey,
        brokerSyncIssue: _brokerSyncIssue,
        repository: widget.repository,
        dataRevision: _marketDataRevision,
        showAddButton: false,
        onLedgerChanged: () => setState(() => _marketDataRevision += 1),
      ),
    ),
    _Destination(
      label: 'Journal',
      builder: (_) => JournalScreen(
        repository: widget.repository,
        dataRevision: _marketDataRevision,
        onLedgerChanged: () => setState(() => _marketDataRevision += 1),
      ),
    ),
    _Destination(
      label: 'Markets',
      builder: (_) => MarketsScreen(
        repository: widget.repository,
        isSelected: _selectedIndex == _marketsIndex,
      ),
    ),
    _Destination(
      label: _settingsLabel,
      builder: (_) => SettingsScreen(
        key: _settingsKey,
        repository: widget.repository,
        showStatusChip: _showStatusChip,
        onShowStatusChipChanged: (value) {
          setState(() => _showStatusChip = value);
          _saveDisplayPreferences();
        },
        twoLineCompactHoldings: _twoLineCompactHoldings,
        onTwoLineCompactHoldingsChanged: (value) {
          setState(() => _twoLineCompactHoldings = value);
          _saveDisplayPreferences();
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
    PriceHistorySession.of(widget.repository)
      ..range.value = widget.initialDisplayPreferences.historyRange
      ..expandedAssetChart.value =
          widget.initialDisplayPreferences.expandedAssetChart
      ..indicators.value = widget.initialDisplayPreferences.indicators
      ..onPreferencesChanged = _saveDisplayPreferences;
    _showStatusChip = widget.initialDisplayPreferences.showStatusChip;
    _twoLineCompactHoldings =
        widget.initialDisplayPreferences.twoLineCompactHoldings;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scheduleNextAutomaticRefresh();
      unawaited(_syncBrokersIfDue());
    });
  }

  @override
  void dispose() {
    PriceHistorySession.of(widget.repository).onPreferencesChanged = null;
    _autoRefreshTimer?.cancel();
    _brokerSyncTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appIsResumed = state == AppLifecycleState.resumed;
    if (_appIsResumed) {
      if (_isOffline) {
        unawaited(_reconnect());
      } else {
        unawaited(_syncBrokersIfDue());
      }
      _scheduleNextAutomaticRefresh();
    } else {
      _autoRefreshTimer?.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _destinations[_selectedIndex];
    final shell = LayoutBuilder(
      builder: (context, constraints) {
        final layout = AdaptiveLayout.of(context, width: constraints.maxWidth);
        final showSidebar = !layout.isCompact && !_chartRoutes.hasChartRoute;
        final sectionWidth =
            constraints.maxWidth -
            (layout.isCompact ? 0 : _sidebarWidth + _sidebarDividerWidth);
        final navigation = [
          const _NavigationHeader(),
          for (final (index, destination) in _destinations.indexed)
            _NavigationItem(
              key: Key('nav-${destination.label.toLowerCase()}'),
              label: destination.label,
              selected: index == _selectedIndex,
              onPressed: () {
                if (layout.isCompact) {
                  _sectionScaffold.currentState?.closeDrawer();
                }
                _selectDestination(index);
              },
            ),
        ];
        final section = Scaffold(
          key: _sectionScaffold,
          appBar: AppBar(
            toolbarHeight: layout.appBarHeight,
            titleSpacing: layout.isCompact ? null : layout.screenPadding.left,
            title: Text(selected.label, overflow: TextOverflow.ellipsis),
            actions: _topBarActions(layout),
          ),
          drawer: layout.isCompact
              ? NavigationDrawer(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(AppTheme.space8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: navigation,
                      ),
                    ),
                  ],
                )
              : null,
          body: SafeArea(
            top: false,
            child: IndexedStack(
              index: _selectedIndex,
              children: [
                for (final destination in _destinations)
                  destination.builder(layout.isCompact),
              ],
            ),
          ),
        );

        final content = NavigatorPopHandler<void>(
          onPopWithResult: (_) => _contentNavigator.currentState?.maybePop(),
          child: Navigator(
            key: _contentNavigator,
            observers: [_chartRoutes],
            pages: [
              MaterialPage<void>(
                // Keep the covered section at its normal width so its scroll
                // extent is stable while a detail page uses the full window.
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(width: sectionWidth, child: section),
                ),
              ),
            ],
            onDidRemovePage: (_) {},
          ),
        );

        return Scaffold(
          body: Row(
            children: [
              if (showSidebar) ...[
                SizedBox(
                  width: _sidebarWidth,
                  child: ColoredBox(
                    color: AppTheme.background,
                    child: SafeArea(
                      right: false,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: ListView(
                              padding: const EdgeInsets.all(AppTheme.space8),
                              children: navigation,
                            ),
                          ),
                          if (_showStatusChip && _isOffline)
                            Padding(
                              padding: const EdgeInsets.all(AppTheme.space8),
                              child: _ModeChip(onPressed: _retryConnection),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const VerticalDivider(
                  width: _sidebarDividerWidth,
                  thickness: _sidebarDividerWidth,
                  color: AppTheme.border,
                ),
              ],
              Expanded(key: const ValueKey('shell-content'), child: content),
            ],
          ),
        );
      },
    );
    if (defaultTargetPlatform != TargetPlatform.macOS) return shell;
    return PlatformMenuBar(menus: _menus, child: shell);
  }

  void _selectDestination(int index) {
    _contentNavigator.currentState?.popUntil((route) => route.isFirst);
    setState(() => _selectedIndex = index);
  }

  List<Widget> _topBarActions(AdaptiveLayout layout) {
    final addTransaction = _isOffline ? null : _showAddDialog;
    return [
      IconButton(
        tooltip: 'Search assets',
        onPressed: _searchAssets,
        icon: const Icon(Icons.search),
      ),
      if (!layout.isCompact)
        HoldingsCurrencyToggle(
          value: _holdingsCurrencyMode,
          onChanged: _setHoldingsCurrencyMode,
        ),
      RefreshButton(
        isRefreshing: _manualRefreshInFlight,
        onRefresh: _refreshPrices,
        tooltip: 'Refresh latest prices',
        refreshingTooltip: 'Refreshing latest prices',
      ),
      if (layout.isCompact)
        IconButton(
          tooltip: 'Add transaction',
          onPressed: addTransaction,
          icon: const Icon(Icons.add),
        )
      else ...[
        const SizedBox(width: AppTheme.space8),
        FilledButton(onPressed: addTransaction, child: const Text('Add')),
      ],
      if (layout.isCompact && _showStatusChip && _isOffline)
        _ModeChip(onPressed: _retryConnection),
      SizedBox(
        width: layout.isCompact ? AppTheme.space16 : layout.screenPadding.right,
      ),
    ];
  }

  void _setHoldingsCurrencyMode(HoldingsCurrencyMode mode) {
    setState(() => _holdingsCurrencyMode = mode);
  }

  Future<void> _searchAssets() async {
    final repository = widget.repository;
    final asset = await AssetPicker.show(context, repository);
    if (!mounted || asset == null) return;
    await _contentNavigator.currentState!.push(
      AssetDetailScreen.route(repository: repository, asset: asset),
    );
    if (mounted) setState(() => _marketDataRevision += 1);
  }

  void _newTransaction() {
    _selectDestination(_transactionsIndex);
    _showAddDialog();
  }

  void _showAddDialog() {
    unawaited(_transactionsKey.currentState?.showAddDialog());
  }

  Future<void> _refreshPrices() async {
    if (_manualRefreshInFlight) return;
    final wasOffline = _isOffline;
    if (!wasOffline &&
        (_autoRefreshInFlight ||
            (_settingsKey.currentState?.isRefreshing ?? false))) {
      return;
    }
    setState(() => _manualRefreshInFlight = true);
    try {
      if (wasOffline && !await _retryConnection()) return;
      if (mounted) {
        await _dashboardKey.currentState?.refreshPrices(
          marketDataOnly: wasOffline,
        );
      }
    } finally {
      if (mounted) setState(() => _manualRefreshInFlight = false);
    }
  }

  bool get _isOffline => widget.repository.storageStatus.isReadOnlyCache;

  Future<bool> _reconnect() async {
    if (_reconnection case final pending?) return pending;
    if (!_isOffline) return true;
    final pending = _tryReconnect();
    _reconnection = pending;
    try {
      return await pending;
    } finally {
      _reconnection = null;
    }
  }

  Future<bool> _tryReconnect() async {
    try {
      if (!await widget.repository.reconnect()) return false;
      if (mounted) {
        setState(() => _marketDataRevision += 1);
        unawaited(_syncBrokersIfDue());
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _retryConnection() async {
    final connected = await _reconnect();
    if (!connected && mounted) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.removeCurrentSnackBar();
      final layout = AdaptiveLayout.of(
        context,
        width: MediaQuery.sizeOf(context).width,
      );
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          width: layout.isCompact ? null : 400,
          content: const Text('Server not reachable.'),
        ),
      );
    }
    return connected;
  }

  Future<void> _syncBrokersIfDue() async {
    final status = widget.repository.storageStatus;
    if (!_appIsResumed ||
        !status.isServerBacked ||
        status.isReadOnlyCache ||
        _brokerSyncTimer != null ||
        _brokerSyncInFlight) {
      return;
    }

    _brokerSyncInFlight = true;
    _brokerSyncTimer = Timer(_brokerSyncInterval, _onBrokerSyncDue);
    try {
      final result = await widget.repository.syncBrokers();
      if (!mounted || result == null) return;
      final mismatches = result.holdingsMismatches;
      final issues = [
        ...result.unpairedExchanges,
        ...result.tradeDateIssues,
        if (mismatches.isNotEmpty) ...[
          'Holdings mismatches',
          for (final mismatch in mismatches)
            '${mismatch.ticker}: ledger ${mismatch.ledgerQuantity}, broker ${mismatch.brokerQuantity}',
        ],
      ];
      setState(() {
        _brokerSyncIssue = issues.isEmpty ? null : issues.join('\n');
        if (result.changed) _marketDataRevision += 1;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _brokerSyncIssue = switch (error) {
          BrokerImportException() => error.message,
          PortfolioServerException() => error.message,
          FormatException() => error.message,
          _ => 'Broker sync failed.',
        };
      });
    } finally {
      _brokerSyncInFlight = false;
      // A fetch can outlast the interval. Run the next due check on completion.
      if (mounted && _brokerSyncTimer == null) {
        _onBrokerSyncDue();
      }
    }
  }

  void _onBrokerSyncDue() {
    _brokerSyncTimer = null;
    if (!_appIsResumed) return;
    if (_isOffline) {
      unawaited(_reconnectForBrokerSync());
    } else {
      unawaited(_syncBrokersIfDue());
    }
  }

  Future<void> _reconnectForBrokerSync() async {
    if (!await _reconnect() && mounted && _appIsResumed) {
      _brokerSyncTimer ??= Timer(_brokerSyncInterval, _onBrokerSyncDue);
    }
  }

  void _saveDisplayPreferences() {
    final store = widget.displayPreferencesStore;
    if (store == null) return;
    final history = PriceHistorySession.of(widget.repository);
    unawaited(
      store
          .save(
            DisplayPreferences(
              expandedAssetChart: history.expandedAssetChart.value,
              indicators: history.indicators.value,
              historyRange: history.range.value,
              showStatusChip: _showStatusChip,
              twoLineCompactHoldings: _twoLineCompactHoldings,
            ),
          )
          .catchError((Object _) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Display preference could not be saved. It will apply for this session.',
                  ),
                ),
              );
            }
          }),
    );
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
    setState(() {
      _refreshPreferences = preferences;
      _marketDataRevision += 1;
    });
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
        if (!mounted) return;
        final repository = widget.repository;
        final snapshot = await repository.refreshMarketData(
          categories: categories,
        );
        PriceHistorySession.of(repository).marketDataRefreshed(snapshot);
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
}

// Track chart routes underneath the top route so their child pages inherit
// the full-width presentation.
class _ChartRouteObserver extends NavigatorObserver {
  _ChartRouteObserver(this.onChanged);

  final VoidCallback onChanged;
  final _chartRoutes = <Route<dynamic>>{};

  bool get hasChartRoute => _chartRoutes.isNotEmpty;

  void _update({Route<dynamic>? add, Route<dynamic>? remove}) {
    final wasOpen = hasChartRoute;
    _chartRoutes.remove(remove);
    if (add != null &&
        (add.settings.name == AssetDetailScreen.routeName ||
            add.settings.name == IndicatorDetailScreen.routeName)) {
      _chartRoutes.add(add);
    }
    if (wasOpen != hasChartRoute) onChanged();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _update(add: route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _update(remove: route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _update(remove: route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _update(add: newRoute, remove: oldRoute);
}

class _NavigationHeader extends StatelessWidget {
  const _NavigationHeader();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.space12,
        vertical: AppTheme.space16,
      ),
      child: Text(
        'Portfolio Journal',
        style: Theme.of(context).textTheme.titleSmall,
      ),
    );
  }
}

class _NavigationItem extends StatelessWidget {
  const _NavigationItem({
    super.key,
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    const borderRadius = BorderRadius.all(
      Radius.circular(AppTheme.radiusSmall),
    );
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: Colors.transparent,
        borderRadius: borderRadius,
        child: InkWell(
          onTap: onPressed,
          borderRadius: borderRadius,
          hoverColor: AppTheme.surfaceHover,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppTheme.space12,
              vertical: AppTheme.space16,
            ),
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: selected ? AppTheme.text : AppTheme.textMuted,
                fontWeight: selected ? FontWeight.w600 : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      key: const Key('sidebar-storage-status'),
      style: TextButton.styleFrom(
        foregroundColor: AppTheme.textMuted,
        textStyle: Theme.of(context).textTheme.labelMedium,
      ),
      onPressed: onPressed,
      child: const Text('Offline cache'),
    );
  }
}

class _Destination {
  const _Destination({required this.label, required this.builder});

  final String label;
  final Widget Function(bool isCompact) builder;
}
