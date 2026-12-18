import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/asset.dart';
import '../models/asset_price_history.dart';
import '../models/market_indicator.dart';
import '../models/market_map.dart';
import '../models/portfolio_snapshot.dart';
import '../models/performance_market_history.dart';
import 'portfolio_server_client.dart';

abstract class MarketDataService {
  const MarketDataService();
  void close() {}

  Future<MarketMap?> fetchMarketMap(String market) async => null;

  Future<List<Asset>> searchAssets(String query) async => const [];

  Future<PerformanceMarketHistory> fetchPerformanceMarketHistory(
    List<Asset> assets, {
    required DateTime start,
  }) async =>
      throw const MarketDataException('Performance history is unavailable.');

  Future<MarketDataSnapshot> fetchSnapshot(
    Iterable<Asset> assets, {
    bool includeExchangeRates = true,
    bool includeIndices = false,
  });

  Future<AssetPriceHistory> fetchHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  });

  Future<AssetPriceHistory> fetchIndicatorHistory(
    MarketIndicator indicator, {
    required MarketHistoryRange range,
  }) async => AssetPriceHistory.unavailable(
    asset: indicator.historyAsset,
    range: range,
    source: 'local-cache',
  );
}

class MarketDataSnapshot {
  const MarketDataSnapshot({
    required this.quotes,
    required this.exchangeRates,
    this.marketIndicators = const [],
    this.source = 'local-cache',
    this.providerFailures = const [],
    this.exchangeRatesFreshness = const DataFreshness(
      status: DataFreshnessStatus.unavailable,
      message: 'Exchange-rate freshness is unavailable.',
    ),
  });

  final Map<String, MarketQuote> quotes;
  final Map<String, double> exchangeRates;
  final List<MarketIndicator> marketIndicators;
  final String source;
  final List<String> providerFailures;
  final DataFreshness exchangeRatesFreshness;
}

class MarketQuote {
  const MarketQuote({
    required this.symbol,
    required this.price,
    this.currency = 'USD',
    this.dayChangePercent,
    this.marketTime,
  });

  final String symbol;
  final double price;
  final String currency;
  final double? dayChangePercent;
  final DateTime? marketTime;

  factory MarketQuote.fromUpbitJson(Map<String, dynamic> json) {
    final market = json['market'] as String?;
    final price = _nullableDouble(json['trade_price']);
    if (market == null ||
        market.isEmpty ||
        price == null ||
        !price.isFinite ||
        price <= 0) {
      throw const FormatException('Upbit ticker is missing market or price');
    }

    return MarketQuote(
      symbol: market.toUpperCase(),
      price: price,
      currency: market.split('-').first.toUpperCase(),
      dayChangePercent: _nullableDouble(json['signed_change_rate']),
      marketTime: _epochMilliseconds(json['timestamp']),
    );
  }
}

class CompositeMarketDataService extends MarketDataService {
  CompositeMarketDataService({
    UpbitMarketDataService? upbit,
    this.securitiesAndFx,
  }) : _upbit = upbit ?? UpbitMarketDataService();

  final UpbitMarketDataService _upbit;
  final MarketDataService? securitiesAndFx;

  @override
  Future<MarketMap?> fetchMarketMap(String market) =>
      securitiesAndFx?.fetchMarketMap(market) ?? super.fetchMarketMap(market);

  @override
  Future<List<Asset>> searchAssets(String query) =>
      securitiesAndFx?.searchAssets(query) ?? super.searchAssets(query);

  @override
  Future<PerformanceMarketHistory> fetchPerformanceMarketHistory(
    List<Asset> assets, {
    required DateTime start,
  }) =>
      securitiesAndFx?.fetchPerformanceMarketHistory(assets, start: start) ??
      super.fetchPerformanceMarketHistory(assets, start: start);

  @override
  Future<MarketDataSnapshot> fetchSnapshot(
    Iterable<Asset> assets, {
    bool includeExchangeRates = true,
    bool includeIndices = false,
  }) async {
    final assetList = assets.toList();
    final cryptoAssets = assetList
        .where((asset) => asset.type == AssetType.crypto)
        .toList();
    final securityAssets = assetList
        .where((asset) => asset.type != AssetType.crypto)
        .toList();

    final server = securitiesAndFx;
    final shouldFetchServer =
        server != null &&
        (securityAssets.isNotEmpty || includeExchangeRates || includeIndices);
    // Attach error handlers immediately; a fast failure must not become an
    // unhandled asynchronous error while the other provider is still pending.
    final outcomes = await Future.wait([
      _providerOutcome(
        () => _upbit.fetchSnapshot(cryptoAssets, includeExchangeRates: false),
      ),
      if (shouldFetchServer)
        _providerOutcome(
          () => server.fetchSnapshot(
            securityAssets,
            includeExchangeRates: includeExchangeRates,
            includeIndices: includeIndices,
          ),
        ),
    ]);
    final cryptoSnapshot =
        outcomes.first.snapshot ??
        const MarketDataSnapshot(
          quotes: {},
          exchangeRates: {},
          source: 'upbit',
        );
    final serverSnapshot = outcomes.length > 1 ? outcomes[1].snapshot : null;
    final failures = [
      for (final outcome in outcomes)
        if (outcome.error != null) outcome.error!,
    ];

    final quotes = <String, MarketQuote>{
      ...cryptoSnapshot.quotes,
      ...?serverSnapshot?.quotes,
    };
    for (final asset in cryptoAssets) {
      final market = upbitMarketForSymbol(asset.ticker);
      final quote = quotes[market];
      if (quote != null) quotes[asset.ticker.toUpperCase()] = quote;
    }

    if (serverSnapshot != null) {
      return MarketDataSnapshot(
        quotes: quotes,
        providerFailures: failures,
        exchangeRates: serverSnapshot.exchangeRates,
        marketIndicators: serverSnapshot.marketIndicators,
        source: [
          if (cryptoAssets.isNotEmpty) cryptoSnapshot.source,
          serverSnapshot.source,
        ].join(' + '),
        exchangeRatesFreshness: serverSnapshot.exchangeRatesFreshness,
      );
    }

    final skippedCount = includeExchangeRates ? 1 : 0;
    return MarketDataSnapshot(
      quotes: quotes,
      providerFailures: failures,
      exchangeRates: const {'KRW': 1},
      source: cryptoAssets.isEmpty ? 'local-cache' : cryptoSnapshot.source,
      exchangeRatesFreshness: DataFreshness(
        source: 'local-cache',
        status: skippedCount > 0
            ? DataFreshnessStatus.skipped
            : DataFreshnessStatus.fresh,
        message: skippedCount > 0
            ? 'USD/KRW refresh is unavailable in this local build.'
            : null,
        skippedCount: skippedCount,
      ),
    );
  }

  @override
  void close() {
    _upbit.close();
    securitiesAndFx?.close();
  }

  @override
  Future<AssetPriceHistory> fetchHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) {
    final server = securitiesAndFx;
    if (server == null) {
      return Future.value(
        AssetPriceHistory.unavailable(
          asset: asset,
          range: range,
          source: 'local-cache',
        ),
      );
    }
    return server.fetchHistory(asset, range: range, interval: interval);
  }

  @override
  Future<AssetPriceHistory> fetchIndicatorHistory(
    MarketIndicator indicator, {
    required MarketHistoryRange range,
  }) =>
      securitiesAndFx?.fetchIndicatorHistory(indicator, range: range) ??
      super.fetchIndicatorHistory(indicator, range: range);
}

class ServerMarketDataService extends MarketDataService {
  const ServerMarketDataService(this._api);

  final PortfolioServerMarketDataApi _api;

  @override
  Future<PerformanceMarketHistory> fetchPerformanceMarketHistory(
    List<Asset> assets, {
    required DateTime start,
  }) async {
    final api = _api;
    if (api is! PortfolioServerClosesApi) {
      return super.fetchPerformanceMarketHistory(assets, start: start);
    }
    final closesApi = api as PortfolioServerClosesApi;
    final listings = [
      for (final asset in assets)
        PortfolioServerMarketAsset(
          ticker: asset.ticker,
          type: asset.type.name,
          market: asset.isKoreanListing ? 'KR' : 'US',
          currency: asset.currency.toUpperCase(),
        ),
    ];
    const batchSize = 100;
    final closes = <String, List<DailyClose>>{};
    final benchmarks = <PerformanceBenchmark, List<DailyClose>>{};
    late final List<DailyClose> usdKrw;
    await Future.wait<void>([
      _performanceCandles(
        const Asset(
          ticker: 'USD_KRW',
          name: 'USD/KRW',
          type: AssetType.other,
          market: 'INDICATOR',
          sector: '',
          currency: 'KRW',
        ),
        adjusted: false,
      ).then((data) => usdKrw = data),
      for (final benchmark in PerformanceBenchmark.values)
        _performanceCandles(
          Asset(
            ticker: benchmark.ticker,
            name: benchmark.label,
            type: AssetType.etf,
            market: 'US',
            sector: '',
          ),
          adjusted: true,
        ).then((data) => benchmarks[benchmark] = data),
      (() async {
        for (var index = 0; index < listings.length; index += batchSize) {
          closes.addAll(
            await closesApi.fetchDailyCloses(
              assets: listings.skip(index).take(batchSize).toList(),
              start: start,
            ),
          );
        }
      })(),
    ], eagerError: true);
    return PerformanceMarketHistory(
      closes: closes,
      usdKrw: usdKrw,
      benchmarks: benchmarks,
    );
  }

  Future<List<DailyClose>> _performanceCandles(
    Asset asset, {
    required bool adjusted,
  }) async {
    final history = adjusted
        ? await fetchHistory(asset, range: MarketHistoryRange.all)
        : await _fetchHistory(
            asset,
            type: 'indicator',
            range: MarketHistoryRange.all,
            interval: MarketHistoryInterval.oneDay,
          );
    if (!history.hasCandles ||
        history.adjusted != adjusted ||
        history.freshness.status.isProblem) {
      throw const MarketDataException('Performance history is unavailable.');
    }
    return [
      for (final candle in history.candles)
        (date: candle.time, close: candle.close),
    ];
  }

  @override
  Future<MarketMap?> fetchMarketMap(String market) async {
    try {
      return await _api.fetchMarketMap(market);
    } on PortfolioServerException {
      return null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<List<Asset>> searchAssets(String query) async {
    try {
      return await _api.searchMarketAssets(query);
    } on PortfolioServerException {
      return const [];
    } on FormatException {
      return const [];
    }
  }

  @override
  Future<MarketDataSnapshot> fetchSnapshot(
    Iterable<Asset> assets, {
    bool includeExchangeRates = true,
    bool includeIndices = false,
  }) async {
    final assetList = assets.toList();
    final PortfolioServerMarketSnapshot response;
    try {
      response = await _api.fetchMarketData(
        assets: [
          for (final asset in assetList)
            PortfolioServerMarketAsset(
              ticker: asset.ticker,
              type: asset.type.name,
              market: asset.market,
              currency: asset.currency,
            ),
        ],
        includeExchangeRates: includeExchangeRates,
        includeIndices: includeIndices,
      );
    } on PortfolioServerException catch (error) {
      throw MarketDataException(error.toString());
    } on FormatException {
      throw const MarketDataException(
        'The server returned malformed market data.',
      );
    }
    final hasRequestedExchangeRate =
        !includeExchangeRates || response.exchangeRates.containsKey('USD');
    final now = DateTime.now().toUtc();
    final fxIndicators = response.indicators.where(
      (indicator) => indicator.type == 'exchangeRate',
    );
    final fxIndicator = fxIndicators.firstOrNull;
    final fxSource = fxIndicator?.source ?? response.provider;
    // The server can return a Toss FX rate without an indicator when no
    // previous close is available. The snapshot still dates that fetch.
    final fxFreshness = DataFreshness(
      asOf: fxIndicator == null && fxSource != 'toss'
          ? response.asOf
          : fxIndicator?.asOf,
      fetchedAt:
          fxIndicator == null &&
              fxSource == 'toss' &&
              response.exchangeRates.containsKey('USD')
          ? response.fetchedAt
          : fxIndicator?.fetchedAt,
      source: fxSource,
    );
    return MarketDataSnapshot(
      quotes: _quotesFromServer(response),
      exchangeRates: response.exchangeRates,
      marketIndicators: response.indicators.map((indicator) {
        final freshness = DataFreshness(
          asOf: indicator.asOf,
          fetchedAt: indicator.fetchedAt,
          source: indicator.source,
        );
        return MarketIndicator(
          id: indicator.id,
          label: indicator.label,
          value: indicator.value,
          dayChangePercent: indicator.dayChangePercent,
          type: indicator.type == 'exchangeRate'
              ? MarketIndicatorType.exchangeRate
              : MarketIndicatorType.equityIndex,
          source: indicator.source,
          asOf: indicator.asOf,
          fetchedAt: indicator.fetchedAt,
          status: freshness.isFreshAt(now)
              ? DataFreshnessStatus.fresh
              : DataFreshnessStatus.stale,
          message: freshness.freshnessTime == null
              ? 'Provider observation time is unknown.'
              : null,
        );
      }).toList(),
      source: response.provider,
      exchangeRatesFreshness: DataFreshness(
        asOf: fxFreshness.asOf,
        fetchedAt: fxFreshness.fetchedAt,
        source: fxSource,
        status: !hasRequestedExchangeRate || fxFreshness.freshnessTime == null
            ? DataFreshnessStatus.unavailable
            : fxFreshness.isFreshAt(now)
            ? DataFreshnessStatus.fresh
            : DataFreshnessStatus.stale,
        message: hasRequestedExchangeRate
            ? (fxFreshness.freshnessTime == null
                  ? 'Provider observation time is unknown.'
                  : null)
            : 'USD/KRW was unavailable from the server market provider.',
        skippedCount: hasRequestedExchangeRate ? 0 : 1,
      ),
    );
  }

  Map<String, MarketQuote> _quotesFromServer(
    PortfolioServerMarketSnapshot response,
  ) {
    return {
      for (final quote in response.quotes)
        quote.symbol.toUpperCase(): MarketQuote(
          symbol: quote.symbol.toUpperCase(),
          price: quote.price,
          currency: quote.currency,
          dayChangePercent: quote.dayChangePercent,
          marketTime: quote.marketTime,
        ),
    };
  }

  @override
  Future<AssetPriceHistory> fetchHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) => _fetchHistory(
    asset,
    type: asset.type.name,
    range: range,
    interval: interval,
  );

  @override
  Future<AssetPriceHistory> fetchIndicatorHistory(
    MarketIndicator indicator, {
    required MarketHistoryRange range,
  }) => _fetchHistory(
    indicator.historyAsset,
    type: 'indicator',
    range: range,
    interval: MarketHistoryInterval.oneDay,
  );

  Future<AssetPriceHistory> _fetchHistory(
    Asset asset, {
    required String type,
    required MarketHistoryRange range,
    required MarketHistoryInterval interval,
  }) async {
    if (range == MarketHistoryRange.ytd) {
      throw ArgumentError.value(range, 'range', 'YTD is a chart zoom preset.');
    }
    final PortfolioServerMarketHistory response;
    try {
      response = await _api.fetchMarketHistory(
        asset: PortfolioServerMarketAsset(
          ticker: asset.ticker,
          type: type,
          market: asset.market,
          currency: asset.currency,
        ),
        range: range.label,
        interval: interval.label,
      );
    } on PortfolioServerException catch (error) {
      throw MarketDataException(error.toString());
    } on FormatException {
      throw const MarketDataException(
        'The server returned malformed price history.',
      );
    }
    return AssetPriceHistory(
      asset: asset,
      range: MarketHistoryRange.fromLabel(response.range),
      interval: MarketHistoryInterval.fromLabel(response.interval),
      currency: response.currency,
      provider: response.provider,
      providerSymbol: response.providerSymbol,
      adjusted: response.adjusted,
      asOf: response.asOf,
      freshness: DataFreshness(
        asOf: response.freshness.asOf ?? response.asOf,
        source: response.provider,
        status: _freshnessStatusFromServer(response.freshness.status),
        message: response.freshness.message,
        failedCount: response.failedSymbols.isEmpty ? 0 : 1,
      ),
      candles: [
        for (final candle in response.candles)
          AssetPriceCandle(
            time: candle.time,
            open: candle.open,
            high: candle.high,
            low: candle.low,
            close: candle.close,
            volume: candle.volume,
          ),
      ],
      failedSymbols: response.failedSymbols,
    );
  }
}

class UpbitMarketDataService extends MarketDataService {
  UpbitMarketDataService({
    HttpClient? httpClient,
    this.timeout = const Duration(seconds: 10),
  }) : _httpClient = httpClient ?? HttpClient(),
       _ownsClient = httpClient == null;

  final HttpClient _httpClient;
  final bool _ownsClient;

  @override
  void close() {
    if (_ownsClient) _httpClient.close(force: true);
  }

  final Duration timeout;

  Future<Map<String, MarketQuote>> fetchQuotes(Iterable<String> symbols) async {
    final markets =
        symbols
            .map(upbitMarketForSymbol)
            .where((symbol) => symbol.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    if (markets.isEmpty) return const {};

    final uri = Uri.https('api.upbit.com', '/v1/ticker', {
      'markets': markets.join(','),
    });
    final request = await _httpClient.getUrl(uri).timeout(timeout);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(HttpHeaders.userAgentHeader, 'portfolio-journal/1.0');

    final response = await request.close().timeout(timeout);
    final body = await response.transform(utf8.decoder).join().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      throw MarketDataException('Upbit returned HTTP ${response.statusCode}');
    }

    final decoded = jsonDecode(body);
    if (decoded is! List<dynamic>) {
      throw const FormatException('Upbit response was not a JSON array');
    }

    final quotes = <String, MarketQuote>{};
    for (final item in decoded) {
      if (item is! Map<String, dynamic>) continue;
      final quote = MarketQuote.fromUpbitJson(item);
      quotes[quote.symbol] = quote;
      final coinSymbol = quote.symbol.split('-').last;
      if (quote.symbol == 'KRW-$coinSymbol') {
        quotes[coinSymbol] = quote;
      }
    }
    return quotes;
  }

  @override
  Future<MarketDataSnapshot> fetchSnapshot(
    Iterable<Asset> assets, {
    bool includeExchangeRates = true,
    bool includeIndices = false,
  }) async {
    final quotes = await fetchQuotes(assets.map((asset) => asset.ticker));
    return MarketDataSnapshot(
      quotes: quotes,
      exchangeRates: const {'KRW': 1},
      source: 'upbit',
      exchangeRatesFreshness: DataFreshness(
        source: 'upbit-cache',
        status: includeExchangeRates
            ? DataFreshnessStatus.skipped
            : DataFreshnessStatus.fresh,
        message: includeExchangeRates
            ? 'USD/KRW is not provided by Upbit refresh.'
            : null,
        skippedCount: includeExchangeRates ? 1 : 0,
      ),
    );
  }

  @override
  Future<AssetPriceHistory> fetchHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) {
    return Future.value(
      AssetPriceHistory.unavailable(
        asset: asset,
        range: range,
        source: 'upbit',
        message: 'Historical candles are not available from local Upbit mode.',
      ),
    );
  }
}

class MarketDataException implements Exception {
  const MarketDataException(this.message);

  final String message;

  @override
  String toString() => message;
}

double? _nullableDouble(Object? value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  if (value is String && value.trim().isNotEmpty) {
    return double.tryParse(value.trim());
  }
  return null;
}

DataFreshnessStatus _freshnessStatusFromServer(String value) {
  for (final status in DataFreshnessStatus.values) {
    if (status.label == value) return status;
  }
  throw FormatException('Unsupported market history freshness: $value.');
}

DateTime? _epochMilliseconds(Object? value) {
  final milliseconds = _nullableDouble(value);
  if (milliseconds == null) return null;
  return DateTime.fromMillisecondsSinceEpoch(milliseconds.round(), isUtc: true);
}

String upbitMarketForSymbol(String symbol) {
  final normalized = symbol.trim().toUpperCase();
  if (normalized.isEmpty) return normalized;
  if (normalized.contains('-')) return normalized;
  return switch (normalized) {
    'BTC' || 'ETH' => 'KRW-$normalized',
    _ => normalized,
  };
}

Future<({MarketDataSnapshot? snapshot, String? error})> _providerOutcome(
  Future<MarketDataSnapshot> Function() operation,
) async {
  try {
    return (snapshot: await operation(), error: null);
  } on MarketDataException {
    return (
      snapshot: null,
      error: 'A market provider could not complete the refresh.',
    );
  } on IOException {
    return (snapshot: null, error: 'A market provider is unavailable.');
  } on TimeoutException {
    return (snapshot: null, error: 'A market provider timed out.');
  } on FormatException {
    return (
      snapshot: null,
      error: 'A market provider returned malformed data.',
    );
  }
}
