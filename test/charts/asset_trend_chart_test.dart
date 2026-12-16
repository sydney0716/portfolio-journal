import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/charts/asset_trend_chart.dart';

List<DateTime> _days(DateTime first, DateTime last) => [
  for (
    var day = first;
    !day.isAfter(last);
    day = day.add(const Duration(days: 1))
  )
    day,
];

List<String> _labels(DateTime first, DateTime last, int maxLabels) => [
  for (final (_, label) in trendDateLabels(
    _days(first, last),
    maxLabels: maxLabels,
  ))
    label,
];

void main() {
  final today = DateTime.utc(2026, 12, 16);

  test('long ranges label month starts and show the year when it changes', () {
    expect(_labels(DateTime.utc(2023, 1, 31), today, 12), [
      ...['Jul 2023', '2024', 'Jul', '2025', 'Jul', '2026', 'Jul'],
    ]);
    expect(_labels(DateTime.utc(2025, 12, 16), today, 12), [
      ...['2026', 'Feb', 'Mar', 'Apr', 'May', 'Jun'],
      ...['Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'],
    ]);
  });

  test('short ranges label Mondays and show the year when it changes', () {
    expect(_labels(DateTime.utc(2026, 11, 16), today, 12), [
      ...['11/16', '11/23', '11/30', '12/7', '12/14'],
    ]);
    expect(_labels(DateTime.utc(2026, 12, 20), DateTime.utc(2027, 1, 20), 12), [
      ...['12/21', '12/28', '2027/1/4', '1/11', '1/18'],
    ]);
  });

  test('narrow charts and new portfolios keep at least one label', () {
    expect(_labels(DateTime.utc(2023, 1, 31), today, 3), [
      '2024',
      '2025',
      '2026',
    ]);
    expect(_labels(DateTime.utc(2026, 12, 15), today, 12), ['2026-12-15']);
  });
}
