import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/asset_price_history.dart';
import 'package:portfolio_journal/utils/note_tokens.dart';

void main() {
  test('parses and formats frozen tokens with real calendar dates', () {
    for (final (raw, command, ticker, value, date) in [
      (
        '{{price BRK-B 142.1 2024-02-29}}',
        'price',
        'BRK-B',
        142.1,
        DateTime.utc(2024, 2, 29),
      ),
      (
        '{{change 005930 -1.23 2026-01-02}}',
        'change',
        '005930',
        -1.23,
        DateTime.utc(2026, 1, 2),
      ),
    ]) {
      final token = NoteValueToken.tryParse(raw)!;
      expect(
        (token.command, token.ticker, token.value, token.date),
        (command, ticker, value, date),
      );
      expect(token.toString(), raw);
    }
  });

  test('rejects malformed values, dates, commands and field boundaries', () {
    for (final invalid in [
      '{{PRICE AAPL 12 2026-01-02}}',
      '{{ma AAPL 12 2026-01-02}}',
      '{{price AAPL 12e3 2026-01-02}}',
      '{{change AAPL 12% 2026-01-02}}',
      '{{price AAPL NaN 2026-01-02}}',
      '{{price AAPL 1,000 2026-01-02}}',
      '{{price AAPL 12 2026-02-29}}',
      '{{price AAPL 12 2026-1-02}}',
      '{{price AAPL 12 0000-01-02}}',
      '{{price AAPL 12 2026-01-02T00:00:00Z}}',
      '{{price  AAPL 12 2026-01-02}}',
      '{{price AAPL\t12 2026-01-02}}',
      '{{price AAPL 12 2026-01-02}}\n',
      '{{price AAPL ${'9' * 400} 2026-01-02}}',
    ]) {
      expect(NoteValueToken.tryParse(invalid), isNull, reason: invalid);
    }
  });

  test(
    'freezes the last daily close or its change from the previous close',
    () {
      final candles = [_candle(1, 90), _candle(2, 80), _candle(5, 70)];
      expect(
        NoteValueToken.freeze('price', 'AAPL', candles).toString(),
        '{{price AAPL 70 2026-01-05}}',
      );
      expect(
        NoteValueToken.freeze('change', 'AAPL', candles).toString(),
        '{{change AAPL -12.5 2026-01-05}}',
      );
      expect(NoteValueToken.freeze('price', 'AAPL', []), isNull);
      expect(NoteValueToken.freeze('change', 'AAPL', [candles.last]), isNull);
      expect(
        NoteValueToken.freeze('change', 'AAPL', [_candle(2, 0), candles.last]),
        isNull,
      );
    },
  );

  test('serializes very small and very large closes as plain decimals', () {
    expect(
      NoteValueToken.freeze('price', 'AAPL', [_candle(1, 1.25e-7)]).toString(),
      '{{price AAPL 0.000000125 2026-01-01}}',
    );
    expect(
      NoteValueToken.freeze('price', 'AAPL', [_candle(1, 1e21)]).toString(),
      '{{price AAPL 1000000000000000000000 2026-01-01}}',
    );
  });

  test('round-trips indicator periods, Bollinger deviations and values', () {
    for (final (raw, period, deviation, value, lower) in [
      ('{{ma AAPL 20 142.1 2026-12-14}}', 20, null, 142.1, null),
      ('{{bb 005930 10 2.5 125 -35 2026-12-14}}', 10, 2.5, 125.0, -35.0),
      ('{{rsi BRK-B 14 57.2 2026-12-14}}', 14, null, 57.2, null),
    ]) {
      final token = NoteValueToken.tryParse(raw)!;
      expect(
        (
          token.options.period,
          token.options.deviation,
          token.value,
          token.result.lower,
        ),
        (period, deviation, value, lower),
      );
      expect(token.toString(), raw);
    }
  });

  test('rejects malformed indicator fields', () {
    for (final raw in [
      '{{ma AAPL 19 125 2026-12-14}}',
      '{{bb AAPL 20.0 2 125 115 2026-12-14}}',
      '{{bb AAPL 20 2e0 125 115 2026-12-14}}',
      '{{bb AAPL 20 0 125 115 2026-12-14}}',
      '{{bb AAPL 20 2 125 2026-12-14}}',
      '{{bb AAPL 20 2 115 125 2026-12-14}}',
      '{{rsi AAPL 0 50 2026-12-14}}',
      '{{rsi AAPL 14 101 2026-12-14}}',
      '{{rsi AAPL 14 50 2026-12-14 extra}}',
    ]) {
      expect(NoteValueToken.tryParse(raw), isNull, reason: raw);
    }
  });

  test(
    'freezes indicators with the supplied options and the last candle date',
    () {
      final candles = [
        _candle(1, 10),
        _candle(2, 10),
        _candle(3, 10),
        _candle(4, 8),
        _candle(5, 12),
      ];
      expect(
        NoteValueToken.freeze(
          'ma',
          'AAPL',
          candles,
          options: const NoteCommandOptions(period: 5),
        ).toString(),
        '{{ma AAPL 5 10 2026-01-05}}',
      );
      expect(
        NoteValueToken.freeze(
          'bb',
          'AAPL',
          candles,
          options: const NoteCommandOptions(period: 2, deviation: 2.5),
        ).toString(),
        '{{bb AAPL 2 2.5 15 5 2026-01-05}}',
      );
      expect(
        NoteValueToken.freeze('rsi', 'AAPL', List.filled(14, candles.first)),
        isNull,
      );
      expect(
        NoteValueToken.freeze(
          'rsi',
          'AAPL',
          List.filled(15, candles.first),
        ).toString(),
        '{{rsi AAPL 14 50 2026-01-01}}',
      );
    },
  );

  test('live RSI seeds from the smallest sufficient history window', () {
    final token = NoteValueToken.tryParse('{{rsi AAPL 2 50 2026-04-30}}')!;
    final today = DateTime.utc(2026, 5, 1);
    final older = _candle(1, 20);
    final recent = [_candle(60, 10), _candle(61, 12), _candle(62, 11)];
    expect(
      token.liveValue([older, ...recent], today)!.value,
      closeTo(66.6666667, 1e-7),
    );
    expect(
      token.liveValue([older, ...recent.take(2)], today)!.value,
      closeTo(16.6666667, 1e-7),
    );
    expect(token.liveValue([older, recent.first], today), isNull);
  });
}

AssetPriceCandle _candle(int day, double close) => AssetPriceCandle(
  time: DateTime.utc(2026, 1, day),
  open: close,
  high: close,
  low: close,
  close: close,
);
