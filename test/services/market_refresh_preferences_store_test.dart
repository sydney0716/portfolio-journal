import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/services/market_refresh_preferences_store.dart';

void main() {
  late Directory directory;
  late File preferencesFile;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'market_refresh_preferences_test_',
    );
    preferencesFile = File('${directory.path}/preferences.json');
  });

  tearDown(() async {
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  });

  test('defaults every market category to one hour', () async {
    final store = JsonMarketRefreshPreferencesStore(preferencesFile);

    final preferences = await store.load();

    for (final category in MarketDataCategory.values) {
      expect(preferences.intervalFor(category), MarketRefreshInterval.oneHour);
      expect(preferences.lastAttemptAtFor(category), isNull);
    }
  });

  test('persists separate intervals and refresh attempts', () async {
    final store = JsonMarketRefreshPreferencesStore(preferencesFile);
    final attemptedAt = DateTime.utc(2026, 7, 28, 12, 30);
    final preferences = const MarketRefreshPreferences()
        .withInterval(
          MarketDataCategory.crypto,
          MarketRefreshInterval.fiveMinutes,
        )
        .withInterval(
          MarketDataCategory.securities,
          MarketRefreshInterval.fourHours,
        )
        .withInterval(MarketDataCategory.fx, MarketRefreshInterval.daily)
        .recordAttempt(const {
          MarketDataCategory.crypto,
          MarketDataCategory.fx,
        }, attemptedAt);

    await store.save(preferences);
    final reopened = await store.load();

    expect(reopened.crypto, MarketRefreshInterval.fiveMinutes);
    expect(reopened.securities, MarketRefreshInterval.fourHours);
    expect(reopened.fx, MarketRefreshInterval.daily);
    expect(reopened.cryptoLastAttemptAt, attemptedAt);
    expect(reopened.securitiesLastAttemptAt, isNull);
    expect(reopened.fxLastAttemptAt, attemptedAt);
  });

  test('uses safe defaults when the settings file is invalid', () async {
    await preferencesFile.writeAsString('{not-json');
    final store = JsonMarketRefreshPreferencesStore(preferencesFile);

    final preferences = await store.load();

    expect(preferences.crypto, MarketRefreshInterval.oneHour);
    expect(preferences.securities, MarketRefreshInterval.oneHour);
    expect(preferences.fx, MarketRefreshInterval.oneHour);
  });
}
