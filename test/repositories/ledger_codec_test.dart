import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/repositories/ledger_codec.dart';
import 'package:portfolio_journal/repositories/ledger_backup.dart';

void main() {
  final fixture =
      jsonDecode(File('fixtures/ledger_contract.json').readAsStringSync())
          as Map<String, dynamic>;
  for (final row in fixture['valid'] as List<dynamic>) {
    test('shared valid contract: ${row['name']}', () {
      final decoded = LedgerCodec.decode(row['ledger'] as Map<String, dynamic>);
      expect(LedgerCodec.decode(decoded), decoded);
      expect(
        decoded['transactions'][0]['price'],
        row['ledger']['transactions'][0]['price'],
      );
      if (row['name'] == 'zero-price-buy') {
        expect(LedgerBackup.validateLedger(decoded), decoded);
      }
      expect(decoded['ledgerSchemaVersion'], 3);
      final notes = decoded['notes'] as List<dynamic>;
      if (row['ledger']['ledgerSchemaVersion'] != 3) {
        expect(notes, isEmpty);
      } else {
        expect(notes, hasLength(2));
        expect(notes.first['asset'], (decoded['assets'] as List).first);
        expect(notes.first['date'], '2026-09-10T08:24:00.000Z');
        expect(notes.last['asset'], isNull);
        expect(notes.last['body'], isEmpty);
      }
    });
  }
  for (final row in fixture['invalid'] as List<dynamic>) {
    test('shared invalid contract: ${row['name']}', () {
      expect(
        () => LedgerCodec.decode(row['ledger'] as Map<String, dynamic>),
        throwsFormatException,
      );
    });
  }
}
