import '../models/models.dart';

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
