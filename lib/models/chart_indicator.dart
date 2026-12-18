enum ChartIndicatorKind {
  movingAverage('Moving average', 'MA', [
    IndicatorParameter('period', 'Period', 1, 500, 20),
  ]),
  bollingerBands('Bollinger Bands', 'BB', [
    IndicatorParameter('period', 'Period', 2, 500, 20),
    IndicatorParameter('width', 'Width', .1, 5, 2.0, decimals: 1),
  ]),
  rsi('RSI', 'RSI', [IndicatorParameter('period', 'Period', 2, 100, 14)]),
  macd('MACD', 'MACD', [
    IndicatorParameter('fast', 'Fast', 1, 200, 12),
    IndicatorParameter('slow', 'Slow', 1, 200, 26),
    IndicatorParameter('signal', 'Signal', 1, 200, 9),
  ]);

  const ChartIndicatorKind(this.label, this.abbreviation, this.parameters);
  final String label;
  final String abbreviation;
  final List<IndicatorParameter> parameters;

  bool get isOverlay => this == movingAverage || this == bollingerBands;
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
