import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/transaction_record.dart';
import 'package:portfolio_journal/services/portfolio_server_client.dart';

void main() {
  test(
    'requests both brokers together and reads independent histories',
    () async {
      final transport = _BrokerTransport([_history('toss'), _history('kis')]);
      final histories = await _client(transport).fetchBrokerRecords();
      expect(transport.method, 'POST');
      expect(transport.uri.path, '/api/v1/brokers/records');
      expect(
        transport.request.headers.value('authorization'),
        'Bearer test-token',
      );
      expect(jsonDecode(transport.request.body), {
        'brokers': ['toss', 'kis'],
      });
      expect(histories.keys, [Broker.toss, Broker.kis]);
      expect(histories[Broker.toss]!.records, isEmpty);
      expect(histories[Broker.kis]!.records, isEmpty);
      expect(histories[Broker.kis]!.holdings.single, (
        ticker: '012340',
        market: 'KR',
        quantity: 3.0,
      ));
    },
  );

  test('ignores absent or malformed skip counts in broker histories', () async {
    final toss = _history('toss')..remove('skippedUnsettled');
    final kis = _history('kis')..['skippedStockDividend'] = 'unavailable';
    final histories = await _client(
      _BrokerTransport([toss, kis]),
    ).fetchBrokerRecords();
    expect(histories.keys, [Broker.toss, Broker.kis]);
  });

  test('a broker failure rejects even a successful sibling history', () async {
    final transport = _BrokerTransport([
      _history('toss'),
      {'broker': 'kis', 'error': 'unavailable'},
    ]);
    await expectLater(
      _client(transport).fetchBrokerRecords(),
      throwsA(
        isA<PortfolioServerException>().having(
          (error) => error.message,
          'message',
          contains('KIS'),
        ),
      ),
    );
  });

  test(
    'an unconfigured broker permits the configured broker to sync',
    () async {
      final transport = _BrokerTransport([
        {'broker': 'toss', 'error': 'not-configured'},
        _history('kis'),
      ]);
      final histories = await _client(transport).fetchBrokerRecords();
      expect(histories.keys, [Broker.kis]);
    },
  );
}

HttpPortfolioServerClient _client(HttpClient transport) =>
    HttpPortfolioServerClient(
      baseUrl: Uri.parse('https://portfolio.example.test/api'),
      bearerToken: 'test-token',
      httpClient: transport,
    );

Map<String, dynamic> _history(String broker) => {
  'broker': broker,
  'records': [],
  'holdings': [
    {'symbol': '012340', 'marketCountry': 'KR', 'quantity': 3},
  ],
  'skippedUnsettled': 0,
  'skippedCancellation': 0,
  'skippedStockDividend': broker == 'kis' ? 2 : 0,
  'fetchedAt': '2026-08-15T00:00:00Z',
};

class _BrokerTransport extends Fake implements HttpClient {
  _BrokerTransport(Object payload) : request = _Request(payload);

  final _Request request;
  late String method;
  late Uri uri;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    this.method = method;
    uri = url;
    return request;
  }
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.payload);
  final Object payload;
  String body = '';

  @override
  bool followRedirects = true;

  @override
  final HttpHeaders headers = _Headers();

  @override
  void write(Object? object) => body = object.toString();

  @override
  Future<HttpClientResponse> close() async => _Response(payload);
}

class _Headers extends Fake implements HttpHeaders {
  final values = <String, String>{};

  @override
  ContentType? contentType;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = value.toString();
  }

  @override
  String? value(String name) => values[name.toLowerCase()];
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.payload);
  final Object payload;

  @override
  final int statusCode = HttpStatus.ok;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(utf8.encode(jsonEncode(payload))).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
