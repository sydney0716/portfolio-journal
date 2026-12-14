import 'package:portfolio_journal/utils/formatters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('formats dates with two digits per component', () {
    expect(formatDate(DateTime(2026, 12, 14)), '26-12-14');
    expect(formatDate(DateTime.utc(2004, 1, 9)), '04-01-09');
  });

  test('precision-aware number formatting handles signs and rounding', () {
    expect(formatNumber(-1234567.891, decimals: 2), '-1,234,567.89');
    expect(formatNumber(0, decimals: 0), '0');
    expect(formatNumber(999.96, decimals: 1), '1,000.0');
    expect(formatNumber(double.nan), '—');
  });
  test('formats KRW without decimal places', () {
    expect(formatCurrency(0), '₩0');
    expect(formatCurrency(1234.56), '₩1,235');
    expect(formatCurrency(-9876.4), '-₩9,876');
  });

  test('formats signed currency with a plus only for positive amounts', () {
    expect(formatSignedCurrency(1234.56), '+₩1,235');
    expect(formatSignedCurrency(0), '₩0');
    expect(formatSignedCurrency(-9876.4), '-₩9,876');
  });

  test('formats signed USD with two decimal places', () {
    expect(formatSignedCurrency(1234.56, currency: 'USD'), r'+$1,234.56');
    expect(formatSignedCurrency(0, currency: 'USD'), r'$0.00');
    expect(formatSignedCurrency(-1.2, currency: 'USD'), r'-$1.20');
  });

  test('does not abbreviate KRW or USD compact currency', () {
    expect(formatCompactCurrency(1234567.89), '₩1,234,568');
    expect(
      formatCompactCurrency(1234567.89, currency: 'USD'),
      r'$1,234,567.89',
    );
  });

  test('formats negative compact currency with sign before prefix', () {
    expect(formatCompactCurrency(-1250, currency: 'EUR'), '-EUR 1.3K');
    expect(
      formatCompactCurrency(-1250000, currency: 'EUR', symbol: '€'),
      '-€1.3M',
    );
  });

  test('formats quantities without unnecessary trailing decimals', () {
    expect(formatQuantity(42), '42');
    expect(formatQuantity(42.5), '42.5');
    expect(formatQuantity(0.18), '0.18');
    expect(formatQuantity(2.4000), '2.4');
  });
}
