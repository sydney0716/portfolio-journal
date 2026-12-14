import '../models/models.dart';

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

  Future<PortfolioSnapshot> getSnapshot();
  Future<PortfolioSnapshot> refresh();
  Future<bool> reconnect() async => false;
  Future<PortfolioSnapshot> refreshMarketData({
    Set<MarketDataCategory> categories = allMarketDataCategories,
  }) => refresh();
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
  Future<void> saveNote(Note note);
  Future<void> deleteNote(String id);
  void close() {}
}
