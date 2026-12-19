import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/investment_repository.dart';
import 'package:portfolio_journal/screens/dashboard_screen.dart';
import 'package:portfolio_journal/screens/indicator_detail_screen.dart';
import 'package:portfolio_journal/theme/app_theme.dart';

import '../support/mock_investment_repository.dart';
import '../support/pump_screen.dart';

const _fx = MarketIndicator(
  id: 'USD_KRW',
  label: 'USD/KRW',
  value: 1388.5,
  dayChangePercent: -0.00234,
  type: MarketIndicatorType.exchangeRate,
  status: DataFreshnessStatus.stale,
);

void main() {
  for (final width in [390.0, 1000.0]) {
    testWidgets('dashboard indicator opens its detail at width $width', (
      tester,
    ) async {
      final repository = _OfflineRepository();
      await pumpScreen(
        tester,
        DashboardScreen(repository: repository),
        size: Size(width, 720),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('indicator-USD_KRW')));
      await tester.pumpAndSettle();

      final detail = tester.widget<IndicatorDetailScreen>(
        find.byType(IndicatorDetailScreen),
      );
      expect(detail.indicator, same(_fx));
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('USD/KRW'),
        ),
        findsOneWidget,
      );
      expect(find.text('USD/KRW'), findsOneWidget);
      final quote = find.text('₩1,388.50  -0.23%', findRichText: true);
      expect(quote, findsOneWidget);
      expect(_firstSpanColor(tester, quote), AppTheme.negative);
      expect(
        find.byKey(const Key('indicator-detail-freshness')),
        findsOneWidget,
      );
      expect(find.text('Price history unavailable'), findsOneWidget);
      expect(find.text('High'), findsNothing);
      expect(find.text('Low'), findsNothing);
      expect(find.text('Return'), findsNothing);
      expect(find.text('Current position'), findsNothing);
      expect(find.text('Recent transactions'), findsNothing);
    });
  }

  testWidgets('selected candles drive the chart and range statistics', (
    tester,
  ) async {
    final indicator = MarketIndicator(
      id: 'SP500',
      label: 'S&P 500',
      value: 5500,
      dayChangePercent: 0.019,
      asOf: DateTime.now(),
    );
    final repository = _HistoryRepository();
    await pumpScreen(
      tester,
      IndicatorDetailScreen(repository: repository, indicator: indicator),
    );

    expect(repository.ranges, [MarketHistoryRange.oneYear]);
    final quote = find.text('5,500.0  +1.9%', findRichText: true);
    expect(quote, findsNothing);
    expect(find.byKey(const Key('asset-history-indicators')), findsNothing);
    expect(find.text('Loading price history'), findsOneWidget);

    repository.pending.single.complete(
      _history(indicator, MarketHistoryRange.oneYear, first: 100, last: 125),
    );
    await tester.pumpAndSettle();
    expect(quote, findsOneWidget);
    expect(_firstSpanColor(tester, quote), AppTheme.positive);
    expect(find.byKey(const Key('indicator-detail-freshness')), findsNothing);
    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(find.byKey(const Key('asset-chart-average-cost')), findsNothing);
    expect(find.text('High'), findsOneWidget);
    expect(find.text('135.0'), findsOneWidget);
    expect(find.text('Low'), findsOneWidget);
    expect(find.text('90.0'), findsOneWidget);
    expect(find.text('Return'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('+25.0%')).style?.color,
      AppTheme.positive,
    );

    await tester.tap(find.text('1Y'));
    await tester.pumpAndSettle();
    expect(repository.ranges, [
      MarketHistoryRange.oneYear,
      MarketHistoryRange.all,
    ]);
    expect(find.text('135.0'), findsOneWidget);
    expect(find.text('90.0'), findsOneWidget);
    expect(find.text('Loading price history'), findsNothing);
    expect(find.text('B'), findsNothing);
    expect(find.text('S'), findsNothing);
    expect(find.text('N'), findsNothing);
  });

  testWidgets('history errors can retry the selected range', (tester) async {
    final repository = _HistoryRepository();
    await pumpScreen(
      tester,
      IndicatorDetailScreen(repository: repository, indicator: _fx),
    );
    repository.pending.single.completeError(StateError('History failed'));
    await tester.pumpAndSettle();
    expect(find.text('Price history could not be loaded'), findsOneWidget);
    expect(find.text('Return'), findsNothing);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(repository.ranges, List.filled(2, MarketHistoryRange.oneYear));

    repository.pending.last.complete(
      _history(
        _fx,
        MarketHistoryRange.oneYear,
        first: 1380,
        last: 1390,
        status: DataFreshnessStatus.stale,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('asset-candle-chart')), findsOneWidget);
    expect(find.byKey(const Key('asset-history-freshness')), findsOneWidget);
    expect(find.text('Return'), findsOneWidget);
  });
}

class _OfflineRepository extends MockInvestmentRepository {
  _OfflineRepository() : super.seeded(marketIndicators: const [_fx]);

  @override
  RepositoryStorageStatus get storageStatus => const RepositoryStorageStatus(
    label: 'Offline cache',
    isServerBacked: true,
    isReadOnlyCache: true,
  );
}

class _HistoryRepository extends MockInvestmentRepository {
  _HistoryRepository() : super.seeded();

  final ranges = <MarketHistoryRange>[];
  final pending = <Completer<AssetPriceHistory>>[];

  @override
  Future<AssetPriceHistory> fetchIndicatorHistory(
    MarketIndicator indicator, {
    MarketHistoryRange range = MarketHistoryRange.all,
  }) {
    ranges.add(range);
    final result = Completer<AssetPriceHistory>();
    pending.add(result);
    return result.future;
  }
}

AssetPriceHistory _history(
  MarketIndicator indicator,
  MarketHistoryRange range, {
  required double first,
  required double last,
  DataFreshnessStatus status = DataFreshnessStatus.fresh,
}) => AssetPriceHistory(
  asset: indicator.historyAsset,
  range: range,
  interval: MarketHistoryInterval.oneDay,
  currency: indicator.historyAsset.currency,
  freshness: DataFreshness(status: status),
  candles: [
    for (final (day, close) in [(1, first), (2, last)])
      AssetPriceCandle(
        time: DateTime.utc(2026, 6, day),
        open: close - 1,
        high: close + 10,
        low: close - 10,
        close: close,
      ),
  ],
);

Color? _firstSpanColor(WidgetTester tester, Finder finder) {
  Color? color;
  tester.widget<RichText>(finder).text.visitChildren((span) {
    if (span is TextSpan && span.text != null) {
      color = span.style?.color;
      return false;
    }
    return true;
  });
  return color;
}
