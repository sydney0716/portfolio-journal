import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/models.dart';
import 'ledger_codec.dart';

/// Canonical serialization is independent of JSON object insertion order.
String canonicalJson(Object? value) {
  Object? ordered(Object? item) {
    if (item is Map<String, dynamic>) {
      final keys = item.keys.toList()..sort();
      return {for (final key in keys) key: ordered(item[key])};
    }
    if (item is List) return item.map(ordered).toList();
    return item;
  }

  return jsonEncode(ordered(value));
}

String ledgerSha256(Map<String, dynamic> ledger) =>
    sha256.convert(utf8.encode(canonicalJson(ledger))).toString();

class LedgerBackup {
  const LedgerBackup._();

  static Map<String, dynamic> create(
    Map<String, dynamic> ledger, {
    DateTime? createdAt,
  }) {
    final validated = validateLedger(ledger);
    return {
      'backupSchemaVersion': 1,
      'createdAt': (createdAt ?? DateTime.now()).toUtc().toIso8601String(),
      'sha256': ledgerSha256(validated),
      'ledger': validated,
    };
  }

  static Map<String, dynamic> decode(Map<String, dynamic> backup) {
    if (backup.length != 4 ||
        backup['backupSchemaVersion'] != 1 ||
        backup['createdAt'] is! String ||
        !RegExp(
          r'(Z|[+-]\d{2}:\d{2})$',
        ).hasMatch(backup['createdAt'] as String) ||
        DateTime.tryParse(backup['createdAt'] as String) == null ||
        backup['sha256'] is! String ||
        backup['ledger'] is! Map<String, dynamic>) {
      throw const FormatException('Unsupported or malformed ledger backup.');
    }
    final ledger = validateLedger(
      backup['ledger'] as Map<String, dynamic>,
      preserveVersion: true,
    );
    if (ledgerSha256(ledger) != backup['sha256']) {
      throw const FormatException('Ledger backup integrity check failed.');
    }
    return ledger;
  }

  static Map<String, dynamic> validateLedger(
    Map<String, dynamic> input, {
    bool preserveVersion = false,
  }) {
    final ledger = LedgerCodec.decode(input, preserveVersion: preserveVersion);
    // Structural validity alone cannot establish that the ledger can be
    // replayed (for example, a sell may exceed available inventory). These
    // unit rates are validation inputs only and are never stored as FX data.
    PortfolioAccounting.project(
      openingHoldings: const [],
      openingCashBalances: {
        for (final entry
            in (ledger['cashBalances'] as Map<String, dynamic>).entries)
          entry.key: (entry.value as num).toDouble(),
      },
      transactions: [
        for (final item in ledger['transactions'] as List<dynamic>)
          TransactionRecord.fromJson(item as Map<String, dynamic>),
      ],
      exchangeRates: const {'KRW': 1, 'USD': 1},
    );
    return ledger;
  }
}
