import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class RefreshButton extends StatelessWidget {
  const RefreshButton({
    super.key,
    required this.isRefreshing,
    required this.onRefresh,
    required this.tooltip,
    required this.refreshingTooltip,
  });

  final bool isRefreshing;
  final VoidCallback onRefresh;
  final String tooltip;
  final String refreshingTooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: isRefreshing ? refreshingTooltip : tooltip,
      child: IconButton(
        onPressed: isRefreshing ? null : onRefresh,
        icon: isRefreshing
            ? SizedBox.square(
                dimension: IconTheme.of(context).size ?? AppTheme.space24,
                child: const Center(
                  child: SizedBox.square(
                    dimension: AppTheme.space16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              )
            : const Icon(Icons.refresh),
        visualDensity: VisualDensity.compact,
        style: IconButton.styleFrom(
          minimumSize: const Size(36, 36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }
}
