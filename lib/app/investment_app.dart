import 'package:flutter/material.dart';

import 'app_configuration.dart';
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
  });

  final InvestmentRepository? repository;
  final AppConfiguration? configuration;
  final InvestmentRepositoryLoader? repositoryLoader;
  final MarketRefreshPreferencesStore? refreshPreferencesStore;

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
    return _AppDependencies(
      repository: repository,
      refreshPreferencesStore: refreshPreferencesStore,
      refreshPreferences: refreshPreferences,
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
  });

  final InvestmentRepository repository;
  final MarketRefreshPreferencesStore refreshPreferencesStore;
  final MarketRefreshPreferences refreshPreferences;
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
