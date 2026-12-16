import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../models/asset.dart';
import '../models/market_map.dart';
import '../models/performance_market_history.dart';
import '../models/transaction_record.dart';
import 'broker_import.dart';

class PortfolioServerState {
  const PortfolioServerState({
    required this.serverId,
    required this.portfolioId,
    required this.revision,
    required this.updatedAt,
    required this.ledger,
  });

  factory PortfolioServerState.fromJson(Map<String, dynamic> json) {
    final ledger = json['ledger'];
    if (ledger is! Map<String, dynamic>) {
      throw const FormatException('Server response has no ledger document.');
    }
    final serverId = json['serverId'];
    final portfolioId = json['portfolioId'];
    final revision = json['revision'];
    final updatedAt = DateTime.tryParse(json['updatedAt']?.toString() ?? '');
    if (serverId is! String ||
        serverId.isEmpty ||
        portfolioId is! String ||
        portfolioId.isEmpty ||
        revision is! int ||
        revision < 1 ||
        updatedAt == null) {
      throw const FormatException('Server response metadata is malformed.');
    }
    return PortfolioServerState(
      serverId: serverId,
      portfolioId: portfolioId,
      revision: revision,
      updatedAt: updatedAt.toUtc(),
      ledger: ledger,
    );
  }

  final String serverId;
  final String portfolioId;
  final int revision;
  final DateTime updatedAt;
  final Map<String, dynamic> ledger;
}

class PortfolioServerMarketAsset {
  const PortfolioServerMarketAsset({
    required this.ticker,
    required this.type,
    required this.market,
    required this.currency,
  });

  final String ticker;
  final String type;
  final String market;
  final String currency;

  Map<String, dynamic> toJson() {
    return {
      'ticker': ticker,
      'type': type,
      'market': market,
      'currency': currency,
    };
  }
}

class PortfolioServerMarketQuote {
  const PortfolioServerMarketQuote({
    required this.symbol,
    required this.price,
    required this.currency,
    required this.marketTime,
    this.dayChangePercent,
  });

  factory PortfolioServerMarketQuote.fromJson(Map<String, dynamic> json) {
    final symbol = json['symbol'];
    final price = _positiveDouble(json['price']);
    final currency = json['currency'];
    final marketTime = DateTime.tryParse(json['marketTime']?.toString() ?? '');
    if (symbol is! String ||
        symbol.isEmpty ||
        price == null ||
        currency is! String ||
        currency.isEmpty ||
        (json['marketTime'] != null && marketTime == null)) {
      throw const FormatException('Server market quote is malformed.');
    }
    return PortfolioServerMarketQuote(
      symbol: symbol,
      price: price,
      currency: currency,
      dayChangePercent: _finiteDouble(json['dayChangePercent']),
      marketTime: marketTime?.toUtc(),
    );
  }

  final String symbol;
  final double price;
  final String currency;
  final double? dayChangePercent;
  final DateTime? marketTime;
}

class PortfolioServerMarketIndicator {
  const PortfolioServerMarketIndicator({
    required this.id,
    required this.label,
    required this.value,
    required this.dayChangePercent,
    required this.type,
    required this.source,
    required this.asOf,
    this.fetchedAt,
  });

  factory PortfolioServerMarketIndicator.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final label = json['label'];
    final value = _positiveDouble(json['value']);
    final dayChangePercent = _finiteDouble(json['dayChangePercent']);
    final type = json['type'];
    final source = json['source'];
    final asOf = DateTime.tryParse(json['asOf']?.toString() ?? '');
    if (id is! String ||
        id.isEmpty ||
        label is! String ||
        value == null ||
        dayChangePercent == null ||
        (type != 'equityIndex' && type != 'exchangeRate') ||
        source is! String ||
        source.isEmpty ||
        (json['asOf'] != null && asOf == null)) {
      throw const FormatException('Server market indicator is malformed.');
    }
    return PortfolioServerMarketIndicator(
      id: id,
      label: label,
      value: value,
      dayChangePercent: dayChangePercent,
      type: type as String,
      source: source,
      asOf: asOf?.toUtc(),
      fetchedAt: _optionalTimestamp(json['fetchedAt']),
    );
  }

  final String id;
  final String label;
  final double value;
  final double dayChangePercent;
  final String type;
  final String source;
  final DateTime? asOf;
  final DateTime? fetchedAt;
}

class PortfolioServerMarketSnapshot {
  const PortfolioServerMarketSnapshot({
    required this.provider,
    required this.quotes,
    required this.exchangeRates,
    required this.indicators,
    required this.asOf,
    this.fetchedAt,
    required this.failedSymbols,
  });

  factory PortfolioServerMarketSnapshot.fromJson(Map<String, dynamic> json) {
    final provider = json['provider'];
    final asOf = DateTime.tryParse(json['asOf']?.toString() ?? '');
    final quoteValues = json['quotes'];
    final exchangeRateValues = json['exchangeRates'];
    final indicatorValues = json['indicators'];
    final failedSymbolValues = json['failedSymbols'];
    if (provider is! String ||
        provider.isEmpty ||
        (json['asOf'] != null && asOf == null) ||
        quoteValues is! List<dynamic> ||
        exchangeRateValues is! Map<String, dynamic> ||
        indicatorValues is! List<dynamic> ||
        failedSymbolValues is! List<dynamic>) {
      throw const FormatException('Server market snapshot is malformed.');
    }
    final exchangeRates = <String, double>{};
    for (final entry in exchangeRateValues.entries) {
      final value = _positiveDouble(entry.value);
      if (value == null) {
        throw const FormatException('Server exchange-rate data is malformed.');
      }
      exchangeRates[entry.key.toUpperCase()] = value;
    }
    return PortfolioServerMarketSnapshot(
      provider: provider,
      quotes: [
        for (final value in quoteValues)
          PortfolioServerMarketQuote.fromJson(_jsonMap(value)),
      ],
      exchangeRates: exchangeRates,
      indicators: [
        for (final value in indicatorValues)
          PortfolioServerMarketIndicator.fromJson(_jsonMap(value)),
      ],
      asOf: asOf?.toUtc(),
      fetchedAt: _optionalTimestamp(json['fetchedAt']),
      failedSymbols: [
        for (final value in failedSymbolValues)
          if (value is String) value,
      ],
    );
  }

  final String provider;
  final List<PortfolioServerMarketQuote> quotes;
  final Map<String, double> exchangeRates;
  final List<PortfolioServerMarketIndicator> indicators;
  final DateTime? asOf;
  final DateTime? fetchedAt;
  final List<String> failedSymbols;
}

class PortfolioServerMarketHistoryFreshness {
  const PortfolioServerMarketHistoryFreshness({
    required this.status,
    this.asOf,
    this.message,
  });

  factory PortfolioServerMarketHistoryFreshness.fromJson(
    Map<String, dynamic> json,
  ) {
    final status = json['status'];
    final asOf = DateTime.tryParse(json['asOf']?.toString() ?? '');
    final message = json['message'];
    if (status is! String ||
        status.isEmpty ||
        (json['asOf'] != null && asOf == null) ||
        (message != null && message is! String)) {
      throw const FormatException('Server market history is malformed.');
    }
    return PortfolioServerMarketHistoryFreshness(
      status: status,
      asOf: asOf?.toUtc(),
      message: message,
    );
  }

  final String status;
  final DateTime? asOf;
  final String? message;
}

class PortfolioServerMarketCandle {
  const PortfolioServerMarketCandle({
    required this.time,
    required this.open,
    required this.high,
    required this.low,
    required this.close,
    this.volume,
  });

  factory PortfolioServerMarketCandle.fromJson(Map<String, dynamic> json) {
    final time = DateTime.tryParse(json['time']?.toString() ?? '');
    final open = _positiveDouble(json['open']);
    final high = _positiveDouble(json['high']);
    final low = _positiveDouble(json['low']);
    final close = _positiveDouble(json['close']);
    final volume = _nonNegativeDouble(json['volume']);
    if (time == null ||
        open == null ||
        high == null ||
        low == null ||
        close == null ||
        (json['volume'] != null && volume == null)) {
      throw const FormatException('Server market history candle is malformed.');
    }
    // Yahoo can report an open or close slightly outside the day's range,
    // mostly for USD/KRW. Widen the range instead of rejecting the history.
    return PortfolioServerMarketCandle(
      time: time.toUtc(),
      open: open,
      high: [open, high, low, close].reduce(math.max),
      low: [open, high, low, close].reduce(math.min),
      close: close,
      volume: volume,
    );
  }

  final DateTime time;
  final double open;
  final double high;
  final double low;
  final double close;
  final double? volume;
}

class PortfolioServerMarketHistory {
  const PortfolioServerMarketHistory({
    required this.provider,
    required this.providerSymbol,
    required this.interval,
    required this.range,
    required this.currency,
    required this.adjusted,
    required this.asOf,
    required this.freshness,
    required this.candles,
    required this.failedSymbols,
  });

  factory PortfolioServerMarketHistory.fromJson(Map<String, dynamic> json) {
    final provider = json['provider'];
    final providerSymbol = json['providerSymbol'];
    final interval = json['interval'];
    final range = json['range'];
    final currency = json['currency'];
    final adjusted = json['adjusted'];
    final asOf = DateTime.tryParse(json['asOf']?.toString() ?? '');
    final freshness = json['freshness'];
    final candleValues = json['candles'];
    final failedSymbolValues = json['failedSymbols'];
    if (provider is! String ||
        provider.isEmpty ||
        providerSymbol is! String ||
        providerSymbol.isEmpty ||
        interval is! String ||
        interval.isEmpty ||
        range is! String ||
        range.isEmpty ||
        currency is! String ||
        currency.isEmpty ||
        adjusted is! bool ||
        (json['asOf'] != null && asOf == null) ||
        freshness is! Map<String, dynamic> ||
        candleValues is! List<dynamic> ||
        failedSymbolValues is! List<dynamic>) {
      throw const FormatException('Server market history is malformed.');
    }
    return PortfolioServerMarketHistory(
      provider: provider,
      providerSymbol: providerSymbol,
      interval: interval,
      range: range,
      currency: currency,
      adjusted: adjusted,
      asOf: asOf?.toUtc(),
      freshness: PortfolioServerMarketHistoryFreshness.fromJson(freshness),
      candles: [
        for (final value in candleValues)
          PortfolioServerMarketCandle.fromJson(_jsonMap(value)),
      ],
      failedSymbols: [
        for (final value in failedSymbolValues)
          if (value is String) value,
      ],
    );
  }

  final String provider;
  final String providerSymbol;
  final String interval;
  final String range;
  final String currency;
  final bool adjusted;
  final DateTime? asOf;
  final PortfolioServerMarketHistoryFreshness freshness;
  final List<PortfolioServerMarketCandle> candles;
  final List<String> failedSymbols;
}

abstract class PortfolioServerApi {
  Uri get baseUrl;

  Future<PortfolioServerState?> fetchState();

  Future<PortfolioServerState> replaceState({
    required int expectedRevision,
    required Map<String, dynamic> ledger,
    required String idempotencyKey,
  });
}

abstract class PortfolioServerMarketDataApi {
  Future<MarketMap> fetchMarketMap(String market);

  Future<List<Asset>> searchMarketAssets(String query);

  Future<PortfolioServerMarketSnapshot> fetchMarketData({
    required Iterable<PortfolioServerMarketAsset> assets,
    required bool includeExchangeRates,
    required bool includeIndices,
  });

  Future<PortfolioServerMarketHistory> fetchMarketHistory({
    required PortfolioServerMarketAsset asset,
    required String range,
    required String interval,
  });
}

abstract class PortfolioServerClosesApi {
  Future<Map<String, List<DailyClose>>> fetchDailyCloses({
    required List<PortfolioServerMarketAsset> assets,
    required DateTime start,
  });
}

abstract class PortfolioServerBrokerApi {
  Future<Map<Broker, BrokerHistory>> fetchBrokerRecords();
}

class PortfolioServerException implements Exception {
  const PortfolioServerException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  bool get canUseOfflineCache =>
      this is PortfolioServerTransportException || (statusCode ?? 0) >= 500;

  @override
  String toString() => message;
}

class PortfolioServerTransportException extends PortfolioServerException {
  const PortfolioServerTransportException(super.message);
}

class PortfolioServerConflictException extends PortfolioServerException {
  const PortfolioServerConflictException({required this.currentRevision})
    : super(
        'The server portfolio changed on another device. '
        'Reload before saving again.',
        statusCode: HttpStatus.conflict,
      );

  final int currentRevision;
}

class HttpPortfolioServerClient
    implements
        PortfolioServerApi,
        PortfolioServerMarketDataApi,
        PortfolioServerClosesApi,
        PortfolioServerBrokerApi {
  factory HttpPortfolioServerClient({
    required Uri baseUrl,
    required String bearerToken,
    HttpClient? httpClient,
    Duration timeout = const Duration(seconds: 15),
    Duration marketDataTimeout = const Duration(seconds: 60),
  }) {
    return HttpPortfolioServerClient._(
      baseUrl: baseUrl,
      bearerToken: bearerToken,
      httpClient: httpClient ?? HttpClient(),
      ownsClient: httpClient == null,
      timeout: timeout,
      marketDataTimeout: marketDataTimeout,
    );
  }

  HttpPortfolioServerClient._({
    required this.baseUrl,
    required this._bearerToken,
    required this._httpClient,
    required this.timeout,
    required this.marketDataTimeout,
    required this.ownsClient,
  });

  static const _maximumResponseBytes = 10 * 1024 * 1024;

  @override
  final Uri baseUrl;
  final String _bearerToken;
  final HttpClient _httpClient;
  final Duration timeout;
  final Duration marketDataTimeout;
  final bool ownsClient;

  void close() {
    if (ownsClient) _httpClient.close(force: true);
  }

  @override
  Future<PortfolioServerState?> fetchState() async {
    final response = await _request('GET', uri: _portfolioUri());
    if (response.statusCode == HttpStatus.notFound) {
      await _transport(() => response.drain<void>().timeout(timeout));
      return null;
    }
    final body = await _decodeSuccess<Map<String, dynamic>>(response);
    return PortfolioServerState.fromJson(body);
  }

  @override
  Future<PortfolioServerState> replaceState({
    required int expectedRevision,
    required Map<String, dynamic> ledger,
    required String idempotencyKey,
  }) async {
    final response = await _request(
      'PUT',
      uri: _portfolioUri(),
      body: {'expectedRevision': expectedRevision, 'ledger': ledger},
      idempotencyKey: idempotencyKey,
    );
    if (response.statusCode == HttpStatus.conflict) {
      final body = await _decodeBody(response);
      final currentRevision = body['currentRevision'];
      throw PortfolioServerConflictException(
        currentRevision: currentRevision is num ? currentRevision.toInt() : 0,
      );
    }
    final body = await _decodeSuccess<Map<String, dynamic>>(response);
    return PortfolioServerState.fromJson(body);
  }

  @override
  Future<Map<Broker, BrokerHistory>> fetchBrokerRecords() async {
    final response = await _request(
      'POST',
      uri: _endpointUri('/v1/brokers/records'),
      body: {
        'brokers': [for (final broker in Broker.values) broker.name],
      },
      // Token issuance alone can include a 61 second KIS cooldown.
      requestTimeout: const Duration(minutes: 5),
    );
    final body = await _decodeSuccess<List<dynamic>>(response);
    final histories = <Broker, BrokerHistory>{};
    final seen = <Broker>{};
    final failures = <String>[];
    for (final row in body) {
      final result = _jsonMap(row);
      final broker = Broker.values
          .where((item) => item.name == result['broker'])
          .firstOrNull;
      if (broker == null || !seen.add(broker)) {
        throw const FormatException('Invalid broker history response.');
      }
      switch (result['error']) {
        case 'not-configured':
          continue;
        case 'unavailable':
          failures.add(broker.label);
        case null:
          histories[broker] = _brokerHistory(result);
        default:
          throw const FormatException('Invalid broker history response.');
      }
    }
    if (seen.length != Broker.values.length) {
      throw const FormatException('Incomplete broker history response.');
    }
    if (failures.isNotEmpty) {
      throw PortfolioServerException(
        'Broker history unavailable for ${failures.join(', ')}.',
      );
    }
    if (histories.isEmpty) {
      throw const PortfolioServerException('No brokers are configured.');
    }
    return histories;
  }

  static BrokerHistory _brokerHistory(Map<String, dynamic> result) {
    final records = result['records'];
    final holdings = result['holdings'];
    final tradeDatesAvailable = result['tradeDatesAvailable'];
    if (records is! List ||
        holdings is! List ||
        (tradeDatesAvailable != null && tradeDatesAvailable is! bool) ||
        !records.every((item) => item is Map<String, dynamic>)) {
      throw const FormatException('Invalid broker history response.');
    }
    return (
      records: records.cast<Map<String, dynamic>>(),
      holdings: [for (final row in holdings) _brokerHolding(_jsonMap(row))],
      tradeDatesAvailable: tradeDatesAvailable as bool? ?? false,
    );
  }

  static BrokerHolding _brokerHolding(Map<String, dynamic> data) {
    final ticker = data['symbol'];
    final market = data['marketCountry'];
    final quantity = data['quantity'];
    if (ticker is! String ||
        ticker.trim().isEmpty ||
        market is! String ||
        (market != 'KR' && market != 'US') ||
        quantity is! num ||
        !quantity.isFinite ||
        quantity < 0) {
      throw const FormatException('Invalid broker holdings response.');
    }
    return (
      ticker: ticker.trim(),
      market: market,
      quantity: quantity.toDouble(),
    );
  }

  @override
  Future<PortfolioServerMarketSnapshot> fetchMarketData({
    required Iterable<PortfolioServerMarketAsset> assets,
    required bool includeExchangeRates,
    required bool includeIndices,
  }) async {
    final response = await _request(
      'POST',
      uri: _marketDataUri(),
      requestTimeout: marketDataTimeout,
      body: {
        'assets': [for (final asset in assets) asset.toJson()],
        'includeExchangeRates': includeExchangeRates,
        'includeIndices': includeIndices,
      },
    );
    return PortfolioServerMarketSnapshot.fromJson(
      await _decodeSuccess(response),
    );
  }

  @override
  Future<PortfolioServerMarketHistory> fetchMarketHistory({
    required PortfolioServerMarketAsset asset,
    required String range,
    required String interval,
  }) async {
    final response = await _request(
      'POST',
      uri: _marketHistoryUri(),
      requestTimeout: marketDataTimeout,
      body: {'asset': asset.toJson(), 'range': range, 'interval': interval},
    );
    return PortfolioServerMarketHistory.fromJson(
      await _decodeSuccess(response),
    );
  }

  @override
  Future<Map<String, List<DailyClose>>> fetchDailyCloses({
    required List<PortfolioServerMarketAsset> assets,
    required DateTime start,
  }) async {
    const limit = Duration(seconds: 60);
    final response = await _request(
      'POST',
      uri: _endpointUri('/v1/market-data/closes'),
      requestTimeout: limit,
      body: {
        'start': start.toIso8601String().split('T').first,
        'assets': [for (final asset in assets) asset.toJson()],
      },
    );
    final Map<String, dynamic> json = await _decodeSuccess(
      response,
      responseTimeout: limit,
    );
    final series = json['series'];
    if (series is! List || series.length != assets.length) {
      throw const FormatException('Missing daily close series.');
    }
    // failedSymbols describes coverage. Partial series are still usable.
    final result = <String, List<DailyClose>>{};
    for (final (index, item) in series.indexed) {
      final entry = _jsonMap(item);
      final asset = assets[index];
      final points = entry['closes'];
      final identityMatches = asset.toJson().entries.every(
        (field) => entry[field.key] == field.value,
      );
      if (!identityMatches || points is! List) {
        throw const FormatException('Invalid daily close series.');
      }
      final closes = <DailyClose>[];
      for (final item in points) {
        final point = _jsonMap(item);
        final label = point['date'];
        final date = label is String
            ? DateTime.tryParse('${label}T00:00:00Z')
            : null;
        final close = _positiveDouble(point['close']);
        if (date == null ||
            date.toIso8601String().split('T').first != label ||
            date.isBefore(start) ||
            (closes.isNotEmpty && !date.isAfter(closes.last.date)) ||
            close == null) {
          throw const FormatException('Invalid daily close.');
        }
        closes.add((date: date, close: close));
      }
      result[asset.ticker] = List.unmodifiable(closes);
    }
    return Map.unmodifiable(result);
  }

  @override
  Future<MarketMap> fetchMarketMap(String market) async {
    final response = await _request(
      'POST',
      uri: _endpointUri('/v1/market-data/map'),
      requestTimeout: marketDataTimeout,
      body: {'market': market},
    );
    final map = MarketMap.fromJson(await _decodeSuccess(response));
    if (map.market != market) {
      throw const FormatException('Market map response has the wrong market.');
    }
    return map;
  }

  @override
  Future<List<Asset>> searchMarketAssets(String query) async {
    final response = await _request(
      'POST',
      uri: _endpointUri('/v1/market-data/symbol-search'),
      requestTimeout: marketDataTimeout,
      body: {'query': query},
    );
    final results = await _decodeSuccess<List<dynamic>>(response);
    return [
      for (final result in results)
        switch (result) {
          {
            'ticker': String ticker,
            'name': String name,
            'type': 'stock' || 'etf',
            'market': 'US' || 'KR',
            'currency': 'USD' || 'KRW',
            'sector': String _,
          }
              when ticker.isNotEmpty && name.isNotEmpty =>
            Asset.fromJson(_jsonMap(result)),
          _ => throw const FormatException('Invalid symbol search result.'),
        },
    ];
  }

  Future<HttpClientResponse> _request(
    String method, {
    required Uri uri,
    Map<String, dynamic>? body,
    String? idempotencyKey,
    Duration? requestTimeout,
  }) async {
    final limit = requestTimeout ?? timeout;
    try {
      final request = await _httpClient.openUrl(method, uri).timeout(limit);
      request.followRedirects = false;
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer $_bearerToken',
      );
      request.headers.set(HttpHeaders.acceptHeader, ContentType.json.mimeType);
      if (idempotencyKey != null) {
        request.headers.set('Idempotency-Key', idempotencyKey);
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      return await request.close().timeout(limit);
    } on TimeoutException {
      throw const PortfolioServerTransportException(
        'The portfolio server did not respond in time.',
      );
    } on SocketException {
      throw const PortfolioServerTransportException(
        'The portfolio server is unavailable.',
      );
    } on HandshakeException {
      throw const PortfolioServerTransportException(
        'A secure connection to the portfolio server could not be established.',
      );
    } on HttpException {
      throw const PortfolioServerTransportException(
        'The portfolio server connection failed.',
      );
    }
  }

  Future<T> _transport<T>(Future<T> Function() operation) async {
    try {
      return await operation();
    } on TimeoutException {
      throw const PortfolioServerTransportException(
        'The portfolio server did not respond in time.',
      );
    } on IOException {
      throw const PortfolioServerTransportException(
        'The portfolio server connection failed.',
      );
    }
  }

  Uri _portfolioUri() {
    return _endpointUri('/v1/portfolio');
  }

  Uri _marketDataUri() {
    return _endpointUri('/v1/market-data/snapshot');
  }

  Uri _marketHistoryUri() {
    return _endpointUri('/v1/market-data/history');
  }

  Uri _endpointUri(String endpointPath) {
    final basePath = baseUrl.path.endsWith('/')
        ? baseUrl.path.substring(0, baseUrl.path.length - 1)
        : baseUrl.path;
    return baseUrl.replace(path: '$basePath$endpointPath');
  }

  Future<T> _decodeSuccess<T>(
    HttpClientResponse response, {
    Duration? responseTimeout,
  }) async {
    final limit = responseTimeout ?? timeout;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await _transport(() => response.drain<void>().timeout(limit));
      final message = switch (response.statusCode) {
        HttpStatus.unauthorized || HttpStatus.forbidden =>
          'The portfolio server rejected the configured credential.',
        _ when response.statusCode >= 500 =>
          'The portfolio server could not complete the request.',
        _ => 'The portfolio server rejected the request.',
      };
      throw PortfolioServerException(message, statusCode: response.statusCode);
    }
    return _transport(() => _readBody<T>(response, responseTimeout: limit));
  }

  Future<Map<String, dynamic>> _decodeBody(HttpClientResponse response) =>
      _transport(() => _readBody(response));

  Future<T> _readBody<T>(
    HttpClientResponse response, {
    Duration? responseTimeout,
  }) async {
    final bytes = <int>[];
    await for (final chunk in response.timeout(responseTimeout ?? timeout)) {
      bytes.addAll(chunk);
      if (bytes.length > _maximumResponseBytes) {
        throw const PortfolioServerException(
          'The portfolio server response was too large.',
        );
      }
    }
    try {
      final value = bytes.isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(utf8.decode(bytes));
      if (value is! T) {
        throw const FormatException();
      }
      return value;
    } on FormatException {
      throw const PortfolioServerException(
        'The portfolio server returned malformed data.',
      );
    }
  }
}

Map<String, dynamic> _jsonMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  throw const FormatException('Server market data is malformed.');
}

double? _finiteDouble(Object? value) {
  if (value is! num) return null;
  final normalized = value.toDouble();
  return normalized.isFinite ? normalized : null;
}

double? _positiveDouble(Object? value) {
  final normalized = _finiteDouble(value);
  return normalized != null && normalized > 0 ? normalized : null;
}

double? _nonNegativeDouble(Object? value) {
  final normalized = _finiteDouble(value);
  return normalized != null && normalized >= 0 ? normalized : null;
}

DateTime? _optionalTimestamp(Object? value) {
  if (value == null) return null;
  if (value is! String || DateTime.tryParse(value) == null) {
    throw const FormatException('Malformed provider retrieval time.');
  }
  return DateTime.parse(value).toUtc();
}
