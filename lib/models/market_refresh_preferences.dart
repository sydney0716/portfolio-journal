enum MarketDataCategory {
  crypto('Crypto'),
  securities('Stocks & ETFs'),
  fx('FX');

  const MarketDataCategory(this.label);

  final String label;
}

enum MarketRefreshInterval {
  oneMinute('Every minute', Duration(minutes: 1)),
  fiveMinutes('Every 5 minutes', Duration(minutes: 5)),
  fifteenMinutes('Every 15 minutes', Duration(minutes: 15)),
  thirtyMinutes('Every 30 minutes', Duration(minutes: 30)),
  oneHour('Every hour', Duration(hours: 1)),
  fourHours('Every 4 hours', Duration(hours: 4)),
  daily('Daily', Duration(days: 1)),
  manual('Manual only', null);

  const MarketRefreshInterval(this.label, this.duration);

  final String label;
  final Duration? duration;
}

const allMarketDataCategories = {
  MarketDataCategory.crypto,
  MarketDataCategory.securities,
  MarketDataCategory.fx,
};

class MarketRefreshPreferences {
  const MarketRefreshPreferences({
    this.crypto = MarketRefreshInterval.oneHour,
    this.securities = MarketRefreshInterval.oneHour,
    this.fx = MarketRefreshInterval.oneHour,
    this.cryptoLastAttemptAt,
    this.securitiesLastAttemptAt,
    this.fxLastAttemptAt,
  });

  factory MarketRefreshPreferences.fromJson(Map<String, dynamic> json) {
    final intervals = json['intervals'] is Map<String, dynamic>
        ? json['intervals'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final lastAttempts = json['lastAttempts'] is Map<String, dynamic>
        ? json['lastAttempts'] as Map<String, dynamic>
        : const <String, dynamic>{};
    return MarketRefreshPreferences(
      crypto: _intervalFromJson(intervals[MarketDataCategory.crypto.name]),
      securities: _intervalFromJson(
        intervals[MarketDataCategory.securities.name],
      ),
      fx: _intervalFromJson(intervals[MarketDataCategory.fx.name]),
      cryptoLastAttemptAt: _dateFromJson(
        lastAttempts[MarketDataCategory.crypto.name],
      ),
      securitiesLastAttemptAt: _dateFromJson(
        lastAttempts[MarketDataCategory.securities.name],
      ),
      fxLastAttemptAt: _dateFromJson(lastAttempts[MarketDataCategory.fx.name]),
    );
  }

  final MarketRefreshInterval crypto;
  final MarketRefreshInterval securities;
  final MarketRefreshInterval fx;
  final DateTime? cryptoLastAttemptAt;
  final DateTime? securitiesLastAttemptAt;
  final DateTime? fxLastAttemptAt;

  MarketRefreshInterval intervalFor(MarketDataCategory category) {
    return switch (category) {
      MarketDataCategory.crypto => crypto,
      MarketDataCategory.securities => securities,
      MarketDataCategory.fx => fx,
    };
  }

  DateTime? lastAttemptAtFor(MarketDataCategory category) {
    return switch (category) {
      MarketDataCategory.crypto => cryptoLastAttemptAt,
      MarketDataCategory.securities => securitiesLastAttemptAt,
      MarketDataCategory.fx => fxLastAttemptAt,
    };
  }

  MarketRefreshPreferences withInterval(
    MarketDataCategory category,
    MarketRefreshInterval interval,
  ) {
    return MarketRefreshPreferences(
      crypto: category == MarketDataCategory.crypto ? interval : crypto,
      securities: category == MarketDataCategory.securities
          ? interval
          : securities,
      fx: category == MarketDataCategory.fx ? interval : fx,
      cryptoLastAttemptAt: cryptoLastAttemptAt,
      securitiesLastAttemptAt: securitiesLastAttemptAt,
      fxLastAttemptAt: fxLastAttemptAt,
    );
  }

  MarketRefreshPreferences recordAttempt(
    Set<MarketDataCategory> categories,
    DateTime attemptedAt,
  ) {
    final utcAttemptedAt = attemptedAt.toUtc();
    return MarketRefreshPreferences(
      crypto: crypto,
      securities: securities,
      fx: fx,
      cryptoLastAttemptAt: categories.contains(MarketDataCategory.crypto)
          ? utcAttemptedAt
          : cryptoLastAttemptAt,
      securitiesLastAttemptAt:
          categories.contains(MarketDataCategory.securities)
          ? utcAttemptedAt
          : securitiesLastAttemptAt,
      fxLastAttemptAt: categories.contains(MarketDataCategory.fx)
          ? utcAttemptedAt
          : fxLastAttemptAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'schemaVersion': 1,
      'intervals': {
        MarketDataCategory.crypto.name: crypto.name,
        MarketDataCategory.securities.name: securities.name,
        MarketDataCategory.fx.name: fx.name,
      },
      'lastAttempts': {
        MarketDataCategory.crypto.name: cryptoLastAttemptAt?.toIso8601String(),
        MarketDataCategory.securities.name: securitiesLastAttemptAt
            ?.toIso8601String(),
        MarketDataCategory.fx.name: fxLastAttemptAt?.toIso8601String(),
      },
    };
  }

  static MarketRefreshInterval _intervalFromJson(Object? value) {
    if (value is String) {
      for (final interval in MarketRefreshInterval.values) {
        if (interval.name == value) return interval;
      }
    }
    return MarketRefreshInterval.oneHour;
  }

  static DateTime? _dateFromJson(Object? value) {
    if (value is! String) return null;
    return DateTime.tryParse(value)?.toUtc();
  }
}
