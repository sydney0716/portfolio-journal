import 'package:flutter_secure_storage/flutter_secure_storage.dart';

typedef ServerCredentials = ({String url, String token});

abstract interface class ServerCredentialsStore {
  Future<ServerCredentials?> read();
  Future<void> save(ServerCredentials credentials);
  Future<void> clear();
}

class SecureServerCredentialsStore implements ServerCredentialsStore {
  const SecureServerCredentialsStore();

  static const _urlKey = 'server_url';
  static const _tokenKey = 'server_token';
  static const _storage = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  @override
  Future<ServerCredentials?> read() async {
    final url = await _storage.read(key: _urlKey);
    final token = await _storage.read(key: _tokenKey);
    return url == null || token == null ? null : (url: url, token: token);
  }

  @override
  Future<void> save(ServerCredentials credentials) async {
    final previous = await read();
    await _storage.delete(key: _urlKey);
    try {
      await _storage.write(key: _tokenKey, value: credentials.token);
      await _storage.write(key: _urlKey, value: credentials.url);
    } catch (_) {
      // Publish the URL last so an interrupted write cannot pair the old URL
      // with the new token.
      await _storage.write(key: _tokenKey, value: previous?.token);
      await _storage.write(key: _urlKey, value: previous?.url);
      rethrow;
    }
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _urlKey);
    await _storage.delete(key: _tokenKey);
  }
}
