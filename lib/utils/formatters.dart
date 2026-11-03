String formatCurrency(double value, {String currency = 'KRW', String? symbol}) {
  final prefix = symbol ?? currencyPrefix(currency);
  final sign = value < 0 ? '-' : '';
  final absolute = value.abs();
  final decimals = currency.toUpperCase() == 'KRW' ? 0 : 2;
  return '$sign$prefix${formatNumber(absolute, decimals: decimals)}';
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

String formatSignedPercent(double value) {
  if (value > 0) return '+${formatPercent(value)}';
  return formatPercent(value);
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
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}

String formatRelativeAge(DateTime date, {DateTime? now}) {
  final current = (now ?? DateTime.now()).toUtc();
  final elapsed = current.difference(date.toUtc());
  final normalized = elapsed.isNegative ? Duration.zero : elapsed;
  if (normalized.inMinutes < 1) return 'just now';
  if (normalized.inHours < 1) return '${normalized.inMinutes}m old';
  if (normalized.inDays < 1) return '${normalized.inHours}h old';
  return '${normalized.inDays}d old';
}
