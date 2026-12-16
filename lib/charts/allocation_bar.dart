import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/formatters.dart';

class AllocationBar extends StatelessWidget {
  const AllocationBar({
    super.key,
    required this.label,
    required this.values,
    required this.total,
    required this.currency,
    this.cashLabels = const {'Cash'},
  });

  final String label;
  final Map<String, double> values;
  final double total;
  final String currency;
  final Set<String> cashLabels;

  @override
  Widget build(BuildContext context) {
    final segments = allocationSegments([
      for (final entry in values.entries)
        (
          name: entry.key,
          value: entry.value,
          isCash: cashLabels.contains(entry.key),
        ),
    ], total);
    // Signed exposures retain their net-portfolio percentages in the legend.
    // Use magnitudes for the widths since a segment cannot have negative width.
    final magnitude = segments.fold<double>(
      0,
      (sum, segment) => sum + segment.value.abs(),
    );
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppTheme.space8,
      children: [
        Text(label, style: textTheme.titleSmall),
        SizedBox(
          height: AppTheme.space12,
          width: double.infinity,
          child: segments.isEmpty
              ? const DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceAlt,
                    borderRadius: BorderRadius.all(
                      Radius.circular(AppTheme.radiusSmall),
                    ),
                  ),
                )
              : ClipRRect(
                  borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var index = 0; index < segments.length; index++)
                        Expanded(
                          flex:
                              (segments[index].value.abs() /
                                      magnitude *
                                      1000000)
                                  .round()
                                  .clamp(1, 1000000),
                          child: DecoratedBox(
                            position: DecorationPosition.foreground,
                            decoration: BoxDecoration(
                              border: Border(
                                right: index == segments.length - 1
                                    ? BorderSide.none
                                    : const BorderSide(
                                        color: AppTheme.background,
                                      ),
                              ),
                            ),
                            child: ColoredBox(color: segments[index].color),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
        if (segments.isNotEmpty)
          AllocationLegend(
            segments: segments,
            total: total,
            currency: currency,
          ),
      ],
    );
  }
}

typedef AllocationValue = ({String name, double value, bool isCash});
typedef AllocationSegment = ({
  String name,
  double value,
  bool isCash,
  Color color,
});

List<AllocationSegment> allocationSegments(
  Iterable<AllocationValue> values,
  double total, {
  bool keepCashSeparate = false,
}) {
  final segments = <AllocationValue>[];
  var other = 0.0;
  var otherIsCash = false;
  for (final entry in values) {
    if (entry.value == 0) continue;
    if ((!keepCashSeparate || !entry.isCash) &&
        entry.value > 0 &&
        total > 0 &&
        entry.value < total * .02) {
      other += entry.value;
    } else {
      segments.add(entry);
    }
    if (entry.name == 'Other' && entry.isCash) otherIsCash = true;
  }
  if (other > 0) {
    // The bar uses map keys as categories, so merge into an existing Other.
    final existing = keepCashSeparate
        ? -1
        : segments.indexWhere((entry) => entry.name == 'Other');
    if (existing == -1) {
      segments.add((name: 'Other', value: other, isCash: otherIsCash));
    } else {
      final entry = segments[existing];
      segments[existing] = (
        name: entry.name,
        value: entry.value + other,
        isCash: entry.isCash,
      );
    }
  }
  segments.sort((a, b) {
    final byValue = b.value.compareTo(a.value);
    return byValue == 0 ? a.name.compareTo(b.name) : byValue;
  });

  var paletteIndex = 0;
  var cashIndex = 0;
  return [
    for (final entry in segments)
      (
        name: entry.name,
        value: entry.value,
        isCash: entry.isCash,
        color: entry.isCash
            ? (cashIndex++ == 0 ? AppTheme.surfaceHover : AppTheme.textSubtle)
            : AppTheme.chartPalette[paletteIndex++ %
                  AppTheme.chartPalette.length],
      ),
  ];
}

class AllocationLegend extends StatelessWidget {
  const AllocationLegend({
    super.key,
    required this.segments,
    required this.total,
    this.currency,
  });

  final List<AllocationSegment> segments;
  final double total;

  /// Null leaves out the values and shows only percentages.
  final String? currency;

  String _text(AllocationSegment segment) {
    final percent = total == 0 ? '–' : formatPercent(segment.value / total);
    final currency = this.currency;
    if (currency == null) return '${segment.name} $percent';
    final value = formatCurrency(segment.value, currency: currency);
    return '${segment.name} $value ($percent)';
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Wrap(
      spacing: AppTheme.space16,
      runSpacing: AppTheme.space4,
      children: [
        for (final segment in segments)
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: AppTheme.space4,
            children: [
              Container(
                width: AppTheme.space8,
                height: AppTheme.space8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: segment.color,
                  border: segment.isCash
                      ? Border.all(color: AppTheme.borderStrong)
                      : null,
                ),
              ),
              Flexible(child: Text(_text(segment), style: textTheme.bodySmall)),
            ],
          ),
      ],
    );
  }
}
