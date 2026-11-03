import 'dart:convert';
import 'dart:io';

import 'package:portfolio_journal/repositories/durable_json_file.dart';
import 'package:portfolio_journal/repositories/ledger_backup.dart';
import 'package:portfolio_journal/repositories/local_json_investment_repository.dart';

Future<void> main(List<String> arguments) async {
  try {
    await _run(arguments);
  } on Object catch (error) {
    stderr.writeln('Backup operation failed: $error');
    exitCode = 65;
  }
}

Future<void> _run(List<String> arguments) async {
  if (arguments.length < 2 ||
      !{'export', 'preview', 'restore'}.contains(arguments.first)) {
    stderr.writeln(
      'Usage: dart run tool/portfolio_backup.dart '
      '<export|preview|restore> <backup.json> '
      '[--confirm-restore --expect-current=<sha256>]',
    );
    exitCode = 64;
    return;
  }
  final command = arguments.first;
  final backupFile = File(arguments[1]).absolute;
  final source = await LocalJsonInvestmentRepository.defaultStorageFile();
  final sourcePath = await _resolvedPath(source);
  final backupPath = await _resolvedPath(backupFile);
  final reserved = {
    for (final suffix in [
      '',
      '.tmp',
      '.previous',
      '.previous.tmp',
      '.recovering',
      '.rejected',
      if (command == 'export') '.before-restore.json',
    ])
      '$sourcePath$suffix',
  };
  if (reserved.contains(backupPath)) {
    throw StateError(
      'Choose a backup path outside the active ledger and its recovery files.',
    );
  }
  if (command == 'export') {
    if (!await DurableJsonFile.hasArtifacts(source)) {
      throw StateError('No local ledger exists; nothing was exported.');
    }
    if (await backupFile.exists()) {
      throw StateError('The destination already exists; choose a new path.');
    }
    final backup = LedgerBackup.create(await _readLedger(source));
    await DurableJsonFile.write(backupFile, backup);
    stdout.writeln('Exported canonical ledger. SHA-256: ${backup['sha256']}');
    return;
  }
  final decoded = jsonDecode(await backupFile.readAsString());
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Backup must be a JSON object.');
  }
  final ledger = LedgerBackup.decode(decoded);
  stdout.writeln(
    'Backup: ${(ledger['assets'] as List).length} assets, '
    '${(ledger['transactions'] as List).length} transactions, '
    '${(ledger['journalEntries'] as List).length} journal entries.\n'
    'SHA-256: ${decoded['sha256']}',
  );
  if (!await DurableJsonFile.hasArtifacts(source)) {
    if (command == 'preview') {
      stdout.writeln(
        'No existing local ledger. Restore requires --confirm-restore.',
      );
      return;
    }
    if (!arguments.contains('--confirm-restore')) {
      throw StateError('Restore requires --confirm-restore.');
    }
    final local = await LocalJsonInvestmentRepository.open(storageFile: source);
    try {
      await local.replaceLedgerDocument(ledger);
    } finally {
      local.close();
    }
    stdout.writeln('Restored local ledger.');
    return;
  }
  final current = await _readLedger(source);
  final currentDigest = ledgerSha256(current);
  stdout.writeln('Current local SHA-256: $currentDigest');
  if (command == 'preview') return;
  if (!arguments.contains('--confirm-restore') ||
      !arguments.contains('--expect-current=$currentDigest')) {
    throw StateError(
      'Close the app, preview this backup, then restore with '
      '--confirm-restore --expect-current=$currentDigest. Nothing was replaced.',
    );
  }
  // A separately validated rollback backup survives subsequent normal writes.
  final rollback = File('${source.path}.before-restore.json');
  await DurableJsonFile.write(rollback, LedgerBackup.create(current));
  final local = await LocalJsonInvestmentRepository.open(storageFile: source);
  try {
    if (ledgerSha256(local.exportLedgerDocument()) != currentDigest) {
      throw StateError('Local data changed during preview. Restore cancelled.');
    }
    await local.replaceLedgerDocument(ledger);
  } finally {
    local.close();
  }
  stdout.writeln('Restored local ledger; rollback backup: ${rollback.path}');
}

Future<Map<String, dynamic>> _readLedger(File source) async {
  final candidates = await DurableJsonFile.candidates(
    source,
    LocalJsonInvestmentRepository.canonicalLedgerFromStorageDocument,
  );
  if (candidates.isEmpty) {
    throw const FormatException(
      'No valid local ledger could be read; original files were preserved.',
    );
  }
  return candidates.first.value;
}

Future<String> _resolvedPath(File file) async {
  final normalized = File.fromUri(file.absolute.uri.normalizePath());
  if (await normalized.exists()) return normalized.resolveSymbolicLinks();
  try {
    final parent = await normalized.parent.resolveSymbolicLinks();
    return '$parent${Platform.pathSeparator}${normalized.uri.pathSegments.last}';
  } on FileSystemException {
    return normalized.path;
  }
}
