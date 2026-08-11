import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/app/app_configuration.dart';

void main() {
  test('defaults to local mode without configuration', () {
    final configuration = AppConfiguration.fromEnvironment(
      environment: const {},
    );

    expect(configuration.dataMode, PortfolioDataMode.local);
    expect(configuration.serverUrl, isNull);
    expect(configuration.serverToken, isNull);
  });

  test('accepts HTTPS server configuration with a runtime token', () {
    final configuration = AppConfiguration.fromValues(
      dataMode: 'server',
      serverUrl: 'https://portfolio.example.test/api',
      serverToken: 'private-token',
    );

    expect(configuration.dataMode, PortfolioDataMode.server);
    expect(
      configuration.serverUrl,
      Uri.parse('https://portfolio.example.test/api'),
    );
  });

  test('reads renamed runtime environment and legacy fallbacks', () {
    final configuration = AppConfiguration.fromEnvironment(
      environment: const {
        'PORTFOLIO_JOURNAL_DATA_MODE': 'server',
        'PORTFOLIO_JOURNAL_SERVER_URL': 'https://portfolio.example.test',
        'PORTFOLIO_JOURNAL_SERVER_TOKEN': 'private-token',
      },
    );
    expect(configuration.dataMode, PortfolioDataMode.server);
    expect(
      configuration.serverUrl,
      Uri.parse('https://portfolio.example.test'),
    );

    final legacyConfiguration = AppConfiguration.fromEnvironment(
      environment: const {
        'MYFINANCE_DATA_MODE': 'server',
        'MYFINANCE_SERVER_URL': 'https://legacy.example.test',
        'MYFINANCE_SERVER_TOKEN': 'private-token',
      },
    );
    expect(legacyConfiguration.dataMode, PortfolioDataMode.server);
    expect(
      legacyConfiguration.serverUrl,
      Uri.parse('https://legacy.example.test'),
    );
  });

  test('accepts HTTP only for loopback development', () {
    expect(
      AppConfiguration.fromValues(
        dataMode: 'server',
        serverUrl: 'http://127.0.0.1:8080',
        serverToken: 'private-token',
      ).dataMode,
      PortfolioDataMode.server,
    );
    expect(
      () => AppConfiguration.fromValues(
        dataMode: 'server',
        serverUrl: 'http://portfolio.example.test',
        serverToken: 'private-token',
      ),
      throwsArgumentError,
    );
  });

  test('rejects credentials embedded in the server URL', () {
    expect(
      () => AppConfiguration.fromValues(
        dataMode: 'server',
        serverUrl: 'https://user:password@portfolio.example.test',
        serverToken: 'private-token',
      ),
      throwsArgumentError,
    );
  });

  test('server mode requires URL and runtime credential', () {
    expect(
      () => AppConfiguration.fromValues(dataMode: 'server'),
      throwsArgumentError,
    );
    expect(
      () => AppConfiguration.fromValues(
        dataMode: 'server',
        serverUrl: 'https://portfolio.example.test',
      ),
      throwsStateError,
    );
  });
}
