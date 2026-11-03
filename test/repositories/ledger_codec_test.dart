import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/repositories/ledger_codec.dart';

void main() {
  final fixture =
      jsonDecode(File('fixtures/ledger_contract.json').readAsStringSync())
          as Map<String, dynamic>;
  for (final row in fixture['valid'] as List<dynamic>) {
    test('shared valid contract: ${row['name']}', () {
      final decoded = LedgerCodec.decode(row['ledger'] as Map<String, dynamic>);
      expect(LedgerCodec.decode(decoded), decoded);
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
