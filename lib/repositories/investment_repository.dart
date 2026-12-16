import '../accounting/performance_history.dart';
import '../models/models.dart';
import '../services/broker_import.dart';

typedef BrokerSyncOutcome = ({
  bool changed,
  List<BrokerHoldingMismatch> holdingsMismatches,
  List<String> unpairedExchanges,
  List<String> tradeDateIssues,
});

class RepositoryStorageStatus {
  const RepositoryStorageStatus({
    required this.label,
    required this.isServerBacked,
    this.isReadOnlyCache = false,
  });

  static const local = RepositoryStorageStatus(
    label: 'Local device',
    isServerBacked: false,
  );

  final String label;
  final bool isServerBacked;
  final bool isReadOnlyCache;
}

abstract class InvestmentRepository {
  List<Asset> get allAssets;
  RepositoryStorageStatus get storageStatus => RepositoryStorageStatus.local;

  Future<List<Asset>> searchAssets(String query) async {
    final trimmed = query.trim();
    final remote =
        trimmed.isEmpty ||
            trimmed.runes.length > 50 ||
            storageStatus.isReadOnlyCache
        ? const <Asset>[]
        : await searchMarketAssets(trimmed);
    final catalog = allAssets;
    final knownTickers = {
      for (final asset in catalog) asset.ticker.toUpperCase(),
    };
    final match = trimmed.toLowerCase();
    return [
      for (final asset in catalog)
        if (asset.ticker.toLowerCase().contains(match) ||
            asset.name.toLowerCase().contains(match))
          asset,
      if (!storageStatus.isReadOnlyCache)
        for (final asset in remote)
          if (knownTickers.add(asset.ticker.toUpperCase())) asset,
    ];
  }

  Future<List<Asset>> searchMarketAssets(String query) async => const [];

  /// Returns null when a map is unavailable.
  Future<MarketMap?> fetchMarketMap(String market);

  Future<PortfolioSnapshot> getSnapshot();
  Future<PortfolioSnapshot> refresh();
  Future<bool> reconnect() async => false;
  Future<BrokerSyncOutcome?> syncBrokers() async => null;
  Future<PortfolioSnapshot> refreshMarketData({
    Set<MarketDataCategory> categories = allMarketDataCategories,
  }) => refresh();
  Future<PerformanceHistory?> getPerformanceHistory(
    PortfolioSnapshot live, {
    required DateTime now,
    bool retry = false,
  }) async => null;

  Future<AssetPriceHistory> fetchAssetPriceHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  });
  Future<AssetPriceHistory> fetchIndicatorHistory(
    MarketIndicator indicator, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
  }) async => AssetPriceHistory.unavailable(
    asset: indicator.historyAsset,
    range: range,
    source: 'local-cache',
  );

  Future<List<MarketIndicator>> getMarketIndicators();
  Future<List<TransactionRecord>> getTransactions();
  Future<void> addTransaction(TransactionRecord transaction);
  Future<AssetProfile?> getAssetProfile(String assetTicker);
  Future<AssetProfile> saveAssetProfile({
    required String assetTicker,
    required String? nameOverride,
    required String? sectorOverride,
    required String memo,
  });
  Future<List<TradeJournalEntry>> getEntries();
  Future<void> saveEntry(TradeJournalEntry entry);
  Future<List<Note>> getNotes();
  Future<void> saveNote(Note note, {Iterable<Asset> linkedAssets = const []});
  Future<void> deleteNote(String id);
  void close() {}
}
