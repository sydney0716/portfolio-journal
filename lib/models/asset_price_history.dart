import 'asset.dart';
import 'portfolio_snapshot.dart';

enum MarketHistoryRange {
  oneMonth('1M'),
  threeMonths('3M'),
  sixMonths('6M'),
  oneYear('1Y'),
  threeYears('3Y'),
  fiveYears('5Y'),
  all('ALL');

  const MarketHistoryRange(this.label);

  final String label;

  String get buttonLabel => this == all ? 'All' : label;

  /// The zoom presets offered on price charts.
  static const chartPresets = [sixMonths, oneYear, threeYears, fiveYears, all];

  static MarketHistoryRange fromLabel(String label) {
    final normalized = label.toUpperCase();
    for (final range in MarketHistoryRange.values) {
      if (range.label == normalized) return range;
    }
    throw FormatException('Unsupported market history range: $label.');
  }
}

enum MarketHistoryInterval {
  oneDay('1d');

  const MarketHistoryInterval(this.label);

  final String label;

  static MarketHistoryInterval fromLabel(String label) {
    for (final interval in MarketHistoryInterval.values) {
      if (interval.label == label) return interval;
    }
    throw FormatException('Unsupported market history interval: $label.');
  }
}

class AssetPriceCandle {
  const AssetPriceCandle({
    required this.time,
    required this.open,
    required this.high,
    required this.low,
    required this.close,
    this.volume,
  });

  final DateTime time;
  final double open;
  final double high;
  final double low;
  final double close;
  final double? volume;
}

class AssetPriceHistory {
  const AssetPriceHistory({
    required this.asset,
    required this.range,
    required this.interval,
    required this.currency,
    required this.candles,
    required this.freshness,
    this.provider,
    this.providerSymbol,
    this.adjusted = false,
    this.asOf,
    this.failedSymbols = const [],
  });

  factory AssetPriceHistory.unavailable({
    required Asset asset,
    required MarketHistoryRange range,
    String? message,
    String? source,
  }) {
    return AssetPriceHistory(
      asset: asset,
      range: range,
      interval: MarketHistoryInterval.oneDay,
      currency: asset.currency,
      candles: const [],
      provider: source,
      freshness: DataFreshness(
        source: source,
        status: DataFreshnessStatus.unavailable,
        message: message ?? 'Price history is unavailable for this asset.',
        skippedCount: 1,
      ),
    );
  }

  final Asset asset;
  final MarketHistoryRange range;
  final MarketHistoryInterval interval;
  final String currency;
  final List<AssetPriceCandle> candles;
  final DataFreshness freshness;
  final String? provider;
  final String? providerSymbol;
  final bool adjusted;
  final DateTime? asOf;
  final List<String> failedSymbols;

  bool get hasCandles => candles.isNotEmpty;
}
