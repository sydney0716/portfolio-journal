import 'package:flutter/material.dart';

import '../models/models.dart';
import '../theme/app_theme.dart';

class StaleMarker extends StatelessWidget {
  const StaleMarker({super.key, this.textKey});

  final Key? textKey;

  @override
  Widget build(BuildContext context) {
    return Text(
      'Stale',
      key: textKey,
      semanticsLabel: 'Stale data',
      style: Theme.of(
        context,
      ).textTheme.labelSmall?.copyWith(color: AppTheme.amber),
    );
  }
}

String refreshOutcomeMessage(RefreshOutcome? outcome) {
  if (outcome == null) return 'Latest prices refreshed.';
  if (!outcome.isProblem) {
    final count = outcome.updatedCount;
    if (count > 0) return 'Latest prices refreshed: $count updated.';
    return 'Latest prices refreshed.';
  }
  if (outcome.failedCount > 0 || outcome.status == DataFreshnessStatus.failed) {
    return 'Latest price refresh failed.';
  }
  if (outcome.status == DataFreshnessStatus.unavailable) {
    return 'Latest prices are unavailable for the current holdings.';
  }
  return 'Latest price refresh did not fully update.';
}
