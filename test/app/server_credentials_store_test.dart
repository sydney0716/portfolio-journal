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
}
