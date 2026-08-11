import 'package:flutter/material.dart';

import '../models/models.dart';
import '../theme/app_theme.dart';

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

bool hasValuationFreshnessProblem(PortfolioSnapshot snapshot) {
  final problems = _valuationFreshnessProblems(snapshot);
  return problems.price || problems.fx;
}

class ValuationFreshnessNotice extends StatelessWidget {
  const ValuationFreshnessNotice({super.key, required this.snapshot});

  final PortfolioSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final problems = _valuationFreshnessProblems(snapshot);
    final hasPriceProblem = problems.price;
    final hasFxProblem = problems.fx;

    if (!hasPriceProblem && !hasFxProblem) {
      return const SizedBox.shrink();
    }

    final message = switch ((hasPriceProblem, hasFxProblem)) {
      (true, true) =>
        'Some prices and FX rates are stale, missing, or fallback values. '
            'Portfolio totals may be inaccurate.',
      (true, false) =>
        'Some asset prices are stale or missing. '
            'Portfolio totals may be inaccurate.',
      (false, true) =>
        'The FX rate is stale, missing, or a fallback value. '
            'Converted totals may be inaccurate.',
      (false, false) => '',
    };

    return Semantics(
      container: true,
      liveRegion: true,
      label: message,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppTheme.amber.withValues(alpha: 0.1),
          border: Border.all(color: AppTheme.amber.withValues(alpha: 0.55)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              Icons.warning_amber_rounded,
              size: 18,
              color: AppTheme.amber,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  color: AppTheme.amber,
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

({bool price, bool fx}) _valuationFreshnessProblems(
  PortfolioSnapshot snapshot,
) {
  final baseCurrency = snapshot.baseCurrency.toUpperCase();
  final hasForeignCurrencyExposure =
      snapshot.holdings.any(
        (holding) => holding.asset.currency.toUpperCase() != baseCurrency,
      ) ||
      snapshot.cashBalances.entries.any(
        (entry) => entry.key.toUpperCase() != baseCurrency && entry.value != 0,
      );
  final hasPriceProblem =
      snapshot.holdings.isNotEmpty && snapshot.priceFreshness.isProblem;
  final hasFxProblem =
      hasForeignCurrencyExposure && snapshot.fxFreshness.isProblem;
  return (price: hasPriceProblem, fx: hasFxProblem);
}
