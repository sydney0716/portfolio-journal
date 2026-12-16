import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/market_map.dart';
import 'package:portfolio_journal/services/portfolio_server_client.dart';

void main() {
  test('widens a history candle whose close is outside its range', () {
    final json = _marketHistory();
    (json['candles'] as List).single
      ..['high'] = 183
      ..['low'] = 181;
    final candle = PortfolioServerMarketHistory.fromJson(json).candles.single;
    expect(
      (candle.open, candle.high, candle.low, candle.close),
      (180, 184, 180, 184),
    );
  });

  test('decodes a Toss indicator fetch timestamp separately from asOf', () {
    final indicator = PortfolioServerMarketIndicator.fromJson({
      'id': 'KOSPI',
      'label': 'KOSPI',
      'value': 3100,
      'dayChangePercent': 0.01,
      'type': 'equityIndex',
      'source': 'toss',
      'asOf': null,
      'fetchedAt': '2026-12-15T15:30:00+09:00',
    });

    expect(indicator.asOf, isNull);
    expect(indicator.fetchedAt, DateTime.utc(2026, 12, 15, 6, 30));
  });

  test(
    'fetches server state with bearer authentication and base path',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final requestFuture = server.first;
      final client = HttpPortfolioServerClient(
        baseUrl: Uri.parse('http://127.0.0.1:${server.port}/api'),
        bearerToken: 'private-token',
      );

      final stateFuture = client.fetchState();
      final request = await requestFuture;
      expect(request.method, 'GET');
      expect(request.uri.path, '/api/v1/portfolio');
      expect(
        request.headers.value(HttpHeaders.authorizationHeader),
        'Bearer private-token',
      );
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(_serverState()));
      await request.response.close();

      final state = await stateFuture;
      expect(state!.serverId, 'test-server');
      expect(state.revision, 4);
    },
  );

  test(
    'sends expected revision and maps conflict without leaking body',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final requestFuture = server.first;
      final client = HttpPortfolioServerClient(
        baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
        bearerToken: 'private-token',
      );

      final writeFuture = client.replaceState(
        expectedRevision: 3,
        ledger: _ledger(),
        idempotencyKey: 'transaction-test',
      );
      final request = await requestFuture;
      expect(request.method, 'PUT');
      expect(request.headers.value('Idempotency-Key'), 'transaction-test');
      final body =
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>;
      expect(body['expectedRevision'], 3);
      request.response.statusCode = HttpStatus.conflict;
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({'error': 'revision_conflict', 'currentRevision': 4}),
      );
      await request.response.close();

      await expectLater(
        writeFuture,
        throwsA(
          isA<PortfolioServerConflictException>().having(
            (error) => error.currentRevision,
            'currentRevision',
            4,
          ),
        ),
      );
    },
  );

  test(
    'posts an authenticated market selection and decodes the 10a map',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final requestFuture = server.first;
      final client = HttpPortfolioServerClient(
        baseUrl: Uri.parse('http://127.0.0.1:${server.port}/api'),
        bearerToken: 'private-token',
      );
      addTearDown(client.close);

      final mapFuture = client.fetchMarketMap('US');
      final request = await requestFuture;
      expect(request.method, 'POST');
      expect(request.uri.path, '/api/v1/market-data/map');
      expect(
        request.headers.value(HttpHeaders.authorizationHeader),
        'Bearer private-token',
      );
      expect(jsonDecode(await utf8.decoder.bind(request).join()), {
        'market': 'US',
      });
      request.response.write(jsonEncode(_marketMapResponse()));
      await request.response.close();

      expect((await mapFuture).sectors.single.tiles.single.ticker, 'BRK.B');
    },
  );

  test(
    'decodes the market map wire fields and preserves fractional changes',
    () {
      final map = MarketMap.fromJson(_marketMapResponse());
      expect(map.market, 'US');
      expect(map.asOf, DateTime.utc(2026, 6, 1, 17, 30));
      expect(map.isOpen, isTrue);
      final sector = map.sectors.single;
      expect(sector.name, 'Financials');
      expect(sector.marketCap, 1000);
      final tile = sector.tiles.single;
      expect(tile.ticker, 'BRK.B');
      expect(tile.name, 'Berkshire Hathaway');
      expect(tile.marketCap, 1000);
      expect(tile.price, 499.5);
      expect(tile.changePercent, -0.0177);
      expect(tile.currency, 'USD');
    },
  );

  test('rejects an invalid timestamp and an empty map', () {
    expect(
      () => MarketMap.fromJson({..._marketMapResponse(), 'asOf': 'invalid'}),
      throwsFormatException,
    );
    expect(
      () => MarketMap.fromJson({..._marketMapResponse(), 'sectors': []}),
      throwsFormatException,
    );
  });

  test('fetches authenticated server market data', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final requestFuture = server.first;
    final client = HttpPortfolioServerClient(
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}/api'),
      bearerToken: 'private-token',
    );

    final snapshotFuture = client.fetchMarketData(
      assets: const [
        PortfolioServerMarketAsset(
          ticker: 'AAPL',
          type: 'stock',
          market: 'US',
          currency: 'USD',
        ),
      ],
      includeExchangeRates: true,
      includeIndices: true,
    );
    final request = await requestFuture;
    expect(request.method, 'POST');
    expect(request.uri.path, '/api/v1/market-data/snapshot');
    expect(
      request.headers.value(HttpHeaders.authorizationHeader),
      'Bearer private-token',
    );
    final body =
        jsonDecode(await utf8.decoder.bind(request).join())
            as Map<String, dynamic>;
    expect(body['includeExchangeRates'], isTrue);
    expect(body['includeIndices'], isTrue);
    expect((body['assets'] as List<dynamic>).single, {
      'ticker': 'AAPL',
      'type': 'stock',
      'market': 'US',
      'currency': 'USD',
    });
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(_marketSnapshot()));
    await request.response.close();

    final snapshot = await snapshotFuture;
    expect(snapshot.provider, 'yfinance');
    expect(snapshot.quotes.single.symbol, 'AAPL');
    expect(snapshot.exchangeRates['USD'], 1380);
    expect(snapshot.indicators.single.id, 'SP500');
  });

  test('fetches authenticated server market history', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final requestFuture = server.first;
    final client = HttpPortfolioServerClient(
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}/api'),
      bearerToken: 'private-token',
    );

    final historyFuture = client.fetchMarketHistory(
      asset: const PortfolioServerMarketAsset(
        ticker: 'NVDA',
        type: 'stock',
        market: 'US',
        currency: 'USD',
      ),
      range: '6M',
      interval: '1d',
    );
    final request = await requestFuture;
    expect(request.method, 'POST');
    expect(request.uri.path, '/api/v1/market-data/history');
    expect(
      request.headers.value(HttpHeaders.authorizationHeader),
      'Bearer private-token',
    );
    final body =
        jsonDecode(await utf8.decoder.bind(request).join())
            as Map<String, dynamic>;
    expect(body, {
      'asset': {
        'ticker': 'NVDA',
        'type': 'stock',
        'market': 'US',
        'currency': 'USD',
      },
      'range': '6M',
      'interval': '1d',
    });
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(_marketHistory()));
    await request.response.close();

    final history = await historyFuture;
    expect(history.provider, 'yfinance');
    expect(history.providerSymbol, 'NVDA');
    expect(history.range, '6M');
    expect(history.interval, '1d');
    expect(history.freshness.status, 'fresh');
    expect(history.candles.single.close, 184);
  });
}

Map<String, dynamic> _serverState() {
  return {
    'serverId': 'test-server',
    'portfolioId': 'primary',
    'revision': 4,
    'updatedAt': '2025-01-01T00:00:00Z',
    'ledger': _ledger(),
  };
}

Map<String, dynamic> _ledger() {
  return {
    'ledgerSchemaVersion': 1,
    'calculationPolicyVersion': 'financial-calculation-policy-v3',
    'baseCurrency': 'KRW',
    'cashBalances': {'KRW': 0, 'USD': 0},
    'cashBalancesAreOpeningBalances': true,
    'assets': <dynamic>[],
    'transactions': <dynamic>[],
    'journalEntries': <dynamic>[],
  };
}

Map<String, dynamic> _marketSnapshot() {
  return {
    'provider': 'yfinance',
    'quotes': [
      {
        'symbol': 'AAPL',
        'providerSymbol': 'AAPL',
        'price': 200,
        'currency': 'USD',
        'dayChangePercent': 0.01,
        'marketTime': '2026-07-28T00:00:00Z',
      },
    ],
    'exchangeRates': {'KRW': 1, 'USD': 1380},
    'indicators': [
      {
        'id': 'SP500',
        'label': 'S&P 500',
        'value': 6400,
        'dayChangePercent': 0.005,
        'type': 'equityIndex',
        'source': 'yfinance',
        'asOf': '2026-07-28T00:00:00Z',
      },
    ],
    'asOf': '2026-07-28T00:00:00Z',
    'failedSymbols': <dynamic>[],
  };
}

Map<String, dynamic> _marketHistory({String status = 'fresh'}) {
  return {
    'provider': 'yfinance',
    'providerSymbol': 'NVDA',
    'interval': '1d',
    'range': '6M',
    'currency': 'USD',
    'adjusted': true,
    'asOf': '2026-08-08T00:00:00Z',
    'freshness': {
      'status': status,
      'asOf': '2026-08-08T00:00:00Z',
      'message': null,
    },
    'candles': [
      {
        'time': '2026-08-07T00:00:00Z',
        'open': 180,
        'high': 185,
        'low': 178,
        'close': 184,
        'volume': 12345678,
      },
    ],
    'failedSymbols': <dynamic>[],
  };
}

Map<String, dynamic> _marketMapResponse() => {
  'market': 'US',
  'asOf': '2026-06-01T17:30:00Z',
  'isOpen': true,
  'sectors': [
    {
      'name': 'Financials',
      'marketCap': 1000,
      'tiles': [
        {
          'ticker': 'BRK.B',
          'name': 'Berkshire Hathaway',
          'marketCap': 1000,
          'price': 499.5,
          'changePercent': -0.0177,
          'currency': 'USD',
        },
      ],
    },
  ],
};
