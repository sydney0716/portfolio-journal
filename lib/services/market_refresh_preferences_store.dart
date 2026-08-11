import 'dart:convert';
import 'dart:io';

import '../models/market_refresh_preferences.dart';

abstract interface class MarketRefreshPreferencesStore {
  Future<MarketRefreshPreferences> load();

  Future<void> save(MarketRefreshPreferences preferences);
}

class JsonMarketRefreshPreferencesStore
    implements MarketRefreshPreferencesStore {
  JsonMarketRefreshPreferencesStore(this.file);

  final File file;
  Future<void> _writeTail = Future.value();

  @override
  Future<MarketRefreshPreferences> load() async {
    if (!await file.exists()) return const MarketRefreshPreferences();
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) {
        return const MarketRefreshPreferences();
      }
      return MarketRefreshPreferences.fromJson(decoded);
    } on FormatException {
      return const MarketRefreshPreferences();
    } on IOException {
      return const MarketRefreshPreferences();
    }
  }

  @override
  Future<void> save(MarketRefreshPreferences preferences) {
    final operation = _writeTail.then((_) => _write(preferences));
    _writeTail = operation.catchError((_) {});
    return operation;
  }

  Future<void> _write(MarketRefreshPreferences preferences) async {
    await file.parent.create(recursive: true);
    final encoder = const JsonEncoder.withIndent('  ');
    await file.writeAsString(
      '${encoder.convert(preferences.toJson())}\n',
      flush: true,
    );
  }
}
