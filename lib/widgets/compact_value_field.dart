import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class CompactValueField extends StatelessWidget {
  const CompactValueField({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
    this.textAlign = TextAlign.left,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final TextAlign textAlign;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final valueStyle = textTheme.bodyMedium
        ?.merge(const TextStyle(fontWeight: FontWeight.w600))
        .copyWith(color: valueColor);
    final alignment = textAlign == TextAlign.right
        ? Alignment.centerRight
        : Alignment.centerLeft;
    return Column(
      crossAxisAlignment: crossAxisAlignment,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: textAlign,
          style: textTheme.labelSmall,
        ),
        const SizedBox(height: AppTheme.space4),
        Align(
          alignment: alignment,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: alignment,
            child: Text(
              value,
              maxLines: 1,
              textAlign: textAlign,
              style: valueStyle,
            ),
          ),
        ),
      ],
    );
  }
}
