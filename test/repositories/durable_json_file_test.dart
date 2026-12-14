import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/durable_json_file.dart';
import 'package:portfolio_journal/repositories/ledger_backup.dart';
import 'package:portfolio_journal/repositories/local_json_investment_repository.dart';

void main() {
  late Directory directory;
  late File file;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('durable_ledger_');
    file = File('${directory.path}/ledger.json');
  });
  tearDown(() => directory.delete(recursive: true));

  Map<String, dynamic> decode(Map<String, dynamic> value) {
    if (value['revision'] is! int) throw const FormatException('revision');
    return value;
  }

  for (final step in JsonWriteStep.values) {
    test('interruption at $step leaves a complete committed ledger', () async {
      await DurableJsonFile.write(file, {'revision': 1});
      await expectLater(
        DurableJsonFile.write(
          file,
          {'revision': 2},
          checkpoint: (current) async {
            if (current == step) throw const FileSystemException('interrupted');
          },
        ),
        throwsA(isA<FileSystemException>()),
      );
      final recovered = await DurableJsonFile.read(file, decode);
      expect(recovered!['revision'], step == JsonWriteStep.replaced ? 2 : 1);
      expect(jsonDecode(await file.readAsString()), recovered);
    });
  }

  test('missing main prefers previous committed data over temporary', () async {
    await File('${file.path}.previous').writeAsString('{"revision":1}');
    await File('${file.path}.tmp').writeAsString('{"revision":2}');
    expect((await DurableJsonFile.read(file, decode))!['revision'], 1);
    expect(
      await File('${file.path}.previous').readAsString(),
      '{"revision":1}',
    );
  });

  test('recovers flushed first write without a main or previous', () async {
    await File('${file.path}.tmp').writeAsString('{"revision":1}');
    expect((await DurableJsonFile.read(file, decode))!['revision'], 1);
    expect(await file.exists(), isTrue);
  });

  for (final damagedMain in [true, false]) {
    test(
      'invalid UTF-8 ${damagedMain ? 'main' : 'backup'} is isolated',
      () async {
        await file.writeAsBytes(
          damagedMain ? [255, 254, 253] : utf8.encode('{"revision":1}'),
        );
        await File('${file.path}.previous').writeAsBytes(
          damagedMain ? utf8.encode('{"revision":1}') : [255, 254, 253],
        );
        expect((await DurableJsonFile.read(file, decode))!['revision'], 1);
      },
    );
  }

  test('damaged main is preserved while valid previous is restored', () async {
    await file.writeAsString('damaged');
    await File('${file.path}.previous').writeAsString('{"revision":1}');
    expect((await DurableJsonFile.read(file, decode))!['revision'], 1);
    expect(await File('${file.path}.rejected').readAsString(), 'damaged');
  });

  test('invalid candidates are preserved and never initialize empty', () async {
    await file.writeAsString('{"revision":"wrong"}');
    await File('${file.path}.previous').writeAsString('damaged');
    await expectLater(
      DurableJsonFile.read(file, decode),
      throwsFormatException,
    );
    expect(await file.readAsString(), '{"revision":"wrong"}');
    await expectLater(
      LocalJsonInvestmentRepository.open(storageFile: file),
      throwsFormatException,
    );
    expect(await file.readAsString(), '{"revision":"wrong"}');
  });

  test(
    'failed repository mutation leaves memory and committed bytes unchanged',
    () async {
      var failWrite = false;
      final repository = await LocalJsonInvestmentRepository.open(
        storageFile: file,
        writeCheckpoint: (step) async {
          if (failWrite && step == JsonWriteStep.beforeReplace) {
            throw const FileSystemException('injected');
          }
        },
      );
      addTearDown(repository.close);
      final bytes = await file.readAsBytes();
      final before = repository.exportLedgerDocument();
      failWrite = true;
      final candidate = {
        ...before,
        'cashBalances': {'KRW': 10.0, 'USD': 0.0},
      };
      await expectLater(
        repository.replaceLedgerDocument(candidate),
        throwsA(isA<FileSystemException>()),
      );
      expect(repository.exportLedgerDocument(), before);
      expect(await file.readAsBytes(), bytes);
      final reopened = await LocalJsonInvestmentRepository.open(
        storageFile: file,
      );
      addTearDown(reopened.close);
      expect(reopened.exportLedgerDocument(), before);
    },
  );

  test('backup contains only canonical data and detects tampering', () async {
    final repository = await LocalJsonInvestmentRepository.open(
      storageFile: file,
    );
    addTearDown(repository.close);
    final ledger = repository.exportLedgerDocument();
    final backup = LedgerBackup.create(ledger);
    expect(LedgerBackup.decode(backup), ledger);
    expect((backup['ledger'] as Map).keys, isNot(contains('marketPrices')));
    expect((backup['ledger'] as Map).keys, isNot(contains('syncMetadata')));
    (backup['ledger'] as Map)['cashBalances'] = {'KRW': 1.0};
    expect(() => LedgerBackup.decode(backup), throwsFormatException);
    expect(repository.exportLedgerDocument(), ledger);
  });

  test('verifies a v2 backup digest and writes new backups as v3', () {
    final v2 = <String, dynamic>{
      'ledgerSchemaVersion': 2,
      'calculationPolicyVersion': PortfolioAccounting.policyVersion,
      'baseCurrency': 'KRW',
      'cashBalances': {'KRW': 0.0, 'USD': 0.0},
      'cashBalancesAreOpeningBalances': true,
      'assets': [],
      'transactions': [],
      'journalEntries': [],
      'assetProfiles': [],
    };
    final backup = {
      'backupSchemaVersion': 1,
      'createdAt': '2026-01-01T00:00:00Z',
      'sha256': ledgerSha256(v2),
      'ledger': v2,
    };
    final decoded = LedgerBackup.decode(backup);
    expect(decoded, v2);
    expect(LedgerBackup.create(decoded)['ledger'], {
      ...v2,
      'ledgerSchemaVersion': 3,
      'notes': [],
    });
  });

  test('backup rejects unreplayable ledger before any restore', () {
    const asset = Asset(
      ticker: 'TEST',
      name: 'Test',
      type: AssetType.stock,
      market: 'US',
      sector: 'Test',
      currency: 'USD',
    );
    final ledger = {
      'ledgerSchemaVersion': 2,
      'calculationPolicyVersion': PortfolioAccounting.policyVersion,
      'baseCurrency': 'KRW',
      'cashBalances': {'KRW': 0.0, 'USD': 0.0},
      'cashBalancesAreOpeningBalances': true,
      'assets': [asset.toJson()],
      'transactions': [
        TransactionRecord(
          id: 'sell',
          asset: asset,
          type: TransactionType.sell,
          date: DateTime.utc(2026),
          quantity: 1,
          price: 10,
          fees: 0,
          tax: 0,
          memo: '',
        ).toJson(),
      ],
      'journalEntries': <dynamic>[],
      'assetProfiles': <dynamic>[],
    };
    expect(
      () => LedgerBackup.create(ledger),
      throwsA(isA<PortfolioAccountingException>()),
    );
  });

  test('SHA-256 ignores map insertion order', () {
    expect(
      ledgerSha256({
        'a': 1,
        'b': {'x': 2, 'y': 3},
      }),
      ledgerSha256({
        'b': {'y': 3, 'x': 2},
        'a': 1,
      }),
    );
  });
}
