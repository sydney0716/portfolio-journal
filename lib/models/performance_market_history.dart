enum PerformanceBenchmark {
  sp500('SPY', 'S&P 500'),
  nasdaq('ONEQ', 'NASDAQ'),
  bonds('AGG', 'US bonds');

  const PerformanceBenchmark(this.ticker, this.label);

  final String ticker;
  final String label;
}

/// Dates are exchange session labels, represented as midnight UTC.
typedef DailyClose = ({DateTime date, double close});

class PerformanceMarketHistory {
  const PerformanceMarketHistory({
    required this.closes,
    required this.usdKrw,
    required this.benchmarks,
  });

  final Map<String, List<DailyClose>> closes;
  final List<DailyClose> usdKrw;
  final Map<PerformanceBenchmark, List<DailyClose>> benchmarks;
}
