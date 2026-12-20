import '../models/market_indicator.dart';
import '../models/transaction_record.dart';

String formatMarketIndicatorValue(MarketIndicator indicator, double value) {
  if (indicator.type == MarketIndicatorType.exchangeRate) {
    return '₩${formatNumber(value, decimals: 2)}';
  }
  return formatNumber(value, decimals: _marketIndicatorDecimals(indicator));
}

String formatMarketIndicatorPercentChange(MarketIndicator indicator) {
  final value = indicator.dayChangePercent;
  if (!value.isFinite) return '-';
  return formatSignedPercent(
    value,
    decimals: _marketIndicatorDecimals(indicator),
  );
}

int _marketIndicatorDecimals(MarketIndicator indicator) {
  return {'SPX', 'SP500'}.contains(indicator.id.toUpperCase()) ? 1 : 2;
}

String formatCurrency(double value, {String currency = 'KRW', String? symbol}) {
  final prefix = symbol ?? currencyPrefix(currency);
  final sign = value < 0 ? '-' : '';
  final absolute = value.abs();
  final decimals = currency.toUpperCase() == 'KRW' ? 0 : 2;
  return '$sign$prefix${formatNumber(absolute, decimals: decimals)}';
}

String formatSignedCurrency(double value, {String currency = 'KRW'}) {
  final amount = formatCurrency(value, currency: currency);
  return value > 0 ? '+$amount' : amount;
}

String formatCompactNumber(double value) {
  for (final (size, suffix) in const [
    (1e12, 'T'),
    (1e9, 'B'),
    (1e6, 'M'),
    (1e3, 'K'),
  ]) {
    if (value.abs() >= size) {
      return '${formatNumber(value / size, decimals: 1)}$suffix';
    }
  }
  return formatNumber(value);
}

String formatNumber(double value, {int decimals = 2}) {
  if (!value.isFinite) return '—';
  final sign = value < 0 ? '-' : '';
  final fixed = value.abs().toStringAsFixed(decimals);
  final parts = fixed.split('.');
  final whole = parts.first;
  final buffer = StringBuffer();
  for (var index = 0; index < whole.length; index++) {
    final reverseIndex = whole.length - index;
    buffer.write(whole[index]);
    if (reverseIndex > 1 && reverseIndex % 3 == 1) {
      buffer.write(',');
    }
  }
  final decimalText = parts.length > 1 ? '.${parts.last}' : '';
  return '$sign$buffer$decimalText';
}

String formatCompactCurrency(
  double value, {
  String currency = 'KRW',
  String? symbol,
}) {
  final normalizedCurrency = currency.toUpperCase();
  if (normalizedCurrency == 'KRW' || normalizedCurrency == 'USD') {
    return formatCurrency(value, currency: currency, symbol: symbol);
  }

  final prefix = symbol ?? currencyPrefix(currency);
  final absolute = value.abs();
  final sign = value < 0 ? '-' : '';
  if (absolute >= 1000000) {
    return '$sign$prefix${(absolute / 1000000).toStringAsFixed(1)}M';
  }
  if (absolute >= 1000) {
    return '$sign$prefix${(absolute / 1000).toStringAsFixed(1)}K';
  }
  return formatCurrency(value, currency: currency, symbol: symbol);
}

String currencyPrefix(String currency) {
  return switch (currency.toUpperCase()) {
    'USD' => r'$',
    'KRW' => '₩',
    _ => '${currency.toUpperCase()} ',
  };
}

String formatPercent(double value) {
  return '${(value * 100).toStringAsFixed(1)}%';
}

String formatSignedPercent(double value, {int? decimals}) {
  if (decimals == null) {
    final percent = formatPercent(value);
    return value > 0 ? '+$percent' : percent;
  }
  final sign = value > 0
      ? '+'
      : value < 0
      ? '-'
      : '';
  return '$sign${formatNumber(value.abs() * 100, decimals: decimals)}%';
}

String formatQuantity(double value) {
  if (!value.isFinite) return '-';
  final fixed = value.abs() >= 1
      ? value.toStringAsFixed(4)
      : value.toStringAsFixed(8);
  return fixed
      .replaceFirst(RegExp(r'\.?0+$'), '')
      .replaceFirst(RegExp(r'^-0$'), '0');
}

String formatDate(DateTime date) {
  final year = (date.year % 100).toString().padLeft(2, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

String formatTransactionQuantity(TransactionRecord transaction) {
  return transaction.hasQuantity ? formatQuantity(transaction.quantity) : '';
}

String formatTransactionPrice(TransactionRecord transaction) {
  if (!transaction.hasQuantity) return '';
  return formatCurrency(
    transaction.price,
    currency: transaction.linkedAsset?.currency ?? transaction.asset.currency,
  );
}

List<String> parseJournalTags(String value) => value
    .split(',')
    .map((tag) => tag.trim())
    .where((tag) => tag.isNotEmpty)
    .toSet()
    .toList();
