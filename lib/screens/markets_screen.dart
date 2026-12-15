import 'dart:async';

import 'package:flutter/material.dart';

import '../charts/market_treemap.dart';
import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/formatters.dart';
import '../widgets/refresh_button.dart';
import 'asset_detail_screen.dart';

class MarketsScreen extends StatefulWidget {
  const MarketsScreen({
    super.key,
    required this.repository,
    required this.isSelected,
  });

  final InvestmentRepository repository;
  final bool isSelected;

  @override
  State<MarketsScreen> createState() => _MarketsScreenState();
}

class _MarketsScreenState extends State<MarketsScreen>
    with WidgetsBindingObserver {
  static const _refreshInterval = Duration(minutes: 5);
  // The server builds a market's stock list in the background on first use.
  static const _retryDelay = Duration(seconds: 15);
  static const _maximumRetries = 4;

  String _market = 'US';
  MarketMap? _map;
  Map<String, Asset> _heldAssets = const {};
  bool _refreshing = false;
  bool _routeIsCurrent = false;
  bool _appIsResumed = true;
  bool _wasVisible = false;
  bool _wasOffline = false;
  int _requestId = 0;
  Timer? _timer;
  Timer? _retryTimer;
  int _retries = 0;

  bool get _isVisible => widget.isSelected && _routeIsCurrent && _appIsResumed;

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appIsResumed = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeIsCurrent = ModalRoute.isCurrentOf(context) ?? true;
    _updateVisibility();
  }

  @override
  void didUpdateWidget(MarketsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final repositoryChanged = oldWidget.repository != widget.repository;
    if (repositoryChanged) _resetMap();
    _updateVisibility(reload: repositoryChanged);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() => _appIsResumed = state == AppLifecycleState.resumed);
    _updateVisibility();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _retryTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _resetMap() {
    _requestId++;
    _refreshing = false;
    _map = null;
    _heldAssets = const {};
    _retries = 0;
    _updateTimer();
  }

  void _updateVisibility({bool reload = false}) {
    final visible = _isVisible;
    final offline = widget.repository.storageStatus.isReadOnlyCache;
    final offlineChanged = offline != _wasOffline;
    if (offlineChanged) _resetMap();
    final shouldRefresh = visible && (!_wasVisible || offlineChanged || reload);
    _wasVisible = visible;
    _wasOffline = offline;
    _updateTimer();
    if (shouldRefresh) unawaited(_refresh());
  }

  void _updateTimer() {
    if (_isVisible && _map?.isOpen == true) {
      _timer ??= Timer.periodic(_refreshInterval, (_) => unawaited(_refresh()));
    } else {
      _timer?.cancel();
      _timer = null;
    }
    if (!_isVisible || _map != null || _retries == 0) {
      _retryTimer?.cancel();
      _retryTimer = null;
    }
  }

  void _scheduleRetry() {
    if (!_isVisible ||
        _map != null ||
        _retries >= _maximumRetries ||
        widget.repository.storageStatus.isReadOnlyCache) {
      return;
    }
    _retries++;
    _retryTimer?.cancel();
    _retryTimer = Timer(_retryDelay, () => unawaited(_refresh()));
  }

  Future<void> _refresh() async {
    if (!_isVisible || _refreshing) return;
    _retryTimer?.cancel();
    final requestId = ++_requestId;
    setState(() => _refreshing = true);
    final repository = widget.repository;
    final market = _market;
    final (map, holdings) = await (
      repository.fetchMarketMap(market),
      _loadHoldings(repository, market),
    ).wait;
    if (!mounted || requestId != _requestId) return;
    setState(() {
      _map = map;
      _heldAssets = holdings;
      _refreshing = false;
    });
    _updateTimer();
    _scheduleRetry();
  }

  Future<Map<String, Asset>> _loadHoldings(
    InvestmentRepository repository,
    String market,
  ) async {
    try {
      final snapshot = await repository.getSnapshot();
      return {
        for (final holding in snapshot.holdings)
          if (holding.quantity > 0 &&
              holding.asset.market.toUpperCase() == market)
            _tickerKey(holding.asset.ticker, market): holding.asset,
      };
    } catch (_) {
      // Quotes remain viewable when the portfolio cannot be loaded.
      return const {};
    }
  }

  // Listed US share classes use a dot while Yahoo symbols can use a dash.
  String _tickerKey(String ticker, String market) {
    final upper = ticker.toUpperCase();
    return market == 'US' ? upper.replaceAll('-', '.') : upper;
  }

  void _selectMarket(Set<String> selection) {
    final market = selection.single;
    if (market == _market) return;
    setState(() {
      _market = market;
      _resetMap();
    });
    unawaited(_refresh());
  }

  String _formatAsOf(BuildContext context, DateTime asOf) {
    final local = asOf.toLocal();
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return 'As of ${formatDate(local)} $time';
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = AdaptiveLayout.of(context, width: constraints.maxWidth);
        final map = _map;

        return SingleChildScrollView(
          padding: layout.screenPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 'US', label: Text('US')),
                      ButtonSegment(value: 'KR', label: Text('KR')),
                    ],
                    selected: {_market},
                    onSelectionChanged: _selectMarket,
                  ),
                  const Spacer(),
                  RefreshButton(
                    isRefreshing: _refreshing,
                    onRefresh: _refresh,
                    tooltip: 'Refresh market data',
                    refreshingTooltip: 'Refreshing market data',
                  ),
                ],
              ),
              SizedBox(height: layout.sectionGap),
              if (map != null) ...[
                Text(
                  _formatAsOf(context, map.asOf),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: AppTheme.space8),
                TooltipVisibility(
                  visible: _isVisible,
                  child: MarketTreemap(
                    key: ValueKey(map.market),
                    map: map,
                    aspectRatio: layout.isCompact ? 4 / 5 : 16 / 9,
                    isHeld: (tile) => _heldAssets.containsKey(
                      _tickerKey(tile.ticker, map.market),
                    ),
                    onOpenAsset: (tile) {
                      final asset =
                          _heldAssets[_tickerKey(tile.ticker, map.market)];
                      if (asset == null) return;
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (context) => AssetDetailScreen(
                            repository: widget.repository,
                            asset: asset,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ] else if (!_refreshing)
                Center(
                  child: Column(
                    children: [
                      const Text('Market data unavailable'),
                      const SizedBox(height: AppTheme.space8),
                      OutlinedButton(
                        onPressed: _refresh,
                        child: const Text('Retry'),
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
