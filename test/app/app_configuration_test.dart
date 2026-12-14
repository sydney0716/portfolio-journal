import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/app/app_configuration.dart';

void main() {
  test('requires both runtime environment values for an override', () {
    for (final environment in <Map<String, String>>[
      {},
      {'PORTFOLIO_JOURNAL_SERVER_URL': 'https://portfolio.example.test'},
      {'PORTFOLIO_JOURNAL_SERVER_TOKEN': 'private-token'},
      {
        'PORTFOLIO_JOURNAL_SERVER_URL': 'https://portfolio.example.test',
        'PORTFOLIO_JOURNAL_SERVER_TOKEN': '  ',
      },
    ]) {
      expect(
        AppConfiguration.fromEnvironment(environment: environment),
        isNull,
      );
    }
  });

  test('reads and trims the runtime environment values', () {
    final configuration = AppConfiguration.fromEnvironment(
      environment: const {
        'PORTFOLIO_JOURNAL_SERVER_URL': ' https://portfolio.example.test/api ',
        'PORTFOLIO_JOURNAL_SERVER_TOKEN': ' private-token ',
      },
    )!;
    expect(
      configuration.serverUrl,
      Uri.parse('https://portfolio.example.test/api'),
    );
    expect(configuration.serverToken, 'private-token');
  });

  test('accepts HTTP only for loopback development', () {
    for (final host in ['localhost', '127.0.0.1', '[::1]']) {
      final url = 'http://$host:8080';
      expect(
        AppConfiguration.fromValues(
          serverUrl: url,
          serverToken: 'private-token',
        ).serverUrl,
        Uri.parse(url),
      );
    }
    expect(
      () => AppConfiguration.fromValues(
        serverUrl: 'http://portfolio.example.test',
        serverToken: 'private-token',
      ),
      throwsArgumentError,
    );
  });

  test('rejects invalid URLs without echoing the input', () {
    for (final url in [
      'portfolio.example.test',
      'https://user:password@portfolio.example.test',
      'https://portfolio.example.test?token=password',
      'https://portfolio.example.test#password',
    ]) {
      expect(
        () => AppConfiguration.fromValues(
          serverUrl: url,
          serverToken: 'private-token',
        ),
        throwsA(
          isA<ArgumentError>().having(
            (error) => error.toString(),
            'message',
            isNot(contains(url)),
          ),
        ),
      );
    }
  });

  test('rejects unsupported header characters without echoing the token', () {
    expect(
      () => AppConfiguration.fromValues(
        serverUrl: 'https://portfolio.example.test',
        serverToken: 'private\ntoken',
      ),
      throwsA(
        isA<ArgumentError>().having(
          (error) => error.message,
          'message',
          'The token contains unsupported characters.',
        ),
      ),
    );
  });

  test('requires a non-empty token', () {
    expect(
      () => AppConfiguration.fromValues(
        serverUrl: 'https://portfolio.example.test',
        serverToken: ' ',
      ),
      throwsStateError,
    );
  });
}
