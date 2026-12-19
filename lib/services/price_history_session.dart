import 'package:flutter/foundation.dart';

import '../models/asset_price_history.dart';
import '../models/chart_indicator.dart';
import '../models/portfolio_snapshot.dart';
import '../repositories/investment_repository.dart';

/// Shares staged history requests across detail routes until market data changes.
class PriceHistorySession {
  PriceHistorySession({DateTime Function()? now}) : _now = now ?? DateTime.now {
    _day = _kstDay;
  }

  static final _sessions = Expando<PriceHistorySession>();

  static PriceHistorySession of(InvestmentRepository repository) =>
      _sessions[repository] ??= PriceHistorySession();

  final range = ValueNotifier(MarketHistoryRange.sixMonths);
  final expandedAssetChart = ValueNotifier(false);
  final revision = ValueNotifier(0);
  final indicators = ValueNotifier<List<ChartIndicator>>(
    ChartIndicator.defaults,
  );
  void Function()? onPreferencesChanged;

  void toggleAssetChart() {
    expandedAssetChart.value = !expandedAssetChart.value;
    onPreferencesChanged?.call();
  }

  void setIndicators(List<ChartIndicator> next) {
    indicators.value = List.unmodifiable(next.take(ChartIndicator.maxCount));
    onPreferencesChanged?.call();
  }

  final DateTime Function() _now;
  late DateTime _day;
  final _histories =
      <(bool, String, MarketHistoryRange), Future<AssetPriceHistory>>{};

  final _fullHistories = <(bool, String), AssetPriceHistory>{};

  AssetPriceHistory? fullHistory(String ticker, bool indicator) =>
      _fullHistories[(indicator, ticker.toUpperCase())];

  DateTime get _kstNow => _now().toUtc().add(const Duration(hours: 9));
  DateTime get _kstDay {
    final now = _kstNow;
    return DateTime.utc(now.year, now.month, now.day);
  }

  Duration get untilNextDay =>
      _kstDay.add(const Duration(days: 1)).difference(_kstNow);

  void checkDay() {
    final today = _kstDay;
    if (today == _day) return;
    _day = today;
    _invalidate();
  }

  void marketDataRefreshed(PortfolioSnapshot snapshot) {
    final status = snapshot.refreshOutcome?.status;
    if (status == null ||
        status == DataFreshnessStatus.fresh ||
        status == DataFreshnessStatus.partial) {
      _day = _kstDay;
      _invalidate();
    }
  }

  void _invalidate() {
    _histories.clear();
    _fullHistories.clear();
    revision.value++;
  }

  void select(MarketHistoryRange next) {
    if (next == range.value) return;
    range.value = next;
    onPreferencesChanged?.call();
  }

  Future<AssetPriceHistory> load(
    String ticker,
    bool indicator,
    MarketHistoryRange range,
    Future<AssetPriceHistory> Function(MarketHistoryRange) fetch,
  ) {
    final key = (indicator, ticker.toUpperCase(), range);
    return _histories.putIfAbsent(key, () {
      late final Future<AssetPriceHistory> request;
      void evict() {
        if (identical(_histories[key], request)) _histories.remove(key);
      }

      request = Future.sync(() => fetch(range)).then(
        (history) {
          if (!isUsable(history)) {
            evict();
          } else if (range == MarketHistoryRange.all &&
              identical(_histories[key], request)) {
            _fullHistories[(indicator, ticker.toUpperCase())] = history;
          }
          return history;
        },
        onError: (Object error, StackTrace stack) {
          evict();
          Error.throwWithStackTrace(error, stack);
        },
      );
      return request;
    });
  }

  static bool isUsable(AssetPriceHistory history) =>
      history.hasCandles &&
      history.freshness.status != DataFreshnessStatus.unavailable &&
      history.freshness.status != DataFreshnessStatus.failed;
}
