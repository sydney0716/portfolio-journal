import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/services/server_credentials_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  const store = SecureServerCredentialsStore();
  const old = (url: 'https://old.example.test', token: 'old-token');
  const replacement = (url: 'https://new.example.test', token: 'new-token');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Map<String, String> storage;
  late bool rejectNewUrl;

  setUp(() {
    storage = {};
    rejectNewUrl = false;
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final key = call.arguments['key'] as String;
      final options = call.arguments['options'] as Map;
      expect(options['usesDataProtectionKeychain'], 'false');
      switch (call.method) {
        case 'read':
          return storage[key];
        case 'delete':
          storage.remove(key);
        case 'write':
          final value = call.arguments['value'] as String;
          if (rejectNewUrl && key == 'server_url' && value == replacement.url) {
            throw PlatformException(code: 'write-failed');
          }
          storage[key] = value;
        default:
          throw MissingPluginException(call.method);
      }
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test(
    'uses stable keys, ignores incomplete pairs, and clears both keys',
    () async {
      storage['server_token'] = old.token;
      expect(await store.read(), isNull);
      await store.save(replacement);
      expect(storage, {
        'server_url': replacement.url,
        'server_token': replacement.token,
      });
      expect(await store.read(), replacement);
      await store.clear();
      expect(storage, isEmpty);
    },
  );

  test('restores the previous pair after a credential write fails', () async {
    await store.save(old);
    rejectNewUrl = true;
    await expectLater(
      store.save(replacement),
      throwsA(isA<PlatformException>()),
    );
    expect(await store.read(), old);
  });

  group('macOS file store', () {
    late Directory directory;
    late File file;
    late _FakeKeychain keychain;

    MacOSServerCredentialsStore open({
      Future<void> Function()? beforeReplace,
    }) => MacOSServerCredentialsStore(
      applicationSupport: directory,
      keychain: keychain,
      beforeReplace: beforeReplace,
    );

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('credentials_test_');
      file = File('${directory.path}/server_credentials.json');
      keychain = _FakeKeychain();
      addTearDown(() => directory.delete(recursive: true));
    });

    test('saves an owner-only pair, fixes widened mode, and clears', () async {
      await open().save(old);
      expect((await file.stat()).mode & 0xFFF, 0x180);
      expect(await open().read() == old, isTrue);
      expect(
        (await Process.run('/bin/chmod', ['0644', file.path])).exitCode,
        0,
      );
      expect(await open().read() == old, isTrue);
      expect((await file.stat()).mode & 0xFFF, 0x180);

      await open().clear();
      expect(await file.exists(), isFalse);
      expect(await open().read(), isNull);
      expect(keychain.reads, 0);
    });

    test('missing, invalid, and unreadable credentials return null', () async {
      final store = open();
      expect(await store.read(), isNull);
      for (final contents in ['', '{', '[]', '{"url":42,"token":null}']) {
        await file.writeAsString(contents);
        expect(await open().read(), isNull);
      }
      await file.writeAsBytes([0xFF]);
      expect(await open().read(), isNull);
      await store.save(old);
      expect(
        (await Process.run('/bin/chmod', ['0000', file.path])).exitCode,
        0,
      );
      expect(await open().read(), isNull);
      expect(keychain.reads, 1);
    });

    test('a failed replacement keeps the old pair after reopening', () async {
      await open().save(old);
      final interrupted = open(
        beforeReplace: () async {
          final staging = await directory
              .list()
              .where((entry) => entry is Directory)
              .single;
          final staged = File('${staging.path}/server_credentials.json');
          expect((await staged.stat()).mode & 0xFFF, 0x180);
          throw StateError('Interrupted before rename.');
        },
      );
      await expectLater(interrupted.save(replacement), throwsStateError);
      expect(await open().read() == old, isTrue);
      expect(await directory.list().length, 1);
    });

    test('commits the migrated pair before clearing Keychain once', () async {
      keychain.credentials = old;
      keychain.onClear = () async {
        expect(await open().read() == old, isTrue);
        expect((await file.stat()).mode & 0xFFF, 0x180);
      };
      expect(await open().read() == old, isTrue);
      expect(await open().read() == old, isTrue);
      expect(keychain.reads, 1);
      expect(keychain.clears, 1);

      await open().clear();
      expect(await open().read(), isNull);
      expect(keychain.reads, 1);
    });

    test('a refused Keychain read returns null and is not repeated', () async {
      keychain.refuse = true;
      expect(await open().read(), isNull);
      expect(await open().read(), isNull);
      expect(keychain.reads, 1);
      expect(keychain.clears, 0);
      expect(await file.exists(), isFalse);
    });

    test(
      'a failed migration write leaves Keychain available for retry',
      () async {
        keychain.credentials = old;
        final interrupted = open(
          beforeReplace: () async =>
              throw const FileSystemException('Interrupted.'),
        );
        expect(await interrupted.read(), isNull);
        expect(keychain.clears, 0);
        expect(await file.exists(), isFalse);
        expect(await open().read() == old, isTrue);
        expect(keychain.clears, 1);
      },
    );
  });
}

class _FakeKeychain implements ServerCredentialsStore {
  ServerCredentials? credentials;
  Future<void> Function()? onClear;
  bool refuse = false;
  int reads = 0;
  int clears = 0;

  @override
  Future<ServerCredentials?> read() async {
    reads++;
    if (refuse) throw PlatformException(code: 'access-denied');
    return credentials;
  }

  @override
  Future<void> clear() async {
    await onClear?.call();
    clears++;
    credentials = null;
  }

  @override
  Future<void> save(ServerCredentials credentials) async =>
      this.credentials = credentials;
}
