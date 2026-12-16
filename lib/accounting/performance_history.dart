import '../models/models.dart';
import '../models/performance_market_history.dart';

const _day = Duration(days: 1);
const _kstOffset = Duration(hours: 9);

DateTime koreanDay(DateTime instant) => _date(instant.toUtc().add(_kstOffset));

DateTime nextKoreanMidnight(DateTime instant) =>
    koreanDay(instant).add(_day).subtract(_kstOffset);

DateTime _date(DateTime label) =>
    DateTime.utc(label.year, label.month, label.day);

typedef PerformanceChange = ({double amount, double rate});

class PerformanceDay {
  const PerformanceDay({
    required this.date,
    required this.value,
    required this.netDeposits,
    required this.factor,
    required this.benchmarkValues,
  });

  final DateTime date;
  final double value;
  final double netDeposits;
  final double factor;
  final Map<PerformanceBenchmark, double> benchmarkValues;
}

class PerformanceHistory {
  const PerformanceHistory._({
    required this.days,
    required this.today,
    required this.thisMonth,
    required this.totalRate,
  });

  final List<PerformanceDay> days;
  final PerformanceChange today;
  final PerformanceChange thisMonth;
  final double totalRate;

  static PerformanceHistory calculate({
    required Iterable<TransactionRecord> transactions,
    required Map<String, double> openingCash,
    required PortfolioSnapshot live,
    required PerformanceMarketHistory market,
    required DateTime today,
  }) {
    final byDay = <DateTime, List<TransactionRecord>>{};
    for (final tx in transactions) {
      final day = koreanDay(tx.date);
      if (!day.isAfter(today)) (byDay[day] ??= []).add(tx);
    }
    // Opening cash predates the first transaction. Include the prior month's
    // closing valuation if the ledger begins during the current month.
    final first = byDay.keys.fold(today, (a, b) => a.isBefore(b) ? a : b);
    final monthStart = DateTime.utc(today.year, today.month);
    final baseline = first.isAfter(monthStart)
        ? monthStart.subtract(_day)
        : first.subtract(_day);

    final fx = _CloseCursor(market.usdKrw);
    final closes = {
      for (final entry in market.closes.entries)
        entry.key: _CloseCursor(entry.value),
    };
    final benchmarks = {
      for (final entry in market.benchmarks.entries)
        entry.key: _CloseCursor(entry.value),
    };
    final days = <PerformanceDay>[];
    var holdings = const <Holding>[];
    var cash = openingCash;
    final tradePrices = <String, double>{};
    var previousValue = 0.0;
    var monthValue = 0.0;
    var monthDeposits = 0.0;
    var monthFactor = 1.0;
    var totalFactor = 1.0;
    var todayAmount = 0.0;
    for (var day = baseline; !day.isAfter(today); day = day.add(_day)) {
      final isToday = day == today;
      final historicalFx = fx.through(day);
      double krw(double value, String currency) {
        if (value == 0 || currency.toUpperCase() != 'USD') return value;
        final rate = isToday ? live.exchangeRates['USD'] : historicalFx;
        if (rate == null) {
          throw const FormatException('USD/KRW history is unavailable.');
        }
        return value * rate;
      }

      double price(Asset asset) {
        final cutoff =
            asset.market.trim().toUpperCase() == 'US' && !asset.isKoreanListing
            ? day.subtract(_day)
            : day;
        return closes[asset.ticker]?.through(cutoff) ??
            tradePrices[asset.ticker] ??
            (throw const FormatException('No close or ledger trade price.'));
      }

      final trades = byDay[day] ?? const [];
      if (trades.isNotEmpty) {
        // Lots can be consolidated between days here. Cost basis and realized
        // gains aren't used for valuation. Canonical replay still applies cash,
        // quantities, fees, and currency exchanges at ledger precision.
        final projection = PortfolioAccounting.project(
          openingHoldings: holdings,
          openingCashBalances: cash,
          transactions: trades,
          exchangeRates: live.exchangeRates,
        );
        holdings = projection.holdings;
        cash = projection.cashBalances;
        for (final tx in PortfolioAccounting.inReplayOrder(trades)) {
          if ((tx.type == TransactionType.buy ||
                  tx.type == TransactionType.sell) &&
              tx.price > 0) {
            tradePrices[tx.asset.ticker] = tx.price;
          }
        }
      }

      final deposits = trades.fold(0.0, (sum, tx) {
        final amount = switch (tx.type) {
          TransactionType.deposit ||
          TransactionType.withdrawal => tx.cashImpact,
          TransactionType.buy when tx.price == 0 && tx.memo == 'Transfer in' =>
            tx.quantity *
                (isToday
                    ? live.holdings
                              .where(
                                (holding) =>
                                    holding.asset.ticker == tx.asset.ticker,
                              )
                              .firstOrNull
                              ?.latestPrice ??
                          price(tx.asset)
                    : price(tx.asset)),
          _ => 0.0,
        };
        return sum + krw(amount, tx.asset.currency);
      });
      final value = isToday
          ? live.totalValue
          : cash.entries.fold(0.0, (sum, e) => sum + krw(e.value, e.key)) +
                holdings.fold(
                  0.0,
                  (sum, h) =>
                      sum + krw(h.quantity * price(h.asset), h.asset.currency),
                );
      final startingMoney = previousValue + deposits;
      final factor = startingMoney > 0 ? value / startingMoney : 1.0;
      if (!value.isFinite || !factor.isFinite || !startingMoney.isFinite) {
        throw const FormatException('Historical valuation is out of range.');
      }

      if (day.isBefore(monthStart)) {
        monthValue = value;
      } else {
        monthDeposits += deposits;
        monthFactor *= factor;
      }
      if (!day.isBefore(first)) {
        totalFactor *= factor;
        final benchmarkValues = <PerformanceBenchmark, double>{};
        for (final entry in benchmarks.entries) {
          final close = entry.value.through(day.subtract(_day));
          if (close != null && historicalFx != null) {
            benchmarkValues[entry.key] = close * historicalFx;
          }
        }
        days.add(
          PerformanceDay(
            date: day,
            value: value,
            netDeposits: deposits,
            factor: factor,
            benchmarkValues: Map.unmodifiable(benchmarkValues),
          ),
        );
      }
      if (isToday) todayAmount = value - startingMoney;
      previousValue = value;
    }

    if (!totalFactor.isFinite ||
        !monthFactor.isFinite ||
        !(days.last.value - monthValue - monthDeposits).isFinite) {
      throw const FormatException('Historical return is out of range.');
    }
    return PerformanceHistory._(
      days: List.unmodifiable(days),
      today: (amount: todayAmount, rate: days.last.factor - 1),
      thisMonth: (
        amount: days.last.value - monthValue - monthDeposits,
        rate: monthFactor - 1,
      ),
      totalRate: totalFactor - 1,
    );
  }
}

class _CloseCursor {
  _CloseCursor(List<DailyClose> closes)
    : _closes = closes.toList()..sort((a, b) => a.date.compareTo(b.date));

  final List<DailyClose> _closes;
  int _index = 0;
  double? _close;

  double? through(DateTime day) {
    while (_index < _closes.length &&
        !_date(_closes[_index].date).isAfter(day)) {
      _close = _closes[_index++].close;
    }
    return _close;
  }
}
