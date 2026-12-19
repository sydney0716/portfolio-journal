import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'serial_operation_queue.dart';

typedef ServerCredentials = ({String url, String token});

abstract interface class ServerCredentialsStore {
  Future<ServerCredentials?> read();
  Future<void> save(ServerCredentials credentials);
  Future<void> clear();
}

class MacOSServerCredentialsStore implements ServerCredentialsStore {
  MacOSServerCredentialsStore({
    this._applicationSupport,
    this._keychain = const SecureServerCredentialsStore(),
    this._beforeReplace,
  });

  static const _fileName = 'server_credentials.json';
  static const _ownerReadWrite = 0x180; // 0600

  final Directory? _applicationSupport;
  final ServerCredentialsStore _keychain;
  final Future<void> Function()? _beforeReplace;
  final _operations = SerialOperationQueue();
  bool _migrationAttempted = false;

  late final Directory _directory =
      _applicationSupport ?? _defaultApplicationSupport();
  late final File _file = File('${_directory.path}/$_fileName');
  late final File _migrationMarker = File('${_file.path}.keychain-checked');

  static Directory _defaultApplicationSupport() {
    final home = Platform.environment['HOME']?.trim();
    if (home == null || home.isEmpty) {
      throw const FileSystemException('Application Support is unavailable.');
    }
    return Directory(
      '$home/Library/Application Support/com.portfoliojournal.app',
    );
  }

  @override
  Future<ServerCredentials?> read() => _operations.run(() async {
    try {
      switch (await FileSystemEntity.type(_file.path, followLinks: false)) {
        case FileSystemEntityType.notFound:
          return await _migrate();
        case FileSystemEntityType.file:
          final stat = await _file.stat();
          if ((stat.mode & 0xFFF & ~_ownerReadWrite) != 0) {
            await _restrictPermissions(_file);
          }
          final document = jsonDecode(await _file.readAsString());
          if (document case {
            'url': final String url,
            'token': final String token,
          } when url.trim().isNotEmpty && token.trim().isNotEmpty) {
            return (url: url, token: token);
          }
          return null;
        default:
          return null;
      }
    } on FileSystemException {
      return null;
    } on ProcessException {
      return null;
    } on FormatException {
      return null;
    }
  });

  Future<ServerCredentials?> _migrate() async {
    if (_migrationAttempted || await _migrationMarker.exists()) return null;
    _migrationAttempted = true;
    ServerCredentials? credentials;
    try {
      credentials = await _keychain.read();
    } catch (_) {
      // Keychain access can be refused after the app is rebuilt.
    }
    if (credentials == null ||
        credentials.url.trim().isEmpty ||
        credentials.token.trim().isEmpty) {
      await _markMigrationChecked();
      return null;
    }

    await _write(credentials);
    try {
      await _markMigrationChecked();
      await _keychain.clear();
    } catch (_) {
      // The file is committed. A cleanup failure must not block startup.
    }
    return credentials;
  }

  @override
  Future<void> save(ServerCredentials credentials) =>
      _operations.run(() => _write(credentials));

  Future<void> _write(ServerCredentials credentials) async {
    await _directory.create(recursive: true);
    final temporaryDirectory = await _directory.createTemp('.credentials-');
    try {
      final temporary = await File(
        '${temporaryDirectory.path}/$_fileName',
      ).create();
      await _restrictPermissions(temporary);
      await temporary.writeAsString(
        jsonEncode({'url': credentials.url, 'token': credentials.token}),
        flush: true,
      );
      await _beforeReplace?.call();
      await temporary.rename(_file.path);
    } finally {
      await temporaryDirectory.delete(recursive: true);
    }
  }

  static Future<void> _restrictPermissions(File file) async {
    final result = await Process.run('/bin/chmod', ['0600', file.path]);
    if (result.exitCode != 0) {
      throw const FileSystemException(
        'Could not restrict credential permissions.',
      );
    }
  }

  Future<void> _markMigrationChecked() async {
    await _directory.create(recursive: true);
    await _migrationMarker.create();
  }

  @override
  Future<void> clear() => _operations.run(() async {
    // Keep a later launch from restoring credentials that were cleared.
    await _markMigrationChecked();
    if (await _file.exists()) await _file.delete();
  });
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
