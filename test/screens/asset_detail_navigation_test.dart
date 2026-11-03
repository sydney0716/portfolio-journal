import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/app/investment_app.dart';
import 'package:portfolio_journal/charts/portfolio_heatmap.dart';
import 'package:portfolio_journal/models/models.dart';
import '../support/memory_refresh_preferences_store.dart';

import '../support/mock_investment_repository.dart';

void main() {
  testWidgets(
    'AppShell asset navigation is read-only and Back preserves dashboard state',
    (tester) async {
      final repository = _WriteTrackingRepository();
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        InvestmentApp(
          repository: repository,
          refreshPreferencesStore: MemoryRefreshPreferencesStore(
            preferences: const MarketRefreshPreferences(
              crypto: MarketRefreshInterval.manual,
              securities: MarketRefreshInterval.manual,
              fx: MarketRefreshInterval.manual,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('P/L'));
      await tester.pumpAndSettle();
      expect(_selectedHeatmapMetric(tester), PortfolioHeatmapMetric.gainLoss);

      await tester.tap(find.text('Apple Inc.'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('asset-detail-top-row')), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('asset-detail-appbar-name')))
            .data,
        'Apple Inc.',
      );
      expect(repository.ledgerWrites, 0);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      expect(find.text('Dashboard'), findsWidgets);
      expect(_selectedHeatmapMetric(tester), PortfolioHeatmapMetric.gainLoss);
      expect(repository.ledgerWrites, 0);
    },
  );
}

PortfolioHeatmapMetric _selectedHeatmapMetric(WidgetTester tester) {
  return tester
      .widget<SegmentedButton<PortfolioHeatmapMetric>>(
        find.byType(SegmentedButton<PortfolioHeatmapMetric>),
      )
      .selected
      .single;
}

class _WriteTrackingRepository extends MockInvestmentRepository {
  _WriteTrackingRepository() : super.seeded();

  int ledgerWrites = 0;

  @override
  Future<void> addTransaction(TransactionRecord transaction) async {
    ledgerWrites += 1;
    await super.addTransaction(transaction);
  }

  @override
  Future<void> saveEntry(TradeJournalEntry entry) async {
    ledgerWrites += 1;
    await super.saveEntry(entry);
  }

  @override
  Future<AssetProfile> saveAssetProfile({
    required String assetTicker,
    required String? nameOverride,
    required String? sectorOverride,
    required String memo,
  }) async {
    ledgerWrites += 1;
    return super.saveAssetProfile(
      assetTicker: assetTicker,
      nameOverride: nameOverride,
      sectorOverride: sectorOverride,
      memo: memo,
    );
  }
}
