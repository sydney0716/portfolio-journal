import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/app/app_configuration.dart';
import 'package:portfolio_journal/app/investment_app.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/investment_repository.dart';
import 'package:portfolio_journal/repositories/local_json_investment_repository.dart';
import 'package:portfolio_journal/repositories/server_backed_investment_repository.dart';
import 'package:portfolio_journal/screens/app_shell.dart';
import 'package:portfolio_journal/screens/connect_screen.dart';
import 'package:portfolio_journal/services/display_preferences_store.dart';
import 'package:portfolio_journal/services/portfolio_server_client.dart';
import 'package:portfolio_journal/services/server_credentials_store.dart';

import '../support/memory_refresh_preferences_store.dart';
import '../support/memory_server_credentials_store.dart';
import '../support/mock_investment_repository.dart';

const _saved = (url: 'https://saved.example.test', token: 'saved-token');
const _new = (url: 'https://new.example.test', token: 'new-private-token');
const _offline = PortfolioServerTransportException('Connection failed.');

void main() {
  late Directory directory;
  late _FakeServer client;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('investment_app_test_');
    final source = await LocalJsonInvestmentRepository.open(
      storageFile: File('${directory.path}/fixture.json'),
    );
    client = _FakeServer(source.exportLedgerDocument());
    source.close();
    addTearDown(() => directory.delete(recursive: true));
  });

  testWidgets('first launch shows Connect with an obscured token', (
    tester,
  ) async {
    final harness = _Harness(tester, directory, client);
    await harness.start();
    expect(find.byType(ConnectScreen), findsOneWidget);
    expect(find.text('Server URL'), findsOneWidget);
    expect(find.text('Token'), findsOneWidget);
    expect(tester.widget<TextField>(_token).obscureText, isTrue);
    expect(client.fetches, 0);
  });

  testWidgets('validates the URL before contacting the server', (tester) async {
    final harness = _Harness(tester, directory, client);
    await harness.start();
    await harness.connect((url: 'http://new.example.test', token: _new.token));
    expect(
      find.text('Use HTTPS, except for an HTTP loopback server.'),
      findsOneWidget,
    );
    expect(harness.store.saves, 0);
    expect(client.fetches, 0);
  });

  testWidgets('Connect saves both values and a new launch uses them', (
    tester,
  ) async {
    final harness = _Harness(tester, directory, client);
    await harness.start();
    await harness.connect(_new);
    expect(harness.store.credentials, _new);
    expect(harness.store.saves, 1);
    expect(find.byType(AppShell), findsOneWidget);
    await harness.start();
    expect(client.baseUrl.toString(), _new.url);
    expect(harness.configuration?.serverToken, _new.token);
    expect(harness.store.saves, 1);
    expect(find.byType(AppShell), findsOneWidget);
  });

  for (final (label, failure, message) in [
    (
      '401',
      const PortfolioServerException('Unauthorized.', statusCode: 401),
      'Token was rejected.',
    ),
    (
      '403',
      const PortfolioServerException('Forbidden.', statusCode: 403),
      'Token was rejected.',
    ),
    ('transport', _offline, 'Server not reachable.'),
    ('404', null, 'The server has no portfolio yet.'),
    (
      'other error',
      const PortfolioServerException('Unexpected new-private-token.'),
      'Unexpected [redacted].',
    ),
  ]) {
    testWidgets('Connect shows the $label message and saves nothing', (
      tester,
    ) async {
      client.error = failure;
      client.initialized = failure != null;
      final harness = _Harness(tester, directory, client);
      await harness.start();
      await harness.connect(_new);
      expect(find.text(message), findsOneWidget);
      expect(find.byType(AppShell), findsNothing);
      expect(harness.store.saves, 0);
      expect(harness.store.credentials, isNull);
      expect(client.writes, 0);
    });
  }

  testWidgets('offline startup without a cache can retry and change server', (
    tester,
  ) async {
    client.error = _offline;
    final harness = _Harness(tester, directory, client, saved: _saved);
    await harness.start();
    expect(find.text('Server not reachable.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await harness.settle();
    expect(client.fetches, 2);

    await tester.tap(find.text('Change server'));
    await harness.settle();
    expect(harness.fieldValue(_url), _saved.url);
    expect(harness.fieldValue(_token), isEmpty);

    await harness.connect(_new);
    expect(harness.store.credentials, _saved);
    expect(harness.store.saves, 0);

    client.error = null;
    await harness.connect(_new);
    expect(find.byType(AppShell), findsOneWidget);
    expect(harness.store.credentials, _new);
    expect(harness.store.saves, 1);
  });

  testWidgets('saved credentials open a read-only cache on 5xx', (
    tester,
  ) async {
    final harness = _Harness(tester, directory, client, saved: _saved);
    await harness.start();
    expect(find.byType(AppShell), findsOneWidget);

    client.error = const PortfolioServerException(
      'Unavailable.',
      statusCode: 503,
    );
    await harness.start();
    final shell = tester.widget<AppShell>(find.byType(AppShell));
    expect(shell.repository.storageStatus.isReadOnlyCache, isTrue);
    expect(harness.store.saves, 0);
  });

  testWidgets(
    'saved credentials rejected with a matching cache return to Connect',
    (tester) async {
      final harness = _Harness(tester, directory, client, saved: _saved);
      await harness.start();
      client.error = const PortfolioServerException(
        'Unauthorized.',
        statusCode: 401,
      );
      await harness.start();
      expect(find.text('Token was rejected.'), findsOneWidget);
      expect(harness.fieldValue(_url), _saved.url);
      expect(harness.fieldValue(_token), isEmpty);
      expect(harness.store.credentials, _saved);

      client.error = _offline;
      await harness.connect((url: _saved.url, token: _new.token));
      expect(find.text('Server not reachable.'), findsOneWidget);
      expect(harness.store.credentials, _saved);
      expect(harness.store.saves, 0);
    },
  );

  testWidgets('Change server keeps the previous server cache and local ledger', (
    tester,
  ) async {
    final localLedger = File('${directory.path}/investment_data_v1.json')
      ..writeAsStringSync('Existing local ledger');
    final harness = _Harness(tester, directory, client, saved: _saved);
    // Seed the legacy cache pair produced by previous app versions.
    await tester.runAsync(() async {
      client.baseUrl = Uri.parse(_saved.url);
      final repository = await ServerBackedInvestmentRepository.open(
        client: client,
        cacheFile: File(
          '${directory.path}/${ServerBackedInvestmentRepository.cacheFileName}',
        ),
      );
      repository.close();
    });

    client.error = const PortfolioServerException(
      'Unauthorized.',
      statusCode: 401,
    );
    await harness.start();
    client.error = null;
    await harness.connect(_new);
    expect(harness.store.credentials, _new);
    expect(find.byType(AppShell), findsOneWidget);

    client.error = _offline;
    await harness.start();
    expect(
      tester
          .widget<AppShell>(find.byType(AppShell))
          .repository
          .storageStatus
          .isReadOnlyCache,
      isTrue,
    );
    await harness.store.save(_saved);
    await harness.start();
    expect(
      tester
          .widget<AppShell>(find.byType(AppShell))
          .repository
          .storageStatus
          .isReadOnlyCache,
      isTrue,
    );
    expect(localLedger.readAsStringSync(), 'Existing local ledger');
  });

  testWidgets(
    'Settings reopens against the new server after saving credentials',
    (tester) async {
      final harness = _Harness(tester, directory, client, saved: _saved);
      await harness.start();
      final originalRepository = harness.repository;
      await harness.changeServer(_saved);
      await harness.connect(_new, changingServer: true);

      expect(find.byType(ConnectScreen), findsNothing);
      expect(harness.repository, isNot(same(originalRepository)));
      expect(harness.store.credentials, _new);
      expect(harness.store.saves, 1);
      await harness.changeServer(_new);
      await tester.tap(find.text('Cancel'));
      await harness.settle();

      client.error = _offline;
      await harness.start();
      expect(harness.repository.storageStatus.isReadOnlyCache, isTrue);
      await harness.store.save(_saved);
      await harness.start();
      expect(harness.repository.storageStatus.isReadOnlyCache, isTrue);
    },
  );

  testWidgets('cancelling and failed changes keep the Settings session', (
    tester,
  ) async {
    final harness = _Harness(tester, directory, client, saved: _saved);
    await harness.start();
    final originalRepository = harness.repository;

    await harness.changeServer(_saved);
    final fetches = client.fetches;
    await tester.tap(find.text('Cancel'));
    await harness.settle();
    expect(client.fetches, fetches);
    expect(harness.repository, same(originalRepository));
    expect(find.text(Uri.parse(_saved.url).host), findsOneWidget);

    await tester.tap(find.text('Change server'));
    await harness.settle();
    client.error = const PortfolioServerException(
      'Unauthorized.',
      statusCode: 401,
    );
    await harness.connect(_new, changingServer: true);
    expect(find.text('Token was rejected.'), findsOneWidget);
    expect(harness.store.credentials, _saved);
    expect(harness.store.saves, 0);
    await tester.tap(find.text('Cancel'));
    await harness.settle();
    expect(harness.repository, same(originalRepository));
    expect(find.text(Uri.parse(_saved.url).host), findsOneWidget);
    expect(client.writes, 0);
  });

  testWidgets('Settings can replace only the token for the same server URL', (
    tester,
  ) async {
    final harness = _Harness(tester, directory, client, saved: _saved);
    await harness.start();
    final originalRepository = harness.repository;
    await harness.changeServer(_saved);
    await harness.connect((
      url: _saved.url,
      token: _new.token,
    ), changingServer: true);

    expect(find.byType(ConnectScreen), findsNothing);
    expect(harness.repository, isNot(same(originalRepository)));
    expect(harness.store.credentials, (url: _saved.url, token: _new.token));
    expect(harness.store.saves, 1);
  });

  testWidgets('other startup errors offer Change server', (tester) async {
    client.initialized = false;
    final harness = _Harness(tester, directory, client, saved: _saved);
    await harness.start();
    expect(
      find.textContaining('Could not open investment data'),
      findsOneWidget,
    );
    expect(find.text('Change server'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('complete environment override bypasses secure storage', (
    tester,
  ) async {
    final harness = _Harness(tester, directory, client, saved: _saved);
    await harness.start(
      environment: {
        'PORTFOLIO_JOURNAL_SERVER_URL': _new.url,
        'PORTFOLIO_JOURNAL_SERVER_TOKEN': _new.token,
      },
    );
    expect(find.byType(AppShell), findsOneWidget);
    expect(client.baseUrl.toString(), _new.url);
    expect(harness.configuration?.serverToken, _new.token);
    expect(harness.store.reads, 0);
    expect(harness.store.saves, 0);
    expect(harness.store.credentials, _saved);
  });

  testWidgets('injected repository and loader take precedence', (tester) async {
    final store = MemoryServerCredentialsStore();
    final repository = MockInvestmentRepository.seeded();
    const environment = {
      'PORTFOLIO_JOURNAL_SERVER_URL': 'invalid',
      'PORTFOLIO_JOURNAL_SERVER_TOKEN': 'test-token',
    };
    for (final injectLoader in [false, true]) {
      await tester.pumpWidget(
        InvestmentApp(
          key: ValueKey(injectLoader),
          repository: injectLoader ? null : repository,
          repositoryLoader: injectLoader ? () async => repository : null,
          environment: environment,
          credentialsStore: store,
          refreshPreferencesStore: MemoryRefreshPreferencesStore(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AppShell), findsOneWidget);
    }
    expect(store.reads, 0);
    expect(store.saves, 0);
  });
}

final _url = find.widgetWithText(TextField, 'Server URL');
final _token = find.widgetWithText(TextField, 'Token');

class _Harness {
  _Harness(this.tester, this.directory, this.client, {ServerCredentials? saved})
    : store = MemoryServerCredentialsStore(saved);

  final WidgetTester tester;
  final Directory directory;
  final _FakeServer client;
  final MemoryServerCredentialsStore store;
  Future<void>? _pendingOpen;
  AppConfiguration? configuration;

  Future<void> start({Map<String, String> environment = const {}}) async {
    await tester.pumpWidget(
      InvestmentApp(
        key: UniqueKey(),
        environment: environment,
        credentialsStore: store,
        serverRepositoryLoader: _open,
        refreshPreferencesStore: MemoryRefreshPreferencesStore(
          preferences: const MarketRefreshPreferences(
            crypto: MarketRefreshInterval.manual,
            securities: MarketRefreshInterval.manual,
            fx: MarketRefreshInterval.manual,
          ),
        ),
        displayPreferencesStore: MemoryDisplayPreferencesStore(),
      ),
    );
    await settle();
  }

  Future<InvestmentRepository> _open(
    AppConfiguration configuration, {
    required bool allowOffline,
  }) async {
    this.configuration = configuration;
    client.baseUrl = configuration.serverUrl;
    final attempt = Zone.root.run(() async {
      // Run filesystem IO outside the fake clock and return errors to the app.
      try {
        final repository = await ServerBackedInvestmentRepository.open(
          client: client,
          cacheDirectory: directory,
          allowOffline: allowOffline,
        );
        return (repository: repository, error: null);
      } catch (error) {
        return (repository: null, error: error);
      }
    });
    _pendingOpen = attempt;
    final result = await attempt;
    if (result.error case final error?) throw error;
    return result.repository!;
  }

  Future<void> settle({bool expectOpen = false}) async {
    await tester.pump();
    if (expectOpen) {
      // A replacement waits on the old repository's real-async cache queue.
      for (var tick = 0; _pendingOpen == null && tick < 20; tick++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }
      expect(_pendingOpen, isNotNull);
    }
    if (_pendingOpen case final opening?) {
      await tester.runAsync(() async => opening);
    }
    _pendingOpen = null;
    await tester.pumpAndSettle();
  }

  InvestmentRepository get repository =>
      tester.widget<AppShell>(find.byType(AppShell)).repository;

  Future<void> changeServer(ServerCredentials current) async {
    await tester.tap(find.byKey(const Key('nav-settings')));
    await settle();
    expect(find.text(Uri.parse(current.url).host), findsOneWidget);
    await tester.tap(find.text('Change server'));
    await settle();
    expect(fieldValue(_url), current.url);
    expect(fieldValue(_token), isEmpty);
  }

  String fieldValue(Finder field) =>
      tester.widget<TextField>(field).controller!.text;

  Future<void> connect(
    ServerCredentials credentials, {
    bool changingServer = false,
  }) async {
    await tester.enterText(_url, credentials.url);
    await tester.enterText(_token, credentials.token);
    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await settle(expectOpen: changingServer);
  }
}

class _FakeServer implements PortfolioServerApi {
  _FakeServer(this.ledger);

  final Map<String, dynamic> ledger;
  @override
  late Uri baseUrl;
  PortfolioServerException? error;
  bool initialized = true;
  int fetches = 0;
  int writes = 0;

  @override
  Future<PortfolioServerState?> fetchState() async {
    fetches++;
    if (error case final exception?) throw exception;
    if (!initialized) return null;
    return PortfolioServerState(
      serverId: 'test-server',
      portfolioId: 'test-portfolio',
      revision: 1,
      updatedAt: DateTime.utc(2026),
      ledger: ledger,
    );
  }

  @override
  Future<PortfolioServerState> replaceState({
    required int expectedRevision,
    required Map<String, dynamic> ledger,
    required String idempotencyKey,
  }) async {
    writes++;
    throw StateError('Unexpected server write.');
  }
}
