import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/utc_timestamp.dart';

void main() {
  test('explicit offsets and leap dates preserve the instant', () {
    expect(
      parseOffsetTimestamp('2024-02-29T09:00:00+09:00'),
      DateTime.utc(2024, 2, 29),
    );
    expect(
      parseOffsetTimestamp('2026-11-03T00:00:00Z'),
      DateTime.utc(2026, 11, 3),
    );
  });

  for (final value in [
    '2026-02-29T00:00:00Z',
    '2026-02-31T00:00:00Z',
    '2026-13-01T00:00:00Z',
    '2026-01-01T24:00:00Z',
    '2026-01-01T00:60:00Z',
    '2026-01-01T00:00:60Z',
    '2026-01-01T00:00:00+24:00',
    '2026-01-01T00:00:00+09:60',
    '2026-01-01T00:00:00',
  ]) {
    test('rejects invalid calendar or offset: $value', () {
      expect(() => parseOffsetTimestamp(value), throwsFormatException);
    });
  }
}
