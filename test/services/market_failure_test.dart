import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/services/market_data_service.dart';
import 'package:portfolio_journal/services/portfolio_server_client.dart';

const _stock = Asset(
  ticker: 'AAPL',
  name: 'Apple',
  type: AssetType.stock,
  market: 'US',
  sector: 'Technology',
  currency: 'USD',
);
const _crypto = Asset(
  ticker: 'BTC',
  name: 'Bitcoin',
  type: AssetType.crypto,
  market: 'Upbit',
  sector: 'Crypto',
  currency: 'KRW',
);

void main() {
  for (final method in ['GET', 'PUT']) {
    test(
      '$method body stalls after headers are classified as transport failure',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final pending = <HttpResponse>[];
        final subscription = server.listen((request) async {
          pending.add(request.response);
          request.response.headers.contentType = ContentType.json;
          request.response.write('{"serverId":');
          await request.response.flush();
        });
        final client = HttpPortfolioServerClient(
          baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
          bearerToken: 'synthetic',
          timeout: const Duration(milliseconds: 40),
        );
        addTearDown(() async {
          client.close();
          for (final response in pending) {
            unawaited(response.close().catchError((Object _) {}));
          }
          await subscription.cancel();
          await server.close(force: true);
        });
        final operation = method == 'GET'
            ? client.fetchState()
            : client.replaceState(
                expectedRevision: 0,
                ledger: {},
                idempotencyKey: 'synthetic',
              );
        await expectLater(
          operation,
          throwsA(isA<PortfolioServerTransportException>()),
        );
      },
    );
  }
  test('unknown provider observation timestamp remains unknown', () {
    final response = PortfolioServerMarketSnapshot.fromJson({
      'provider': 'test',
      'asOf': null,
      'fetchedAt': '2026-11-03T00:00:00Z',
      'quotes': [
        {'symbol': 'AAPL', 'price': 100, 'currency': 'USD', 'marketTime': null},
      ],
      'exchangeRates': {'KRW': 1, 'USD': 1400},
      'indicators': [],
      'failedSymbols': [],
    });
    expect(response.asOf, isNull);
    expect(response.quotes.single.marketTime, isNull);
  });
  for (final cryptoFails in [true, false]) {
    for (final failedProviderFirst in [true, false]) {
      test(
        'partial provider success cryptoFails=$cryptoFails earlyFailure=$failedProviderFirst',
        () async {
          final service = CompositeMarketDataService(
            upbit: _Upbit(
              fails: cryptoFails,
              delay: failedProviderFirst == cryptoFails
                  ? Duration.zero
                  : const Duration(milliseconds: 20),
            ),
            securitiesAndFx: _Securities(
              fails: !cryptoFails,
              delay: failedProviderFirst != cryptoFails
                  ? Duration.zero
                  : const Duration(milliseconds: 20),
            ),
          );
          final result = await service.fetchSnapshot([
            _stock,
            _crypto,
          ], includeIndices: true);
          expect(result.providerFailures, hasLength(1));
          expect(
            result.quotes.containsKey(cryptoFails ? 'AAPL' : 'BTC'),
            isTrue,
          );
          expect(
            result.quotes.containsKey(cryptoFails ? 'BTC' : 'AAPL'),
            isFalse,
          );
          service.close();
        },
      );
    }
  }
  test('error response body stall is also a transport failure', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = HttpPortfolioServerClient(
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
      bearerToken: 'synthetic',
      timeout: const Duration(milliseconds: 40),
    );
    final subscription = server.listen((request) async {
      request.response.statusCode = 503;
      request.response.write(jsonEncode({'error': 'unavailable'}));
      await request.response.flush();
    });
    addTearDown(() async {
      client.close();
      await subscription.cancel();
      await server.close(force: true);
    });
    await expectLater(
      client.fetchState(),
      throwsA(isA<PortfolioServerTransportException>()),
    );
  });
}

class _Upbit extends UpbitMarketDataService {
  _Upbit({required this.fails, required this.delay});
  final bool fails;
  final Duration delay;
  @override
  Future<MarketDataSnapshot> fetchSnapshot(
    Iterable<Asset> assets, {
    bool includeExchangeRates = true,
    bool includeIndices = false,
  }) async {
    await Future<void>.delayed(delay);
    if (fails) throw const MarketDataException('synthetic');
    return const MarketDataSnapshot(
      quotes: {
        'KRW-BTC': MarketQuote(symbol: 'KRW-BTC', price: 10, currency: 'KRW'),
      },
      exchangeRates: {},
      source: 'upbit',
    );
  }
}

class _Securities extends MarketDataService {
  _Securities({required this.fails, required this.delay});
  final bool fails;
  final Duration delay;
  @override
  Future<MarketDataSnapshot> fetchSnapshot(
    Iterable<Asset> assets, {
    bool includeExchangeRates = true,
    bool includeIndices = false,
  }) async {
    await Future<void>.delayed(delay);
    if (fails) throw const MarketDataException('synthetic');
    return const MarketDataSnapshot(
      quotes: {'AAPL': MarketQuote(symbol: 'AAPL', price: 100)},
      exchangeRates: {'KRW': 1, 'USD': 1400},
      source: 'server',
    );
  }

  @override
  Future<AssetPriceHistory> fetchHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) async => AssetPriceHistory.unavailable(asset: asset, range: range);
}
