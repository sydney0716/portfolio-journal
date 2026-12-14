import 'dart:io';

import 'package:flutter/material.dart';

import '../models/display_preferences.dart';
import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../repositories/investment_repository_factory.dart';
import '../repositories/local_json_investment_repository.dart';
import '../repositories/server_backed_investment_repository.dart';
import '../screens/app_shell.dart';
import '../screens/connect_screen.dart';
import '../services/display_preferences_store.dart';
import '../services/market_refresh_preferences_store.dart';
import '../services/portfolio_server_client.dart';
import '../services/server_credentials_store.dart';
import '../theme/app_theme.dart';
import 'app_configuration.dart';

typedef InvestmentRepositoryLoader = Future<InvestmentRepository> Function();
typedef ServerRepositoryLoader =
    Future<InvestmentRepository> Function(
      AppConfiguration configuration, {
      required bool allowOffline,
    });

class InvestmentApp extends StatefulWidget {
  const InvestmentApp({
    super.key,
    this.repository,
    this.configuration,
    this.repositoryLoader,
    this.environment,
    this.credentialsStore = const SecureServerCredentialsStore(),
    this.serverRepositoryLoader = InvestmentRepositoryFactory.open,
    this.refreshPreferencesStore,
    this.displayPreferencesStore,
  });

  final InvestmentRepository? repository;
  final AppConfiguration? configuration;
  final InvestmentRepositoryLoader? repositoryLoader;
  final Map<String, String>? environment;
  final ServerCredentialsStore credentialsStore;
  final ServerRepositoryLoader serverRepositoryLoader;
  final MarketRefreshPreferencesStore? refreshPreferencesStore;
  final DisplayPreferencesStore? displayPreferencesStore;

  @override
  State<InvestmentApp> createState() => _InvestmentAppState();
}

class _InvestmentAppState extends State<InvestmentApp> {
  Future<_AppDependencies?>? _dependenciesFuture;
  AppConfiguration? _serverConfiguration;
  String _initialUrl = '';

  bool get _usesInjectedRepository =>
      widget.repository != null || widget.repositoryLoader != null;

  @override
  void initState() {
    super.initState();
    _dependenciesFuture = _start();
  }

  Future<_AppDependencies?> _start() async {
    if (widget.repository case final repository?) {
      return _openDependencies(repository);
    }
    if (widget.repositoryLoader case final loader?) {
      return _openDependencies(await loader());
    }
    _serverConfiguration = null;
    _initialUrl = '';
    var configuration =
        widget.configuration ??
        AppConfiguration.fromEnvironment(environment: widget.environment);
    if (configuration == null) {
      final credentials = await widget.credentialsStore.read();
      if (credentials == null) return null;
      _initialUrl = credentials.url;
      configuration = AppConfiguration.fromValues(
        serverUrl: credentials.url,
        serverToken: credentials.token,
      );
    }
    _serverConfiguration = configuration;
    _initialUrl = configuration.serverUrl.toString();
    return _openDependencies(
      await widget.serverRepositoryLoader(configuration, allowOffline: true),
    );
  }

  Future<_AppDependencies> _openDependencies(
    InvestmentRepository repository,
  ) async {
    try {
      return await _loadPreferences(repository);
    } catch (_) {
      if (widget.repository == null) repository.close();
      rethrow;
    }
  }

  Future<_AppDependencies> _loadPreferences(
    InvestmentRepository repository,
  ) async {
    final refreshPreferencesStore =
        widget.refreshPreferencesStore ??
        JsonMarketRefreshPreferencesStore(
          await LocalJsonInvestmentRepository.defaultStorageFile(
            fileName: 'market_refresh_preferences_v1.json',
          ),
        );
    final refreshPreferences = await refreshPreferencesStore.load();
    final displayPreferencesStore =
        widget.displayPreferencesStore ??
        (_usesInjectedRepository
            ? MemoryDisplayPreferencesStore()
            : JsonDisplayPreferencesStore(
                await LocalJsonInvestmentRepository.defaultStorageFile(
                  fileName: 'display_preferences_v1.json',
                ),
              ));
    final displayPreferences = await displayPreferencesStore.load();
    return _AppDependencies(
      repository: repository,
      refreshPreferencesStore: refreshPreferencesStore,
      refreshPreferences: refreshPreferences,
      displayPreferencesStore: displayPreferencesStore,
      displayPreferences: displayPreferences,
    );
  }

  Future<String?> _connect(
    String url,
    String token, {
    InvestmentRepository? replacing,
    VoidCallback? onConnected,
  }) async {
    _AppDependencies? dependencies;
    final AppConfiguration configuration;
    try {
      configuration = AppConfiguration.fromValues(
        serverUrl: url,
        serverToken: token,
      );
      dependencies = await _openDependencies(
        await widget.serverRepositoryLoader(configuration, allowOffline: false),
      );
      if (mounted) {
        await widget.credentialsStore.save((
          url: configuration.serverUrl.toString(),
          token: configuration.serverToken,
        ));
      }
    } catch (error) {
      dependencies?.repository.close();
      return _connectionMessage(error, token.trim());
    }
    if (mounted) {
      setState(() {
        _serverConfiguration = configuration;
        _dependenciesFuture = Future.value(dependencies);
      });
      replacing?.close();
      onConnected?.call();
    } else {
      dependencies.repository.close();
    }
    return null;
  }

  Future<bool> _changeConnectedServer(
    BuildContext context,
    InvestmentRepository repository,
  ) async {
    final navigator = Navigator.of(context);
    final url = _serverConfiguration!.serverUrl.toString();
    final switched = await navigator.push<bool>(
      MaterialPageRoute(
        builder: (context) => ConnectScreen(
          initialUrl: url,
          onCancel: () => navigator.pop(false),
          onConnect: (url, token) {
            Future<String?> connect() => _connect(
              url,
              token,
              replacing: repository,
              onConnected: () => navigator.pop(true),
            );
            return repository is ServerBackedInvestmentRepository
                ? repository.openReplacement(connect)
                : connect();
          },
        ),
      ),
    );
    return switched ?? false;
  }

  void _retry() {
    final startup = _start();
    setState(() {
      _dependenciesFuture = startup;
    });
  }

  void _changeServer() => setState(() => _dependenciesFuture = null);

  @override
  void dispose() {
    if (widget.repository == null) {
      _dependenciesFuture?.then<void>((dependencies) {
        dependencies?.repository.close();
      }, onError: (Object _, StackTrace _) {});
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Portfolio Journal',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      home: FutureBuilder<_AppDependencies?>(
        future: _dependenciesFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          if (snapshot.hasData) {
            final dependencies = snapshot.data!;
            final repository = dependencies.repository;
            return AppShell(
              key: ObjectKey(repository),
              repository: repository,
              serverHost: _serverConfiguration?.serverUrl.host,
              onChangeServer: _serverConfiguration == null
                  ? null
                  : () => _changeConnectedServer(context, repository),
              refreshPreferencesStore: dependencies.refreshPreferencesStore,
              initialRefreshPreferences: dependencies.refreshPreferences,
              displayPreferencesStore: dependencies.displayPreferencesStore,
              initialDisplayPreferences: dependencies.displayPreferences,
            );
          }
          if (snapshot.error case final error?
              when _dependenciesFuture != null) {
            final token = _serverConfiguration?.serverToken ?? '';
            if (!_usesInjectedRepository && _tokenRejected(error)) {
              return ConnectScreen(
                initialUrl: _initialUrl,
                initialError: 'Token was rejected.',
                onConnect: _connect,
              );
            }
            final offline =
                error is PortfolioServerException && error.canUseOfflineCache;
            final message = _safeMessage(error, token);
            return _RepositoryError(
              message: offline
                  ? 'Server not reachable.'
                  : 'Could not open investment data: $message',
              onRetry: offline ? _retry : null,
              onChangeServer: _usesInjectedRepository ? null : _changeServer,
            );
          }
          return ConnectScreen(initialUrl: _initialUrl, onConnect: _connect);
        },
      ),
    );
  }
}

class _AppDependencies {
  const _AppDependencies({
    required this.repository,
    required this.refreshPreferencesStore,
    required this.refreshPreferences,
    required this.displayPreferencesStore,
    required this.displayPreferences,
  });

  final InvestmentRepository repository;
  final MarketRefreshPreferencesStore refreshPreferencesStore;
  final MarketRefreshPreferences refreshPreferences;
  final DisplayPreferencesStore displayPreferencesStore;
  final DisplayPreferences displayPreferences;
}

bool _tokenRejected(Object error) =>
    error is PortfolioServerException &&
    (error.statusCode == HttpStatus.unauthorized ||
        error.statusCode == HttpStatus.forbidden);

String _connectionMessage(Object error, String token) {
  if (_tokenRejected(error)) return 'Token was rejected.';
  if (error is PortfolioServerTransportException) {
    return 'Server not reachable.';
  }
  if (error is PortfolioServerException &&
      error.statusCode == HttpStatus.notFound) {
    return 'The server has no portfolio yet.';
  }
  return _safeMessage(error, token);
}

String _safeMessage(Object error, String token) {
  final message = switch (error) {
    ArgumentError() => error.message.toString(),
    StateError() => error.message,
    _ => error.toString(),
  };
  return token.isEmpty ? message : message.replaceAll(token, '[redacted]');
}

class _RepositoryError extends StatelessWidget {
  const _RepositoryError({
    required this.message,
    this.onRetry,
    this.onChangeServer,
  });

  final String message;
  final VoidCallback? onRetry;
  final VoidCallback? onChangeServer;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppTheme.space24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(message, textAlign: TextAlign.center),
                if (onRetry != null || onChangeServer != null) ...[
                  const SizedBox(height: AppTheme.space16),
                  Wrap(
                    spacing: AppTheme.space12,
                    alignment: WrapAlignment.center,
                    children: [
                      if (onRetry != null)
                        FilledButton(
                          onPressed: onRetry,
                          child: const Text('Retry'),
                        ),
                      if (onChangeServer != null)
                        TextButton(
                          onPressed: onChangeServer,
                          child: const Text('Change server'),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
