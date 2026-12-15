import '../models/asset_price_history.dart';
import 'technical_indicators.dart';

enum NoteCommandInput { asset, period, deviation }

enum NoteValueFormat { price, percent, number, bands }

class NoteCommandOptions {
  const NoteCommandOptions({this.period, this.deviation});

  final int? period;
  final double? deviation;
}

typedef NoteCommandValue = ({double value, double? lower});

class NoteCommand {
  const NoteCommand({
    required this.label,
    required this.format,
    required this._compute,
    this.inputs = const [NoteCommandInput.asset],
    this.defaults = const NoteCommandOptions(),
    this.periodChoices = const [],
    this.extraCandles = 0,
  });

  final String label;
  final NoteValueFormat format;
  final List<NoteCommandInput> inputs;
  final NoteCommandValue? Function(List<AssetPriceCandle>, NoteCommandOptions)
  _compute;
  final NoteCommandOptions defaults;
  final List<int> periodChoices;
  final int extraCandles;

  bool get isIndicator => inputs.contains(NoteCommandInput.period);
  bool get hasDeviation => inputs.contains(NoteCommandInput.deviation);
  bool get showsLive => format != NoteValueFormat.percent;

  bool accepts(NoteCommandOptions options) {
    final period = options.period;
    final deviation = options.deviation;
    return (isIndicator == (period != null)) &&
        (period == null ||
            (period > 0 &&
                (periodChoices.isEmpty || periodChoices.contains(period)))) &&
        (hasDeviation == (deviation != null)) &&
        (deviation == null || (deviation.isFinite && deviation > 0));
  }

  bool hasEnoughCandles(int count, NoteCommandOptions options) =>
      count - extraCandles >= (options.period ?? 1);

  NoteCommandValue? compute(
    List<AssetPriceCandle> candles,
    NoteCommandOptions options,
  ) => accepts(options) && hasEnoughCandles(candles.length, options)
      ? _compute(candles, options)
      : null;
}

const noteCommands = {
  'price': NoteCommand(
    label: '/price',
    format: NoteValueFormat.price,
    compute: _lastClose,
  ),
  'change': NoteCommand(
    label: '/change',
    format: NoteValueFormat.percent,
    compute: _dailyChange,
    extraCandles: 1,
  ),
  'ma': NoteCommand(
    label: '/ma',
    format: NoteValueFormat.price,
    inputs: [NoteCommandInput.asset, NoteCommandInput.period],
    defaults: NoteCommandOptions(period: 20),
    periodChoices: [5, 20, 60, 120],
    compute: _movingAverage,
  ),
  'bb': NoteCommand(
    label: '/bb',
    format: NoteValueFormat.bands,
    inputs: [
      NoteCommandInput.asset,
      NoteCommandInput.period,
      NoteCommandInput.deviation,
    ],
    defaults: NoteCommandOptions(period: 20, deviation: 2),
    compute: _bands,
  ),
  'rsi': NoteCommand(
    label: '/rsi',
    format: NoteValueFormat.number,
    inputs: [NoteCommandInput.asset, NoteCommandInput.period],
    defaults: NoteCommandOptions(period: 14),
    extraCandles: 1,
    compute: _rsi,
  ),
};

// Match the day windows used by the market history endpoint.
const noteIndicatorHistoryWindows = {
  MarketHistoryRange.threeMonths: Duration(days: 93),
  MarketHistoryRange.sixMonths: Duration(days: 186),
  MarketHistoryRange.oneYear: Duration(days: 366),
};

NoteCommandValue? _singleValue(double? value) =>
    value == null || !value.isFinite ? null : (value: value, lower: null);

NoteCommandValue? _lastClose(
  List<AssetPriceCandle> candles,
  NoteCommandOptions options,
) => _singleValue(candles.last.close);

NoteCommandValue? _dailyChange(
  List<AssetPriceCandle> candles,
  NoteCommandOptions options,
) {
  final previous = candles[candles.length - 2].close;
  if (previous == 0 || !previous.isFinite) return null;
  return _singleValue((candles.last.close - previous) / previous * 100);
}

List<double> _closes(List<AssetPriceCandle> candles) => [
  for (final candle in candles) candle.close,
];

NoteCommandValue? _movingAverage(
  List<AssetPriceCandle> candles,
  NoteCommandOptions options,
) => _singleValue(simpleMovingAverage(_closes(candles), options.period!));

NoteCommandValue? _bands(
  List<AssetPriceCandle> candles,
  NoteCommandOptions options,
) {
  final bands = bollingerBands(
    _closes(candles),
    options.period!,
    options.deviation!,
  );
  return bands == null ? null : (value: bands.upper, lower: bands.lower);
}

NoteCommandValue? _rsi(
  List<AssetPriceCandle> candles,
  NoteCommandOptions options,
) => _singleValue(relativeStrengthIndex(_closes(candles), options.period!));

class NoteValueToken {
  const NoteValueToken._(
    this.command,
    this.ticker,
    this.options,
    this.result,
    this.date,
  );

  final String command;
  final String ticker;
  final NoteCommandOptions options;
  final NoteCommandValue result;
  final DateTime date;

  NoteCommand get definition => noteCommands[command]!;
  double get value => result.value;

  String get indicatorLabel {
    final deviation = options.deviation;
    return '${command.toUpperCase()}${options.period}'
        '${deviation == null ? '' : ',${_plainDecimal(deviation)}'}';
  }

  static final _pattern = RegExp(
    r'^\{\{([a-z]+) ([^\s{}]+) ([^{}\r\n]+) '
    r'([0-9]{4})-([0-9]{2})-([0-9]{2})\}\}$',
  );
  static final _decimal = RegExp(r'^-?[0-9]+(?:\.[0-9]+)?$');
  static final _integer = RegExp(r'^[0-9]+$');

  static NoteValueToken? tryParse(String text) {
    final match = _pattern.firstMatch(text);
    if (match == null || match.end != text.length) return null;
    final command = match[1]!;
    final definition = noteCommands[command];
    if (definition == null) return null;

    final fields = match[3]!.split(' ');
    final count = definition.hasDeviation
        ? 4
        : definition.isIndicator
        ? 2
        : 1;
    if (fields.length != count) return null;
    final period = definition.isIndicator && _integer.hasMatch(fields.first)
        ? int.tryParse(fields.first)
        : null;
    final deviation = definition.hasDeviation ? _parseDecimal(fields[1]) : null;
    final options = NoteCommandOptions(period: period, deviation: deviation);
    if (!definition.accepts(options)) return null;
    final value = _parseDecimal(
      fields[definition.hasDeviation ? 2 : count - 1],
    );
    final lower = definition.hasDeviation ? _parseDecimal(fields.last) : null;
    if (value == null ||
        (definition.hasDeviation && (lower == null || lower > value)) ||
        (command == 'rsi' && (value < 0 || value > 100))) {
      return null;
    }

    final year = int.parse(match[4]!);
    final month = int.parse(match[5]!);
    final day = int.parse(match[6]!);
    final date = DateTime.utc(year, month, day);
    if (year == 0 ||
        date.year != year ||
        date.month != month ||
        date.day != day) {
      return null;
    }
    return NoteValueToken._(command, match[2]!, options, (
      value: value,
      lower: lower,
    ), date);
  }

  /// Uses daily candles in chronological order, as returned by the server.
  static NoteValueToken? freeze(
    String command,
    String ticker,
    List<AssetPriceCandle> candles, {
    NoteCommandOptions? options,
  }) {
    final definition = noteCommands[command];
    if (definition == null) return null;
    final selected = options ?? definition.defaults;
    final result = definition.compute(candles, selected);
    if (result == null) return null;
    final token = NoteValueToken._(
      command,
      ticker,
      selected,
      result,
      candles.last.time,
    );
    return tryParse(token.toString());
  }

  NoteCommandValue? liveValue(List<AssetPriceCandle> candles, DateTime now) {
    if (!definition.showsLive ||
        !definition.hasEnoughCandles(candles.length, options)) {
      return null;
    }
    if (!definition.isIndicator) return definition.compute(candles, options);
    for (final window in noteIndicatorHistoryWindows.values) {
      final start = now.subtract(window);
      final recent = candles
          .where((candle) => !candle.time.isBefore(start))
          .toList();
      if (definition.hasEnoughCandles(recent.length, options)) {
        return definition.compute(recent, options);
      }
    }
    return null;
  }

  static double? _parseDecimal(String text) {
    final value = _decimal.hasMatch(text) ? double.tryParse(text) : null;
    return value != null && value.isFinite ? value : null;
  }

  @override
  String toString() {
    final period = options.period;
    final deviation = options.deviation;
    final lower = result.lower;
    final fields = [
      command,
      ticker,
      if (period != null) period.toString(),
      if (deviation != null) _plainDecimal(deviation),
      _plainDecimal(value),
      if (lower != null) _plainDecimal(lower),
      date.toIso8601String().split('T').first,
    ];
    return '{{${fields.join(' ')}}}';
  }
}

String _plainDecimal(double value) {
  if (value == 0) return '0';
  final parts = value.abs().toString().split('e');
  final sign = value < 0 ? '-' : '';
  final mantissa = parts.first;
  if (parts.length == 1) {
    final decimal = mantissa.endsWith('.0')
        ? mantissa.substring(0, mantissa.length - 2)
        : mantissa;
    return '$sign$decimal';
  }

  final digits = mantissa.replaceAll('.', '');
  final point = int.parse(parts.last) + 1;
  if (point <= 0) return '${sign}0.${'0' * -point}$digits';
  if (point >= digits.length) return '$sign${digits.padRight(point, '0')}';
  return '$sign${digits.substring(0, point)}.${digits.substring(point)}';
}
