import '../models/models.dart';

class RepositoryStorageStatus {
  const RepositoryStorageStatus({
    required this.label,
    required this.detail,
    required this.isServerBacked,
    this.isReadOnlyCache = false,
  });

  static const local = RepositoryStorageStatus(
    label: 'Local device',
    detail: 'This device is the source of truth.',
    isServerBacked: false,
  );

  final String label;
  final String detail;
  final bool isServerBacked;
  final bool isReadOnlyCache;
}

abstract class InvestmentRepository {
  List<Asset> get allAssets;

  Future<PortfolioSnapshot> getSnapshot();
  Future<PortfolioSnapshot> refresh();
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
}

abstract interface class MarketDataRefreshRepository {
  Future<PortfolioSnapshot> refreshMarketData({
    Set<MarketDataCategory> categories = allMarketDataCategories,
  });
}

abstract interface class AssetPriceHistoryRepository {
  Future<AssetPriceHistory> fetchAssetPriceHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  });
}

abstract interface class RepositoryStorageStatusProvider {
  RepositoryStorageStatus get storageStatus;
}

extension InvestmentRepositoryStorageStatus on InvestmentRepository {
  RepositoryStorageStatus get effectiveStorageStatus {
    final repository = this;
    if (repository is RepositoryStorageStatusProvider) {
      return (repository as RepositoryStorageStatusProvider).storageStatus;
    }
    return RepositoryStorageStatus.local;
  }
}

extension InvestmentRepositoryMarketDataRefresh on InvestmentRepository {
  Future<PortfolioSnapshot> refreshSelectedMarketData({
    Set<MarketDataCategory> categories = allMarketDataCategories,
  }) {
    final repository = this;
    if (repository is MarketDataRefreshRepository) {
      return (repository as MarketDataRefreshRepository).refreshMarketData(
        categories: categories,
      );
    }
    return refresh();
  }
}

extension InvestmentRepositoryAssetPriceHistory on InvestmentRepository {
  Future<AssetPriceHistory> fetchPriceHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) {
    final repository = this;
    if (repository is AssetPriceHistoryRepository) {
      return (repository as AssetPriceHistoryRepository).fetchAssetPriceHistory(
        asset,
        range: range,
        interval: interval,
      );
    }
    return Future.value(
      AssetPriceHistory.unavailable(
        asset: asset,
        range: range,
        source: 'local-cache',
        message: 'Price history is available only in server mode.',
      ),
    );
  }
}

abstract interface class RepositoryResourceOwner {
  void close();
}
