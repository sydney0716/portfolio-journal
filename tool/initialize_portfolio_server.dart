import 'dart:io';

import 'package:portfolio_journal/app/app_configuration.dart';
import 'package:portfolio_journal/repositories/local_json_investment_repository.dart';
import 'package:portfolio_journal/services/portfolio_server_client.dart';

Future<void> main(List<String> arguments) async {
  final configuration = _serverConfiguration();
  if (configuration == null) return;

  final sourceFile = await LocalJsonInvestmentRepository.defaultStorageFile();
  if (!await sourceFile.exists()) {
    stderr.writeln(
      'The local portfolio file does not exist at ${sourceFile.path}. '
      'Nothing was uploaded.',
    );
    exitCode = 66;
    return;
  }

  final local = await LocalJsonInvestmentRepository.open(
    storageFile: sourceFile,
  );
  try {
    final transactions = await local.getTransactions();
    final entries = await local.getEntries();
    final isEmpty = transactions.isEmpty && entries.isEmpty;
    if (isEmpty && !arguments.contains('--allow-empty')) {
      stderr.writeln(
        'The local ledger is empty. Re-run with --allow-empty only if an empty '
        'server portfolio is intentional.',
      );
      exitCode = 65;
      return;
    }

    stdout.writeln('Source: ${sourceFile.path}');
    stdout.writeln('Destination: ${configuration.serverUrl!.origin}');
    stdout.writeln(
      'Ledger: ${transactions.length} transactions, '
      '${entries.length} journal entries',
    );
    if (!arguments.contains('--confirm-upload')) {
      stderr.writeln(
        'Review the source and destination, then re-run with '
        '--confirm-upload.',
      );
      exitCode = 64;
      return;
    }

    final client = HttpPortfolioServerClient(
      baseUrl: configuration.serverUrl!,
      bearerToken: configuration.serverToken!,
    );
    try {
      final existing = await client.fetchState();
      if (existing != null) {
        stderr.writeln(
          'The server portfolio already exists at revision '
          '${existing.revision}; nothing was uploaded.',
        );
        exitCode = 73;
        return;
      }

      final saved = await client.replaceState(
        expectedRevision: 0,
        ledger: local.exportLedgerDocument(),
        idempotencyKey: 'initialize-local-ledger-v1',
      );
      stdout.writeln(
        'Initialized server portfolio revision ${saved.revision}.',
      );
    } finally {
      client.close();
    }
  } finally {
    local.close();
  }
}

AppConfiguration? _serverConfiguration() {
  try {
    final environment = Platform.environment;
    return AppConfiguration.fromValues(
      dataMode: 'server',
      serverUrl: environment['PORTFOLIO_JOURNAL_SERVER_URL'],
      serverToken: environment['PORTFOLIO_JOURNAL_SERVER_TOKEN'],
    );
  } on ArgumentError catch (error) {
    stderr.writeln(error.message);
  } on StateError catch (error) {
    stderr.writeln(error.message);
  }
  exitCode = 64;
  return null;
}
