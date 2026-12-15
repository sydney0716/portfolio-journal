import '../models/asset_price_history.dart';

enum NoteCommandInput { asset }

class NoteCommand {
  const NoteCommand({
    required this.label,
    required this.inputs,
    required this.compute,
  });

  final String label;
  final List<NoteCommandInput> inputs;
  final double? Function(List<AssetPriceCandle>) compute;
}

const noteCommands = {
  'price': NoteCommand(
    label: '/price',
    inputs: [NoteCommandInput.asset],
    compute: _lastClose,
  ),
  'change': NoteCommand(
    label: '/change',
    inputs: [NoteCommandInput.asset],
    compute: _dailyChange,
  ),
};

double? _lastClose(List<AssetPriceCandle> candles) => candles.lastOrNull?.close;

double? _dailyChange(List<AssetPriceCandle> candles) {
  if (candles.length < 2) return null;
  final previous = candles[candles.length - 2].close;
  if (previous == 0 || !previous.isFinite) return null;
  return (candles.last.close - previous) / previous * 100;
}

class NoteValueToken {
  const NoteValueToken._(this.command, this.ticker, this.value, this.date);

  final String command;
  final String ticker;
  final double value;
  final DateTime date;

  static final _pattern = RegExp(
    r'^\{\{([a-z]+) ([^\s{}]+) (-?[0-9]+(?:\.[0-9]+)?) '
    r'([0-9]{4})-([0-9]{2})-([0-9]{2})\}\}$',
  );

  static NoteValueToken? tryParse(String text) {
    final match = _pattern.firstMatch(text);
    if (match == null || match.end != text.length) return null;
    final command = match[1]!;
    if (!noteCommands.containsKey(command)) return null;
    final value = double.tryParse(match[3]!);
    if (value == null || !value.isFinite) return null;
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
    return NoteValueToken._(command, match[2]!, value, date);
  }

  /// Uses daily candles in chronological order, as returned by the server.
  static NoteValueToken? freeze(
    String command,
    String ticker,
    List<AssetPriceCandle> candles,
  ) {
    final value = noteCommands[command]?.compute(candles);
    if (value == null || !value.isFinite) return null;
    final token = NoteValueToken._(command, ticker, value, candles.last.time);
    return tryParse(token.toString());
  }

  @override
  String toString() =>
      '{{$command $ticker ${_plainDecimal(value)} '
      '${date.toIso8601String().split('T').first}}}';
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
