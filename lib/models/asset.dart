enum AssetType { stock, etf, crypto, cash, other }

class Asset {
  const Asset({
    required this.ticker,
    required this.name,
    required this.type,
    required this.market,
    required this.sector,
    this.currency = 'USD',
  });

  final String ticker;
  final String name;
  final AssetType type;
  final String market;
  final String sector;
  final String currency;

  factory Asset.fromJson(Map<String, dynamic> json) {
    final ticker = json['ticker'] as String;
    final market = json['market'] as String;
    final normalizedTicker = ticker.toUpperCase();
    final normalizedMarket = market.toUpperCase();
    final currency =
        normalizedMarket == 'KR' ||
            normalizedTicker.endsWith('.KS') ||
            normalizedTicker.endsWith('.KQ')
        ? 'KRW'
        : json['currency'] as String? ?? 'USD';
    return Asset(
      ticker: ticker,
      name: json['name'] as String,
      type: AssetType.values.byName(json['type'] as String),
      market: market,
      sector: json['sector'] as String,
      currency: currency,
    );
  }

  String get displayType {
    return switch (type) {
      AssetType.stock => 'Stock',
      AssetType.etf => 'ETF',
      AssetType.crypto => 'Crypto',
      AssetType.cash => 'Cash',
      AssetType.other => 'Other',
    };
  }

  bool get isKoreanListing {
    final normalizedMarket = market.toUpperCase();
    final normalizedTicker = ticker.toUpperCase();
    return normalizedMarket == 'KR' ||
        normalizedTicker.endsWith('.KS') ||
        normalizedTicker.endsWith('.KQ');
  }

  double normalizeListedPrice(double price) {
    if (type == AssetType.cash ||
        !isKoreanListing ||
        !price.isFinite ||
        price <= 0 ||
        price >= 1000) {
      return price;
    }
    if (price == price.roundToDouble()) return price;
    return price * 1000;
  }

  String get chartLabel {
    if (isKoreanListing && name.trim().isNotEmpty) return name;
    return ticker;
  }

  Map<String, dynamic> toJson() {
    return {
      'ticker': ticker,
      'name': name,
      'type': type.name,
      'market': market,
      'sector': sector,
      'currency': currency,
    };
  }
}
