import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/repositories/ledger_backup.dart';
import 'package:portfolio_journal/repositories/local_json_investment_repository.dart';

void main() {
  test(
    'backup CLI previews without writes, confirms restore, and preserves rollback',
    () async {
      final directory = await Directory.systemTemp.createTemp('backup_cli_');
      addTearDown(() => directory.delete(recursive: true));
      final source = File('${directory.path}/investment_data_v1.json');
      final backup = File('${directory.path}/backup.json');
      final repository = await LocalJsonInvestmentRepository.open(
        storageFile: source,
      );
      final original = repository.exportLedgerDocument();
      repository.close();

      Future<ProcessResult> run(List<String> args) => Process.run(
        'dart',
        [
          '--packages=.dart_tool/package_config.json',
          'tool/portfolio_backup.dart',
          ...args,
        ],
        environment: {'PORTFOLIO_JOURNAL_LOCAL_DATA_DIR': directory.path},
      );

      expect((await run(['export', backup.path])).exitCode, 0);
      final sourceBytes = await source.readAsBytes();
      for (final suffix in ['.tmp', '.previous.tmp', '.before-restore.json']) {
        expect(
          (await run(['export', '${source.path}$suffix'])).exitCode,
          isNot(0),
        );
        expect(await File('${source.path}$suffix').exists(), isFalse);
      }
      expect(await source.readAsBytes(), sourceBytes);
      final modified = await LocalJsonInvestmentRepository.open(
        storageFile: source,
      );
      final changed = {
        ...original,
        'cashBalances': {'KRW': 999.0, 'USD': 0.0},
      };
      await modified.replaceLedgerDocument(changed);
      modified.close();
      final beforePreview = await source.readAsBytes();
      expect((await run(['preview', backup.path])).exitCode, 0);
      expect(await source.readAsBytes(), beforePreview);
      expect((await run(['restore', backup.path])).exitCode, isNot(0));
      expect(await source.readAsBytes(), beforePreview);
      expect(
        (await run([
          'restore',
          backup.path,
          '--confirm-restore',
          '--expect-current=wrong',
        ])).exitCode,
        isNot(0),
      );
      expect(await source.readAsBytes(), beforePreview);

      final restored = await run([
        'restore',
        backup.path,
        '--confirm-restore',
        '--expect-current=${ledgerSha256(changed)}',
      ]);
      expect(restored.exitCode, 0, reason: restored.stderr.toString());
      final reopened = await LocalJsonInvestmentRepository.open(
        storageFile: source,
      );
      expect(reopened.exportLedgerDocument(), original);
      reopened.close();
      final rollback =
          jsonDecode(
                await File('${source.path}.before-restore.json').readAsString(),
              )
              as Map<String, dynamic>;
      expect(LedgerBackup.decode(rollback), changed);

      final tampered =
          jsonDecode(await backup.readAsString()) as Map<String, dynamic>;
      (tampered['ledger'] as Map)['cashBalances'] = {'KRW': 100.0};
      await backup.writeAsString(jsonEncode(tampered));
      final beforeInvalid = await source.readAsBytes();
      expect(
        (await run(['restore', backup.path, '--confirm-restore'])).exitCode,
        isNot(0),
      );
      expect(await source.readAsBytes(), beforeInvalid);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
