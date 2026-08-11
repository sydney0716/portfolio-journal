import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/widgets/freshness_status.dart';

void main() {
  test('labels unavailable quotes separately from failures', () {
    final outcome = RefreshOutcome(
      status: DataFreshnessStatus.unavailable,
      attemptedAt: DateTime.utc(2026, 7, 28),
      source: 'local-cache',
      message: 'No supported quote provider.',
      skippedCount: 3,
    );

    expect(
      refreshOutcomeMessage(outcome),
      'Latest prices are unavailable for the current holdings.',
    );
  });

  test('keeps actual provider failures labeled as failed', () {
    final outcome = RefreshOutcome.failed(
      attemptedAt: DateTime.utc(2026, 7, 28),
      source: 'local-cache',
    );

    expect(refreshOutcomeMessage(outcome), 'Latest price refresh failed.');
  });
}
