class MarketMap {
  const MarketMap({
    required this.market,
    required this.asOf,
    required this.isOpen,
    required this.sectors,
  });

  factory MarketMap.fromJson(Map<String, dynamic> json) {
    if (json case {
      'market': String market,
      'asOf': String timestamp,
      'isOpen': bool isOpen,
      'sectors': List<dynamic> sectors,
    }) {
      final asOf = DateTime.tryParse(timestamp);
      if (market.isNotEmpty && asOf != null && sectors.isNotEmpty) {
        return MarketMap(
          market: market,
          asOf: asOf.toUtc(),
          isOpen: isOpen,
          sectors: List.unmodifiable(sectors.map(MarketMapSector._fromJson)),
        );
      }
    }
    throw const FormatException('Invalid market map.');
  }

  final String market;
  final DateTime asOf;
  final bool isOpen;
  final List<MarketMapSector> sectors;
}

class MarketMapSector {
  const MarketMapSector({
    required this.name,
    required this.marketCap,
    required this.tiles,
  });

  factory MarketMapSector._fromJson(Object? json) {
    if (json case {
      'name': String name,
      'marketCap': num marketCap,
      'tiles': List<dynamic> tiles,
    } when name.isNotEmpty && _positive(marketCap) && tiles.isNotEmpty) {
      return MarketMapSector(
        name: name,
        marketCap: marketCap.toDouble(),
        tiles: List.unmodifiable(tiles.map(MarketMapTile._fromJson)),
      );
    }
    throw const FormatException('Invalid market map sector.');
  }

  final String name;
  final double marketCap;
  final List<MarketMapTile> tiles;
}

class MarketMapTile {
  const MarketMapTile({
    required this.ticker,
    required this.name,
    required this.marketCap,
    required this.price,
    required this.changePercent,
    required this.currency,
  });

  factory MarketMapTile._fromJson(Object? json) {
    if (json
        case {
          'ticker': String ticker,
          'name': String name,
          'marketCap': num marketCap,
          'price': num price,
          'changePercent': num changePercent,
          'currency': String currency,
        }
        when ticker.isNotEmpty &&
            name.isNotEmpty &&
            _positive(marketCap) &&
            _positive(price) &&
            changePercent.isFinite &&
            currency.isNotEmpty) {
      return MarketMapTile(
        ticker: ticker,
        name: name,
        marketCap: marketCap.toDouble(),
        price: price.toDouble(),
        changePercent: changePercent.toDouble(),
        currency: currency,
      );
    }
    throw const FormatException('Invalid market map tile.');
  }

  final String ticker;
  final String name;
  final double marketCap;
  final double price;
  final double changePercent;
  final String currency;
}

bool _positive(num value) => value.isFinite && value > 0;
