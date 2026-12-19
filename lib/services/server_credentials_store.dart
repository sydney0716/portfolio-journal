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
  MacOSServerCredentialsStore({this._applicationSupport, this._beforeReplace});

  static const _fileName = 'server_credentials.json';
  static const _ownerReadWrite = 0x180; // 0600

  final Directory? _applicationSupport;
  final Future<void> Function()? _beforeReplace;
  final _operations = SerialOperationQueue();

  late final Directory _directory =
      _applicationSupport ?? _defaultApplicationSupport();
  late final File _file = File('${_directory.path}/$_fileName');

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
          return null;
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

  @override
  Future<void> clear() => _operations.run(() async {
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
