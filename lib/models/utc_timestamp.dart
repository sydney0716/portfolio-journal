/// Parses an ISO timestamp with an explicit offset without Dart's calendar
/// overflow normalization (for example February 31 silently becoming March).
DateTime parseOffsetTimestamp(Object? value, {String field = 'timestamp'}) {
  if (value is! String) throw FormatException('Invalid $field.');
  final match = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})[Tt ](\d{2}):(\d{2}):(\d{2})(?:\.\d+)?(Z|z|[+-]\d{2}:\d{2})$',
  ).firstMatch(value);
  if (match == null) {
    throw FormatException('$field requires an ISO UTC offset.');
  }
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final hour = int.parse(match[4]!);
  final minute = int.parse(match[5]!);
  final second = int.parse(match[6]!);
  final offset = match[7]!;
  if (year == 0 ||
      month < 1 ||
      month > 12 ||
      day < 1 ||
      day > DateTime.utc(year, month + 1, 0).day ||
      hour > 23 ||
      minute > 59 ||
      second > 59 ||
      (offset.length > 1 &&
          (int.parse(offset.substring(1, 3)) > 23 ||
              int.parse(offset.substring(4, 6)) > 59))) {
    throw FormatException('Invalid calendar value in $field.');
  }
  final parsed = DateTime.tryParse(value);
  if (parsed == null) throw FormatException('Invalid $field.');
  return parsed.toUtc();
}
