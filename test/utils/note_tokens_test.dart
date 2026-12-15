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
}

AssetPriceCandle _candle(int day, double close) => AssetPriceCandle(
  time: DateTime.utc(2026, 1, day),
  open: close,
  high: close,
  low: close,
  close: close,
);
