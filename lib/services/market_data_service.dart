import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/asset.dart';
import '../models/asset_price_history.dart';
import '../models/market_indicator.dart';
import '../models/portfolio_snapshot.dart';
import 'portfolio_server_client.dart';

abstract class MarketDataService {
  Future<Map<String, MarketQuote>> fetchQuotes(Iterable<String> symbols);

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
}

class MarketDataSnapshot {
  const MarketDataSnapshot({
    required this.quotes,
    required this.exchangeRates,
    this.marketIndicators = const [],
    this.source = 'local-cache',
    this.exchangeRatesFreshness = const DataFreshness(
      status: DataFreshnessStatus.unavailable,
      message: 'Exchange-rate freshness is unavailable.',
    ),
  });

  final Map<String, MarketQuote> quotes;
  final Map<String, double> exchangeRates;
  final List<MarketIndicator> marketIndicators;
  final String source;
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
    if (market == null || market.isEmpty || price == null) {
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

class CompositeMarketDataService implements MarketDataService {
  CompositeMarketDataService({
    UpbitMarketDataService? upbit,
    this.securitiesAndFx,
  }) : _upbit = upbit ?? UpbitMarketDataService();

  final UpbitMarketDataService _upbit;
  final MarketDataService? securitiesAndFx;

  @override
  Future<Map<String, MarketQuote>> fetchQuotes(Iterable<String> symbols) async {
    final cryptoSymbols = <String>[];
    for (final symbol in symbols) {
      if (_isUpbitCryptoSymbol(symbol)) {
        cryptoSymbols.add(symbol);
      }
    }

    return _upbit.fetchQuotes(cryptoSymbols);
  }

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

    final cryptoSnapshotFuture = _upbit.fetchSnapshot(
      cryptoAssets,
      includeExchangeRates: false,
    );
    final server = securitiesAndFx;
    final shouldFetchServer =
        server != null &&
        (securityAssets.isNotEmpty || includeExchangeRates || includeIndices);
    final serverSnapshotFuture = shouldFetchServer
        ? server.fetchSnapshot(
            securityAssets,
            includeExchangeRates: includeExchangeRates,
            includeIndices: includeIndices,
          )
        : null;
    final cryptoSnapshot = await cryptoSnapshotFuture;
    final serverSnapshot = serverSnapshotFuture == null
        ? null
        : await serverSnapshotFuture;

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
          message: 'Price history is available only in server mode.',
        ),
      );
    }
    return server.fetchHistory(asset, range: range, interval: interval);
  }
}

class ServerMarketDataService implements MarketDataService {
  const ServerMarketDataService(this._api);

  final PortfolioServerMarketDataApi _api;

  @override
  Future<Map<String, MarketQuote>> fetchQuotes(Iterable<String> symbols) async {
    try {
      final snapshot = await _api.fetchMarketData(
        assets: [
          for (final symbol in symbols)
            PortfolioServerMarketAsset(
              ticker: symbol,
              type: AssetType.stock.name,
              market: 'US',
              currency: 'USD',
            ),
        ],
        includeExchangeRates: false,
        includeIndices: false,
      );
      return _quotesFromServer(snapshot);
    } on PortfolioServerException catch (error) {
      throw MarketDataException(error.toString());
    } on FormatException {
      throw const MarketDataException(
        'The server returned malformed market data.',
      );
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
    return MarketDataSnapshot(
      quotes: _quotesFromServer(response),
      exchangeRates: response.exchangeRates,
      marketIndicators: [
        for (final indicator in response.indicators)
          MarketIndicator(
            id: indicator.id,
            label: indicator.label,
            value: indicator.value,
            dayChangePercent: indicator.dayChangePercent,
            type: indicator.type == 'exchangeRate'
                ? MarketIndicatorType.exchangeRate
                : MarketIndicatorType.equityIndex,
            source: indicator.source,
            asOf: indicator.asOf,
          ),
      ],
      source: response.provider,
      exchangeRatesFreshness: DataFreshness(
        asOf: response.asOf,
        source: response.provider,
        status: hasRequestedExchangeRate
            ? DataFreshnessStatus.fresh
            : DataFreshnessStatus.unavailable,
        message: hasRequestedExchangeRate
            ? null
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
  }) async {
    final historyApi = _api is PortfolioServerMarketHistoryApi
        ? _api as PortfolioServerMarketHistoryApi
        : null;
    if (historyApi == null) {
      return AssetPriceHistory.unavailable(
        asset: asset,
        range: range,
        source: 'server',
        message: 'The configured server does not provide price history.',
      );
    }
    final PortfolioServerMarketHistory response;
    try {
      response = await historyApi.fetchMarketHistory(
        asset: PortfolioServerMarketAsset(
          ticker: asset.ticker,
          type: asset.type.name,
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

class UpbitMarketDataService implements MarketDataService {
  UpbitMarketDataService({
    HttpClient? httpClient,
    this.timeout = const Duration(seconds: 10),
  }) : _httpClient = httpClient ?? HttpClient();

  final HttpClient _httpClient;
  final Duration timeout;

  @override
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

bool _isUpbitCryptoSymbol(String symbol) {
  final market = upbitMarketForSymbol(symbol);
  return market == 'KRW-BTC' || market == 'KRW-ETH';
}
