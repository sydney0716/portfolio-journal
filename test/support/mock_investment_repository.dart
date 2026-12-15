import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/investment_repository.dart';
import 'package:portfolio_journal/services/broker_import.dart';

class MockInvestmentRepository extends InvestmentRepository {
  @override
  Future<BrokerSyncResult?> syncBrokers({
    required Future<bool> Function(int transactionCount) confirmReplacement,
  }) async => throw const BrokerImportException('Broker sync is unavailable.');

  MockInvestmentRepository.seeded({
    this._marketIndicators = const [],
    this._marketMaps = const {},
  }) : _assets = _seedAssets(),
       _cashBalances = const {'KRW': 50000000, 'USD': 80000},
       _exchangeRates = const {'KRW': 1, 'USD': 1375},
       _lastRefresh = DateTime.now().subtract(const Duration(hours: 6)) {
    _holdings = [
      Holding(
        asset: _assets['AAPL']!,
        quantity: 42,
        averagePrice: 174.20,
        latestPrice: 196.45,
        dayChangePercent: 0.012,
      ),
      Holding(
        asset: _assets['MSFT']!,
        quantity: 18,
        averagePrice: 386,
        latestPrice: 447.35,
        dayChangePercent: 0.006,
      ),
      Holding(
        asset: _assets['NVDA']!,
        quantity: 26,
        averagePrice: 92.80,
        latestPrice: 119.60,
        dayChangePercent: 0.021,
      ),
      Holding(
        asset: _assets['SPY']!,
        quantity: 35,
        averagePrice: 515.25,
        latestPrice: 548.10,
        dayChangePercent: 0.004,
      ),
      Holding(
        asset: _assets['TSLA']!,
        quantity: 12,
        averagePrice: 248.70,
        latestPrice: 220.30,
        dayChangePercent: -0.018,
      ),
      Holding(
        asset: _assets['005930.KS']!,
        quantity: 90,
        averagePrice: 62100,
        latestPrice: 58400,
        dayChangePercent: -0.007,
      ),
      Holding(
        asset: _assets['KRW-BTC']!,
        quantity: 0.18,
        averagePrice: 92000000,
        latestPrice: 103500000,
        dayChangePercent: 0.025,
      ),
      Holding(
        asset: _assets['KRW-ETH']!,
        quantity: 2.4,
        averagePrice: 3900000,
        latestPrice: 4250000,
        dayChangePercent: 0.018,
      ),
    ];
    _transactions = _seedTransactions(_assets);
    _journalEntries = [
      TradeJournalEntry(
        id: 'jrnl-1001',
        transactionId: 'txn-1001',
        asset: _assets['NVDA']!,
        side: TransactionSide.buy,
        date: DateTime(2026, 5, 21),
        memo: 'Position remains within concentration limit.',
        investmentRationale:
            'Business quality and portfolio fit support the position.',
        postTradeEvaluation: 'Review after the next earnings cycle.',
        tags: const ['semiconductor', 'review'],
      ),
      TradeJournalEntry(
        id: 'jrnl-1002',
        transactionId: 'txn-1002',
        asset: _assets['TSLA']!,
        side: TransactionSide.sell,
        date: DateTime(2026, 5, 7),
        memo: 'Trimmed instead of a full exit.',
        investmentRationale: 'Reduced an oversized volatile position.',
        postTradeEvaluation: 'Revisit only if fundamentals stabilize.',
        tags: const ['risk', 'rebalance'],
      ),
    ];
  }

  final Map<String, Asset> _assets;
  final Map<String, MarketMap> _marketMaps;
  late List<Holding> _holdings;
  late List<TransactionRecord> _transactions;
  late List<TradeJournalEntry> _journalEntries;
  final Map<String, double> _cashBalances;
  final Map<String, double> _exchangeRates;
  final List<MarketIndicator> _marketIndicators;
  final Map<String, AssetProfile> _assetProfiles = {};
  final Map<String, Note> _notes = {};
  DateTime _lastRefresh;

  @override
  List<Asset> get allAssets {
    final assets = _assets.values.toList()
      ..sort((a, b) => a.ticker.compareTo(b.ticker));
    return List.unmodifiable(assets);
  }

  @override
  Future<PortfolioSnapshot> getSnapshot() async {
    final projection = _projectPortfolio();
    return PortfolioSnapshot(
      holdings: projection.holdings,
      cashBalances: projection.cashBalances,
      baseCurrency: projection.baseCurrency,
      exchangeRates: projection.exchangeRates,
      refreshedAt: _lastRefresh,
      realizedGainLoss: projection.realizedGainLoss,
      calculationPolicyVersion: PortfolioAccounting.policyVersion,
      priceFreshness: DataFreshness(asOf: _lastRefresh, source: 'sample-cache'),
      fxFreshness: DataFreshness(asOf: _lastRefresh, source: 'sample-cache'),
    );
  }

  @override
  Future<MarketMap?> fetchMarketMap(String market) async =>
      storageStatus.isReadOnlyCache ? null : _marketMaps[market];

  @override
  Future<PortfolioSnapshot> refresh() async {
    _lastRefresh = DateTime.now();
    return getSnapshot();
  }

  @override
  Future<AssetPriceHistory> fetchAssetPriceHistory(
    Asset asset, {
    MarketHistoryRange range = MarketHistoryRange.sixMonths,
    MarketHistoryInterval interval = MarketHistoryInterval.oneDay,
  }) async => AssetPriceHistory.unavailable(
    asset: asset,
    range: range,
    source: 'local-cache',
  );

  @override
  Future<List<MarketIndicator>> getMarketIndicators() async {
    return List.unmodifiable(_marketIndicators);
  }

  @override
  Future<List<TransactionRecord>> getTransactions() async {
    final transactions = [..._transactions]
      ..sort((a, b) => b.date.compareTo(a.date));
    return List.unmodifiable(transactions);
  }

  @override
  Future<void> addTransaction(TransactionRecord transaction) async {
    _projectPortfolio(transactions: [..._transactions, transaction]);
    _transactions.add(transaction);
    _assets[transaction.asset.ticker] = transaction.asset;
  }

  @override
  Future<AssetProfile?> getAssetProfile(String assetTicker) async {
    return _assetProfiles[assetTicker.toUpperCase()];
  }

  @override
  Future<AssetProfile> saveAssetProfile({
    required String assetTicker,
    required String? nameOverride,
    required String? sectorOverride,
    required String memo,
  }) async {
    final asset = _assets[assetTicker];
    if (asset == null) throw StateError('Unknown asset $assetTicker.');
    String? normalize(String? value) {
      final trimmed = value?.trim();
      if (trimmed == null || trimmed.isEmpty) return null;
      if (trimmed != value) {
        throw const FormatException(
          'Asset profile overrides cannot have surrounding whitespace.',
        );
      }
      return value;
    }

    final key = assetTicker.toUpperCase();
    final existing = _assetProfiles[key];
    final saved = existing == null
        ? AssetProfile.create(
            assetTicker: asset.ticker,
            nameOverride: normalize(nameOverride),
            sectorOverride: normalize(sectorOverride),
            memo: memo,
          )
        : existing.withEdits(
            nameOverride: normalize(nameOverride),
            sectorOverride: normalize(sectorOverride),
            memo: memo,
          );
    _assetProfiles[key] = saved;
    return saved;
  }

  @override
  Future<List<TradeJournalEntry>> getEntries() async {
    final entries = [..._journalEntries]
      ..sort((a, b) => b.date.compareTo(a.date));
    return List.unmodifiable(entries);
  }

  @override
  Future<void> saveEntry(TradeJournalEntry entry) async {
    final index = _journalEntries.indexWhere((item) => item.id == entry.id);
    if (index >= 0) {
      _journalEntries[index] = entry;
    } else {
      _journalEntries.add(entry);
    }
    _assets[entry.asset.ticker] = entry.asset;
  }

  @override
  Future<List<Note>> getNotes() async =>
      _notes.values.toList()..sort((a, b) => b.date.compareTo(a.date));

  @override
  Future<void> saveNote(
    Note note, {
    Iterable<Asset> linkedAssets = const [],
  }) async {
    if (storageStatus.isReadOnlyCache) throw StateError('Read-only cache');
    for (final asset in [?note.asset, ...linkedAssets]) {
      _assets.putIfAbsent(asset.ticker, () => asset);
    }
    _notes[note.id] = note;
  }

  @override
  Future<void> deleteNote(String id) async {
    if (storageStatus.isReadOnlyCache) throw StateError('Read-only cache');
    _notes.remove(id);
  }

  PortfolioAccountingResult _projectPortfolio({
    List<TransactionRecord>? transactions,
  }) {
    return PortfolioAccounting.project(
      openingHoldings: const [],
      openingCashBalances: _cashBalances,
      transactions: transactions ?? _transactions,
      latestPrices: {
        for (final holding in _holdings)
          holding.asset.ticker: holding.latestPrice,
      },
      latestDayChanges: {
        for (final holding in _holdings)
          if (holding.dayChangePercent != null)
            holding.asset.ticker: holding.dayChangePercent!,
      },
      baseCurrency: 'KRW',
      exchangeRates: _exchangeRates,
    );
  }

  static Map<String, Asset> _seedAssets() {
    const assets = [
      Asset(
        ticker: 'AAPL',
        name: 'Apple Inc.',
        type: AssetType.stock,
        market: 'US',
        sector: 'Technology',
      ),
      Asset(
        ticker: 'MSFT',
        name: 'Microsoft Corp.',
        type: AssetType.stock,
        market: 'US',
        sector: 'Technology',
      ),
      Asset(
        ticker: 'NVDA',
        name: 'NVIDIA Corp.',
        type: AssetType.stock,
        market: 'US',
        sector: 'Semiconductors',
      ),
      Asset(
        ticker: 'TSLA',
        name: 'Tesla Inc.',
        type: AssetType.stock,
        market: 'US',
        sector: 'Consumer Discretionary',
      ),
      Asset(
        ticker: 'SPY',
        name: 'SPDR S&P 500 ETF',
        type: AssetType.etf,
        market: 'US',
        sector: 'Index ETF',
      ),
      Asset(
        ticker: '005930.KS',
        name: 'Samsung Electronics',
        type: AssetType.stock,
        market: 'KR',
        sector: 'Semiconductors',
        currency: 'KRW',
      ),
      Asset(
        ticker: 'KRW-BTC',
        name: 'Bitcoin',
        type: AssetType.crypto,
        market: 'Upbit',
        sector: 'Crypto',
        currency: 'KRW',
      ),
      Asset(
        ticker: 'KRW-ETH',
        name: 'Ethereum',
        type: AssetType.crypto,
        market: 'Upbit',
        sector: 'Crypto',
        currency: 'KRW',
      ),
    ];
    return {for (final asset in assets) asset.ticker: asset};
  }

  static List<TransactionRecord> _seedTransactions(Map<String, Asset> assets) {
    TransactionRecord buy(
      String id,
      String ticker,
      DateTime date,
      double quantity,
      double price,
    ) {
      return TransactionRecord(
        id: id,
        asset: assets[ticker]!,
        side: TransactionSide.buy,
        date: date,
        quantity: quantity,
        price: price,
        fees: 0,
        tax: 0,
        memo: 'Seed ledger position.',
      );
    }

    return [
      buy('seed-aapl', 'AAPL', DateTime(2026, 1, 2), 42, 174.20),
      buy('seed-msft', 'MSFT', DateTime(2026, 1, 3), 18, 386),
      buy('seed-nvda', 'NVDA', DateTime(2026, 1, 4), 16, 82.70),
      buy('seed-spy', 'SPY', DateTime(2026, 1, 5), 27, 509.75),
      buy('seed-tsla', 'TSLA', DateTime(2026, 1, 6), 17, 248.70),
      buy('seed-samsung', '005930.KS', DateTime(2026, 1, 7), 90, 62100),
      buy('seed-btc', 'KRW-BTC', DateTime(2026, 1, 8), 0.18, 92000000),
      buy('seed-eth', 'KRW-ETH', DateTime(2026, 1, 9), 2.4, 3900000),
      buy('txn-1003', 'SPY', DateTime(2026, 4, 28), 8, 533.80),
      TransactionRecord(
        id: 'txn-1002',
        asset: assets['TSLA']!,
        side: TransactionSide.sell,
        date: DateTime(2026, 5, 7),
        quantity: 5,
        price: 234,
        fees: 1.25,
        tax: 0,
        memo: 'Reduced exposure after a volatility spike.',
      ),
      TransactionRecord(
        id: 'txn-1001',
        asset: assets['NVDA']!,
        side: TransactionSide.buy,
        date: DateTime(2026, 5, 21),
        quantity: 10,
        price: 110.20,
        fees: 1.10,
        tax: 0,
        memo: 'Added on post-earnings consolidation.',
      ),
    ];
  }
}
