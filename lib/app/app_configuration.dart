import 'dart:io';

class AppConfiguration {
  const AppConfiguration._({
    required this.serverUrl,
    required this.serverToken,
  });

  static AppConfiguration? fromEnvironment({Map<String, String>? environment}) {
    final values = environment ?? Platform.environment;
    final url = values['PORTFOLIO_JOURNAL_SERVER_URL'];
    final token = values['PORTFOLIO_JOURNAL_SERVER_TOKEN'];
    if (url == null ||
        url.trim().isEmpty ||
        token == null ||
        token.trim().isEmpty) {
      return null;
    }
    return AppConfiguration.fromValues(serverUrl: url, serverToken: token);
  }

  factory AppConfiguration.fromValues({
    String? serverUrl,
    String? serverToken,
  }) {
    final url = Uri.tryParse(serverUrl?.trim() ?? '');
    if (url == null ||
        !url.hasScheme ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.hasQuery ||
        url.hasFragment) {
      throw ArgumentError(
        'Enter an absolute server URL without credentials, a query, or a fragment.',
      );
    }
    final isLoopback =
        url.host == 'localhost' || url.host == '127.0.0.1' || url.host == '::1';
    if (url.scheme != 'https' && !(url.scheme == 'http' && isLoopback)) {
      throw ArgumentError('Use HTTPS, except for an HTTP loopback server.');
    }

    final token = serverToken?.trim() ?? '';
    if (token.isEmpty) throw StateError('Enter a token.');
    if (token.codeUnits.any((unit) => unit < 0x20 || unit >= 0x7f)) {
      throw ArgumentError('The token contains unsupported characters.');
    }

    return AppConfiguration._(serverUrl: url, serverToken: token);
  }

  final Uri serverUrl;
  final String serverToken;
}
