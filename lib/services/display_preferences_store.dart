import 'dart:convert';
import 'dart:io';

import '../models/display_preferences.dart';
import 'serial_operation_queue.dart';

abstract interface class DisplayPreferencesStore {
  Future<DisplayPreferences> load();
  Future<void> save(DisplayPreferences preferences);
}

class MemoryDisplayPreferencesStore implements DisplayPreferencesStore {
  DisplayPreferences preferences = const DisplayPreferences();
  @override
  Future<DisplayPreferences> load() async => preferences;
  @override
  Future<void> save(DisplayPreferences preferences) async {
    this.preferences = preferences;
  }
}

class JsonDisplayPreferencesStore implements DisplayPreferencesStore {
  JsonDisplayPreferencesStore(this.file);
  final File file;
  final _writes = SerialOperationQueue();

  @override
  Future<DisplayPreferences> load() async {
    try {
      if (!await file.exists()) return const DisplayPreferences();
      final value = jsonDecode(await file.readAsString());
      return value is Map<String, dynamic>
          ? DisplayPreferences.fromJson(value)
          : const DisplayPreferences();
    } on FormatException {
      return const DisplayPreferences();
    } on IOException {
      return const DisplayPreferences();
    }
  }

  @override
  Future<void> save(DisplayPreferences preferences) => _writes.run(() async {
    await file.parent.create(recursive: true);
    await file.writeAsString(
      '${jsonEncode(preferences.toJson())}\n',
      flush: true,
    );
  });
}
