import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/screens/asset_detail_screen.dart';
import 'package:portfolio_journal/theme/app_theme.dart';

import '../support/mock_investment_repository.dart';

const _asset = Asset(
  ticker: 'AAPL',
  name: 'Apple Inc.',
  type: AssetType.stock,
  market: 'US',
  sector: 'Technology',
  currency: 'USD',
);

void main() {
  testWidgets('asset detail exposes a pending loading state', (tester) async {
    final repository = _PendingAssetRepository();
    await _pump(tester, repository, settle: false);

    expect(find.byKey(const Key('asset-detail-loading')), findsOneWidget);
    expect(find.text('Current position'), findsNothing);

    repository.complete();
    await tester.pumpAndSettle();
    expect(find.text('Current position'), findsOneWidget);
    expect(
      find.byKey(const Key('asset-price-history-placeholder')),
      findsOneWidget,
    );
  });

  testWidgets('asset detail retries a failed load successfully', (
    tester,
  ) async {
    final repository = _RetryAssetRepository();
    await _pump(tester, repository);

    expect(find.text('Asset details could not be loaded'), findsOneWidget);
    expect(find.text('Technical details'), findsOneWidget);
    expect(find.textContaining('First load failed'), findsNothing);
    expect(repository.snapshotReads, 1);

    await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
    await tester.pumpAndSettle();

    expect(repository.snapshotReads, 2);
    expect(find.text('Current position'), findsOneWidget);
    expect(find.text('Asset details could not be loaded'), findsNothing);
    expect(find.byKey(const Key('asset-detail-top-row')), findsOneWidget);
  });

  for (final width in [390.0, 700.0, 1280.0]) {
    testWidgets(
      'asset detail handles long crypto data without overflow at ${width.toInt()}px',
      (tester) async {
        final repository = _ResponsiveAssetRepository();
        await _pump(
          tester,
          repository,
          asset: repository.asset,
          size: Size(width, 900),
        );

        expect(
          tester
              .widget<Text>(find.byKey(const Key('asset-detail-appbar-name')))
              .data,
          repository.profile.nameOverride,
        );
        expect(find.text('Asset details'), findsNothing);
        expect(find.byKey(const Key('asset-detail-top-row')), findsOneWidget);
        expect(
          find.byKey(const Key('asset-price-history-placeholder')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('asset-current-position-summary')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('asset-transaction-responsive-crypto-buy')),
          findsOneWidget,
        );
        expect(find.textContaining('0.12345678 @'), findsOneWidget);

        final chart = find.byKey(const Key('asset-price-history-placeholder'));
        final summary = find.byKey(const Key('asset-current-position-summary'));
        if (width >= 840) {
          expect(
            tester.getTopLeft(summary).dx,
            greaterThan(tester.getTopLeft(chart).dx),
          );
        } else {
          expect(
            tester.getTopLeft(summary).dy,
            greaterThan(tester.getTopLeft(chart).dy),
          );
        }
        expect(
          find.byKey(const Key('asset-detail-settings-name')),
          findsNothing,
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  }
}

Future<void> _pump(
  WidgetTester tester,
  MockInvestmentRepository repository, {
  Asset asset = _asset,
  Size size = const Size(1000, 900),
  bool settle = true,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: AssetDetailScreen(repository: repository, asset: asset),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

PortfolioSnapshot _snapshot({List<Holding> holdings = const []}) {
  return PortfolioSnapshot(
    holdings: holdings,
    cashBalances: const {'KRW': 0, 'USD': 0},
    exchangeRates: const {'KRW': 1, 'USD': 1400},
    refreshedAt: DateTime.utc(2026, 8, 4),
  );
}

class _PendingAssetRepository extends MockInvestmentRepository {
  _PendingAssetRepository() : super.seeded();

  final _snapshotCompleter = Completer<PortfolioSnapshot>();

  void complete() => _snapshotCompleter.complete(_snapshot());

  @override
  Future<PortfolioSnapshot> getSnapshot() => _snapshotCompleter.future;

  @override
  Future<List<TransactionRecord>> getTransactions() async => const [];
}

class _RetryAssetRepository extends MockInvestmentRepository {
  _RetryAssetRepository() : super.seeded();

  int snapshotReads = 0;

  @override
  Future<PortfolioSnapshot> getSnapshot() async {
    snapshotReads += 1;
    if (snapshotReads == 1) throw StateError('First load failed.');
    return _snapshot();
  }

  @override
  Future<List<TransactionRecord>> getTransactions() async => const [];
}

class _ResponsiveAssetRepository extends MockInvestmentRepository {
  _ResponsiveAssetRepository() : super.seeded();

  final asset = const Asset(
    ticker: 'KRW-HYPER',
    name: 'Canonical crypto asset with a deliberately long catalog name',
    type: AssetType.crypto,
    market: 'Upbit',
    sector: 'Digital assets and decentralized infrastructure',
    currency: 'KRW',
  );

  late final profile = AssetProfile.create(
    assetTicker: asset.ticker,
    nameOverride:
        'Long-term digital asset profile name used to verify responsive layout behavior across supported widths',
    sectorOverride:
        'Decentralized settlement, programmable value, and digital infrastructure',
    memo:
        'This intentionally long note verifies that descriptive profile content wraps safely without changing accounting data.',
    now: DateTime.utc(2026, 8, 4),
  );

  @override
  List<Asset> get allAssets => [asset];

  @override
  Future<PortfolioSnapshot> getSnapshot() async {
    return _snapshot(
      holdings: [
        Holding(
          asset: asset,
          quantity: 0.12345678,
          averagePrice: 9876543210,
          latestPrice: 123456789012,
        ),
      ],
    );
  }

  @override
  Future<List<TransactionRecord>> getTransactions() async {
    return [
      TransactionRecord(
        id: 'responsive-crypto-buy',
        asset: asset,
        type: TransactionType.buy,
        date: DateTime.utc(2026, 8, 1),
        quantity: 0.12345678,
        price: 9876543210,
        fees: 1234567,
        tax: 0,
        memo:
            'A long transaction memo that must remain readable without causing a horizontal overflow.',
      ),
    ];
  }

  @override
  Future<AssetProfile?> getAssetProfile(String assetTicker) async => profile;
}
