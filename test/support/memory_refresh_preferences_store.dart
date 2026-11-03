import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/services/market_refresh_preferences_store.dart';

class MemoryRefreshPreferencesStore implements MarketRefreshPreferencesStore {
  MemoryRefreshPreferencesStore({
    this.preferences = const MarketRefreshPreferences(),
  });

  MarketRefreshPreferences preferences;

  @override
  Future<MarketRefreshPreferences> load() async => preferences;

  @override
  Future<void> save(MarketRefreshPreferences preferences) async {
    this.preferences = preferences;
  }
}
