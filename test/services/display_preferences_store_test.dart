import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/display_preferences.dart';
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
      await store.save(
        const DisplayPreferences(
          navigationMode: 'labels',
          showStatusChip: false,
          twoLineCompactHoldings: false,
        ),
      );
      final restored = await JsonDisplayPreferencesStore(file).load();
      expect(restored.navigationMode, 'labels');
      expect(restored.showStatusChip, isFalse);
      expect(restored.twoLineCompactHoldings, isFalse);
      await file.writeAsString('{damaged');
      expect((await store.load()).navigationMode, 'auto');
    },
  );
}
