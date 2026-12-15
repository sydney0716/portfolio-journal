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
    final grouped = <String, double>{};
    for (final entry in values.entries) {
      if (entry.value == 0) continue;
      final name = entry.value > 0 && total > 0 && entry.value < total * .02
          ? 'Other'
          : entry.key;
      grouped.update(
        name,
        (value) => value + entry.value,
        ifAbsent: () => entry.value,
      );
    }
    final segments = grouped.entries.toList()
      ..sort((a, b) {
        final byValue = b.value.compareTo(a.value);
        return byValue == 0 ? a.key.compareTo(b.key) : byValue;
      });

    var paletteIndex = 0;
    final colors = [
      for (final segment in segments)
        cashLabels.contains(segment.key)
            ? AppTheme.surfaceHover
            : AppTheme.chartPalette[paletteIndex++ %
                  AppTheme.chartPalette.length],
    ];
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
                            child: ColoredBox(color: colors[index]),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
        if (segments.isNotEmpty)
          Wrap(
            spacing: AppTheme.space16,
            runSpacing: AppTheme.space4,
            children: [
              for (var index = 0; index < segments.length; index++)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: AppTheme.space4,
                  children: [
                    Container(
                      width: AppTheme.space8,
                      height: AppTheme.space8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colors[index],
                        border: cashLabels.contains(segments[index].key)
                            ? Border.all(color: AppTheme.borderStrong)
                            : null,
                      ),
                    ),
                    Flexible(
                      child: Text(
                        '${segments[index].key} ${formatCurrency(segments[index].value, currency: currency)} ('
                        '${total == 0 ? '–' : formatPercent(segments[index].value / total)})',
                        style: textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
            ],
          ),
      ],
    );
  }
}
