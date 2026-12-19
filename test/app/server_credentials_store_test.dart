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

    MacOSServerCredentialsStore open({
      Future<void> Function()? beforeReplace,
    }) => MacOSServerCredentialsStore(
      applicationSupport: directory,
      beforeReplace: beforeReplace,
    );

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('credentials_test_');
      file = File('${directory.path}/server_credentials.json');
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
      expect(await directory.list().isEmpty, isTrue);
    });

    test('invalid and unreadable credentials return null', () async {
      final store = open();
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

    test('missing credentials leave storage untouched across opens', () async {
      final secureStorageCalls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        secureStorageCalls.add(call.method);
        return null;
      });
      final absentDirectory = Directory(
        '${directory.path}/Application Support',
      );
      final store = MacOSServerCredentialsStore(
        applicationSupport: absentDirectory,
      );

      expect(await store.read(), isNull);
      await store.clear();
      expect(
        await MacOSServerCredentialsStore(
          applicationSupport: absentDirectory,
        ).read(),
        isNull,
      );
      expect(await absentDirectory.exists(), isFalse);
      expect(secureStorageCalls, isEmpty);
    });
  });
}
