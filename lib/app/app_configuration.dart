import 'dart:io';

enum PortfolioDataMode { local, server }

class AppConfiguration {
  const AppConfiguration._({
    required this.dataMode,
    this.serverUrl,
    this.serverToken,
  });

  factory AppConfiguration.fromEnvironment({Map<String, String>? environment}) {
    final values = environment ?? Platform.environment;
    const dartDataMode = String.fromEnvironment('PORTFOLIO_JOURNAL_DATA_MODE');
    const dartServerUrl = String.fromEnvironment(
      'PORTFOLIO_JOURNAL_SERVER_URL',
    );
    return AppConfiguration.fromValues(
      dataMode:
          values['PORTFOLIO_JOURNAL_DATA_MODE'] ??
          _nonEmpty(dartDataMode) ??
          'local',
      serverUrl:
          values['PORTFOLIO_JOURNAL_SERVER_URL'] ?? _nonEmpty(dartServerUrl),
      serverToken: values['PORTFOLIO_JOURNAL_SERVER_TOKEN'],
    );
  }

  factory AppConfiguration.fromValues({
    String dataMode = 'local',
    String? serverUrl,
    String? serverToken,
  }) {
    final normalizedMode = dataMode.trim().toLowerCase();
    if (normalizedMode == 'local') {
      return const AppConfiguration._(dataMode: PortfolioDataMode.local);
    }
    if (normalizedMode != 'server') {
      throw ArgumentError.value(
        dataMode,
        'dataMode',
        'Use "local" or "server".',
      );
    }

    final urlText = serverUrl?.trim() ?? '';
    final url = Uri.tryParse(urlText);
    if (url == null ||
        !url.hasScheme ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.hasQuery ||
        url.hasFragment) {
      throw ArgumentError.value(
        serverUrl,
        'serverUrl',
        'Server mode requires an absolute URL without a query or fragment.',
      );
    }
    final isLoopback =
        url.host == 'localhost' || url.host == '127.0.0.1' || url.host == '::1';
    if (url.scheme != 'https' && !(url.scheme == 'http' && isLoopback)) {
      throw ArgumentError.value(
        serverUrl,
        'serverUrl',
        'Use HTTPS, except for an HTTP loopback development server.',
      );
    }

    final token = serverToken?.trim() ?? '';
    if (token.isEmpty) {
      throw StateError(
        'Set PORTFOLIO_JOURNAL_SERVER_TOKEN at runtime when using server mode.',
      );
    }

    return AppConfiguration._(
      dataMode: PortfolioDataMode.server,
      serverUrl: url,
      serverToken: token,
    );
  }

  final PortfolioDataMode dataMode;
  final Uri? serverUrl;
  final String? serverToken;

  static String? _nonEmpty(String value) {
    final normalized = value.trim();
    if (normalized.isNotEmpty) return normalized;
    return null;
  }
}
