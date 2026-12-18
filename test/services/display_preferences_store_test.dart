import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/display_preferences.dart';
import 'package:portfolio_journal/models/asset_price_history.dart';
import 'package:portfolio_journal/services/display_preferences_store.dart';

void main() {
  test(
    'display preferences persist separately and tolerate damaged settings',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'display-preferences-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/display.json');
      final store = JsonDisplayPreferencesStore(file);
      expect((await store.load()).showStatusChip, isTrue);
      await file.writeAsString(
        '{"navigationMode":"labels","showStatusChip":false,"twoLineCompactHoldings":false}',
      );
      final legacy = await store.load();
      expect(legacy.historyRange, MarketHistoryRange.sixMonths);
      expect(legacy.showStatusChip, isFalse);
      expect(legacy.twoLineCompactHoldings, isFalse);
      await store.save(
        const DisplayPreferences(
          historyRange: MarketHistoryRange.ytd,
          showStatusChip: false,
          twoLineCompactHoldings: false,
        ),
      );
      final restored = await JsonDisplayPreferencesStore(file).load();
      expect(restored.historyRange, MarketHistoryRange.ytd);
      expect(restored.showStatusChip, isFalse);
      expect(restored.twoLineCompactHoldings, isFalse);
      expect(await file.readAsString(), isNot(contains('"navigationMode"')));
      await file.writeAsString('{damaged');
      expect((await store.load()).showStatusChip, isTrue);
    },
  );
}
