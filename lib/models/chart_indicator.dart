enum ChartIndicatorGroup {
  movingAverages('Moving averages', [
    ChartIndicatorKind.movingAverage,
    ChartIndicatorKind.ema,
  ]),
  channels('Channels', [
    ChartIndicatorKind.bollingerBands,
    ChartIndicatorKind.keltnerChannels,
    ChartIndicatorKind.donchianChannels,
  ]),
  trend('Trend', [ChartIndicatorKind.superTrend, ChartIndicatorKind.dmi]),
  oscillators('Oscillators', [
    ChartIndicatorKind.rsi,
    ChartIndicatorKind.macd,
    ChartIndicatorKind.kdj,
  ]),
  volatility('Volatility', [ChartIndicatorKind.atr]),
  volume('Volume', [ChartIndicatorKind.mfi, ChartIndicatorKind.obv]);

  const ChartIndicatorGroup(this.label, this.kinds);

  final String label;
  final List<ChartIndicatorKind> kinds;
}

enum ChartIndicatorKind {
  movingAverage('Moving Average', 'MA', [
    IndicatorParameter('period', 'Period', 1, 500, 20),
  ]),
  bollingerBands('Bollinger Bands', 'BB', [
    IndicatorParameter('period', 'Period', 2, 500, 20),
    IndicatorParameter('width', 'Width', .1, 5, 2.0, decimals: 1),
  ]),
  ema('Exponential Moving Average', 'EMA', [
    IndicatorParameter('period', 'Period', 1, 500, 20),
  ]),
  keltnerChannels('Keltner Channels', 'KC', [
    IndicatorParameter('period', 'Period', 1, 500, 20),
    IndicatorParameter('width', 'Width', .1, 10, 2.0, decimals: 1),
    IndicatorParameter('atrPeriod', 'ATR period', 1, 100, 10),
  ]),
  donchianChannels('Donchian Channels', 'DC', [
    IndicatorParameter('period', 'Period', 1, 500, 20),
  ]),
  superTrend('SuperTrend', 'ST', [
    IndicatorParameter('atrPeriod', 'ATR period', 1, 100, 10),
    IndicatorParameter('multiplier', 'Multiplier', .1, 10, 3.0, decimals: 1),
  ]),
  rsi('Relative Strength Index', 'RSI', [
    IndicatorParameter('period', 'Period', 2, 100, 14),
  ]),
  macd('Moving Average Convergence Divergence', 'MACD', [
    IndicatorParameter('fast', 'Fast', 1, 200, 12),
    IndicatorParameter('slow', 'Slow', 1, 200, 26),
    IndicatorParameter('signal', 'Signal', 1, 200, 9),
  ]),
  kdj('Stochastic Oscillator', 'KDJ', [
    IndicatorParameter('period', 'Period', 1, 100, 9),
    IndicatorParameter('k', 'K', 1, 100, 3),
    IndicatorParameter('d', 'D', 1, 100, 3),
  ]),
  dmi('Directional Movement Index', 'DMI', [
    IndicatorParameter('period', 'Period', 1, 100, 14),
    IndicatorParameter('adxSmoothing', 'ADX smoothing', 1, 50, 14),
  ]),
  atr('Average True Range', 'ATR', [
    IndicatorParameter('period', 'Period', 1, 100, 14),
  ]),
  mfi('Money Flow Index', 'MFI', [
    IndicatorParameter('period', 'Period', 1, 100, 14),
  ]),
  obv('On-Balance Volume', 'OBV', []);

  const ChartIndicatorKind(this.label, this.abbreviation, this.parameters);
  final String label;
  final String abbreviation;
  final List<IndicatorParameter> parameters;

  bool get isBand => switch (this) {
    bollingerBands || keltnerChannels || donchianChannels => true,
    _ => false,
  };

  bool get isOverlay =>
      isBand ||
      switch (this) {
        movingAverage || ema || superTrend => true,
        _ => false,
      };
}

class IndicatorParameter {
  const IndicatorParameter(
    this.key,
    this.label,
    this.min,
    this.max,
    this.initial, {
    this.decimals = 0,
  });

  final String key;
  final String label;
  final num min;
  final num max;
  final num initial;
  final int decimals;

  bool accepts(Object? value) {
    if (value is! num || !value.isFinite || value < min || value > max) {
      return false;
    }
    final scaled = decimals == 0 ? value : value * 10;
    return scaled == scaled.round();
  }

  String? validate(String? input) {
    final text = input?.trim() ?? '';
    final pattern = decimals == 0 ? r'^\d+$' : r'^\d+(\.\d)?$|^\.\d$';
    if (RegExp(pattern).hasMatch(text) && accepts(num.tryParse(text))) {
      return null;
    }
    return decimals == 0
        ? 'Whole number $min–$max'
        : '$min–$max, up to one decimal';
  }
}

class ChartIndicator {
  const ChartIndicator._(this.kind, this.enabled, this._values);

  static const maxCount = 10;
  static const defaults = [
    ChartIndicator._(ChartIndicatorKind.movingAverage, true, {'period': 20}),
    ChartIndicator._(ChartIndicatorKind.movingAverage, true, {'period': 60}),
  ];

  factory ChartIndicator.initial(ChartIndicatorKind kind) => ChartIndicator._(
    kind,
    true,
    Map.unmodifiable({
      for (final parameter in kind.parameters) parameter.key: parameter.initial,
    }),
  );

  final ChartIndicatorKind kind;
  final bool enabled;
  final Map<String, num> _values;

  num operator [](String key) => _values[key]!;
  int integer(String key) => this[key].toInt();
  String get label => [
    kind.abbreviation,
    for (final parameter in kind.parameters)
      if (this[parameter.key] == this[parameter.key].round())
        this[parameter.key].toInt()
      else
        this[parameter.key],
  ].join(' ');

  ChartIndicator withEnabled(bool enabled) =>
      ChartIndicator._(kind, enabled, _values);

  static ChartIndicator? tryCreate(
    ChartIndicatorKind kind,
    Map<String, Object?> values, {
    required bool enabled,
  }) {
    for (final parameter in kind.parameters) {
      if (!parameter.accepts(values[parameter.key])) return null;
    }
    if (kind == ChartIndicatorKind.macd &&
        (values['fast'] as num) >= (values['slow'] as num)) {
      return null;
    }
    return ChartIndicator._(
      kind,
      enabled,
      Map.unmodifiable({
        for (final parameter in kind.parameters)
          parameter.key: values[parameter.key] as num,
      }),
    );
  }

  static ChartIndicator? fromJson(Object? json) {
    if (json is! Map<String, dynamic> || json['enabled'] is! bool) return null;
    final kind = ChartIndicatorKind.values
        .where((kind) => kind.name == json['kind'])
        .firstOrNull;
    if (kind == null) return null;
    return tryCreate(kind, json, enabled: json['enabled'] as bool);
  }

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'enabled': enabled,
    ..._values,
  };
}
