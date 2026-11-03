import 'package:flutter/material.dart';

import 'app_configuration.dart';
import '../models/display_preferences.dart';
import '../services/display_preferences_store.dart';
import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../repositories/investment_repository_factory.dart';
import '../repositories/local_json_investment_repository.dart';
import '../screens/app_shell.dart';
import '../services/market_refresh_preferences_store.dart';
import '../theme/app_theme.dart';

typedef InvestmentRepositoryLoader = Future<InvestmentRepository> Function();

class InvestmentApp extends StatefulWidget {
  const InvestmentApp({
    super.key,
    this.repository,
    this.configuration,
    this.repositoryLoader,
    this.refreshPreferencesStore,
    this.displayPreferencesStore,
  });

  final InvestmentRepository? repository;
  final AppConfiguration? configuration;
  final InvestmentRepositoryLoader? repositoryLoader;
  final MarketRefreshPreferencesStore? refreshPreferencesStore;
  final DisplayPreferencesStore? displayPreferencesStore;

  @override
  State<InvestmentApp> createState() => _InvestmentAppState();
}

class _InvestmentAppState extends State<InvestmentApp> {
  late final Future<_AppDependencies> _dependenciesFuture;

  @override
  void initState() {
    super.initState();
    _dependenciesFuture = _openDependencies();
  }

  Future<_AppDependencies> _openDependencies() async {
    final repository = await _openRepository();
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
        (widget.repository != null || widget.repositoryLoader != null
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

  Future<InvestmentRepository> _openRepository() async {
    if (widget.repository != null) return widget.repository!;
    if (widget.repositoryLoader != null) return widget.repositoryLoader!();
    final configuration =
        widget.configuration ?? AppConfiguration.fromEnvironment();
    return InvestmentRepositoryFactory.open(configuration);
  }

  @override
  void dispose() {
    if (widget.repository == null) {
      _dependenciesFuture.then<void>((dependencies) {
        final repository = dependencies.repository;
        if (repository is RepositoryResourceOwner) {
          (repository as RepositoryResourceOwner).close();
        }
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
      home: FutureBuilder<_AppDependencies>(
        future: _dependenciesFuture,
        builder: (context, snapshot) {
          if (snapshot.hasData) {
            final dependencies = snapshot.data!;
            return AppShell(
              repository: dependencies.repository,
              refreshPreferencesStore: dependencies.refreshPreferencesStore,
              initialRefreshPreferences: dependencies.refreshPreferences,
              displayPreferencesStore: dependencies.displayPreferencesStore,
              initialDisplayPreferences: dependencies.displayPreferences,
            );
          }
          if (snapshot.hasError) {
            return _RepositoryError(error: snapshot.error!);
          }
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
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

class _RepositoryError extends StatelessWidget {
  const _RepositoryError({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Could not open investment data: $error',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}
