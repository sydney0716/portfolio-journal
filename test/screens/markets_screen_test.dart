import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/charts/market_treemap.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/screens/asset_detail_screen.dart';
import 'package:portfolio_journal/screens/markets_screen.dart';

import '../support/mock_investment_repository.dart';

void main() {
  testWidgets('defaults to US, requests KR, and retries an unavailable map', (
    tester,
  ) async {
    final repository = _MarketsRepository();
    await _pumpScreen(tester, repository);

    expect(repository.requests, ['US']);
    expect(find.textContaining('As of '), findsOneWidget);
    expect(find.text('Technology'), findsOneWidget);
    expect(find.text('AAPL\n+1.20%'), findsOneWidget);
    expect(find.textContaining('Fresh'), findsNothing);

    await tester.tap(find.text('KR'));
    await tester.pumpAndSettle();
    expect(repository.requests, ['US', 'KR']);
    expect(find.byType(MarketTreemap), findsNothing);
    expect(find.text('Market data unavailable'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(repository.requests, ['US', 'KR', 'KR']);
    expect(find.text('Market data unavailable'), findsOneWidget);
  });

  testWidgets('an unavailable map loads by itself, with limited retries', (
    tester,
  ) async {
    final repository = _MarketsRepository();
    await _pumpScreen(tester, repository);
    await tester.tap(find.text('KR'));
    await tester.pumpAndSettle();
    expect(find.text('Market data unavailable'), findsOneWidget);

    repository.korean = _map(isOpen: false);
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(find.byType(MarketTreemap), findsOneWidget);
    expect(repository.requests, ['US', 'KR', 'KR']);

    repository.korean = null;
    await tester.tap(find.text('US'));
    await tester.pumpAndSettle();
    repository.requests.clear();
    await tester.tap(find.text('KR'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
    }
    expect(repository.requests, hasLength(5));
  });

  testWidgets(
    'refresh shows the button spinner and disables duplicate presses',
    (tester) async {
      final repository = _MarketsRepository();
      await _pumpScreen(tester, repository);
      final pending = Completer<MarketMap?>();
      repository.pendingUS = pending;

      await tester.tap(find.byTooltip('Refresh market data'));
      await tester.pump();
      expect(repository.requests, ['US', 'US']);
      expect(find.byTooltip('Refreshing market data'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(MarketTreemap), findsOneWidget);
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNull,
      );

      // The late US response must not overwrite an unavailable KR map.
      await tester.tap(find.text('KR'));
      await tester.pumpAndSettle();
      pending.complete(_map(isOpen: true));
      await tester.pumpAndSettle();
      expect(find.text('Market data unavailable'), findsOneWidget);
      expect(find.byType(MarketTreemap), findsNothing);
    },
  );

  testWidgets('hover shows quote details and a held tile opens Asset Detail', (
    tester,
  ) async {
    final repository = _MarketsRepository();
    await _pumpScreen(tester, repository);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(find.text('AAPL\n+1.20%')));
    await tester.pumpAndSettle();
    expect(find.text('Apple (AAPL)\n\$196.45  +1.20%'), findsOneWidget);
    await mouse.removePointer();
    await tester.pumpAndSettle();

    await tester.tap(find.text('AAPL\n+1.20%'));
    await tester.pumpAndSettle();
    expect(find.byType(AssetDetailScreen), findsOneWidget);
    expect(
      tester
          .widget<AssetDetailScreen>(find.byType(AssetDetailScreen))
          .asset
          .ticker,
      'AAPL',
    );
  });

  testWidgets(
    'compact chart fills its content width and unheld tap opens Asset Detail',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _pumpScreen(tester, _MarketsRepository());

      final size = tester.getSize(find.byType(MarketTreemap));
      expect(size.width, 370);
      expect(size.aspectRatio, closeTo(4 / 5, 1e-9));
      await tester.tap(find.text('AVGO\n-1.77%'));
      await tester.pumpAndSettle();
      final asset = tester
          .widget<AssetDetailScreen>(find.byType(AssetDetailScreen))
          .asset;
      expect((asset.ticker, asset.name), ('AVGO', 'Broadcom'));
      expect((asset.market, asset.currency), ('US', 'USD'));
    },
  );

  testWidgets(
    'polls every five minutes only while selected and market is open',
    (tester) async {
      final repository = _MarketsRepository()..isOpen = true;
      final selected = ValueNotifier(false);
      addTearDown(selected.dispose);
      await _pumpScreen(tester, repository, selected: selected);
      await tester.pump(const Duration(minutes: 10));
      expect(repository.requests, isEmpty);

      selected.value = true;
      await tester.pumpAndSettle();
      expect(repository.requests, ['US']);
      await tester.pump(const Duration(minutes: 4));
      expect(repository.requests, hasLength(1));
      await tester.pump(const Duration(minutes: 1));
      expect(repository.requests, hasLength(2));

      selected.value = false;
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 10));
      expect(repository.requests, hasLength(2));

      selected.value = true;
      await tester.pumpAndSettle();
      expect(repository.requests, hasLength(3));
      repository.isOpen = false;
      await tester.pump(const Duration(minutes: 5));
      await tester.pumpAndSettle();
      expect(repository.requests, hasLength(4));
      await tester.pump(const Duration(minutes: 10));
      expect(repository.requests, hasLength(4));
    },
  );

  testWidgets('polling pauses under Asset Detail and while the app is paused', (
    tester,
  ) async {
    final repository = _MarketsRepository()..isOpen = true;
    await _pumpScreen(tester, repository);
    await tester.tap(find.text('AAPL\n+1.20%'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 10));
    expect(repository.requests, ['US']);
    Navigator.of(tester.element(find.byType(AssetDetailScreen))).pop();
    await tester.pumpAndSettle();
    expect(repository.requests, hasLength(2));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(minutes: 10));
    expect(repository.requests, hasLength(2));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(repository.requests, hasLength(3));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an untracked company opens without joining the asset list', (
    tester,
  ) async {
    final repository = _MarketsRepository();
    final before = repository.allAssets;
    await _pumpScreen(tester, repository);

    await tester.tap(find.text('AVGO\n-1.77%'));
    await tester.pumpAndSettle();
    final asset = _openedAsset(tester);
    expect((asset.type, asset.sector), (AssetType.stock, 'Technology'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(AssetDetailScreen), findsNothing);
    expect(repository.allAssets, before);
  });

  testWidgets('a sold share class opens its existing asset', (tester) async {
    final repository = _SoldShareClassRepository();
    await _pumpScreen(tester, repository);

    await tester.tap(find.text('BRK.B\n+1.00%'));
    await tester.pumpAndSettle();
    expect(_openedAsset(tester), same(_SoldShareClassRepository.sold));
  });

  testWidgets('going back keeps the market and scroll position', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 420));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _MarketsRepository()..korean = _map(isOpen: false);
    await _pumpScreen(tester, repository);
    await tester.tap(find.text('KR'));
    await tester.pumpAndSettle();
    final initialTop = tester.getTopLeft(find.byType(MarketTreemap));
    await tester.drag(find.byType(MarketTreemap), const Offset(0, -80));
    await tester.pumpAndSettle();
    final top = tester.getTopLeft(find.byType(MarketTreemap));
    expect(top.dy, lessThan(initialTop.dy));
    final requests = [...repository.requests];

    await tester.tap(find.text('AAPL\n+1.20%'));
    await tester.pumpAndSettle();
    expect(find.byType(AssetDetailScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(MarketTreemap)), top);
    expect(repository.requests.toSet(), requests.toSet());
    expect(repository.requests.last, 'KR');
  });
}

Asset _openedAsset(WidgetTester tester) =>
    tester.widget<AssetDetailScreen>(find.byType(AssetDetailScreen)).asset;

Future<void> _pumpScreen(
  WidgetTester tester,
  _MarketsRepository repository, {
  ValueNotifier<bool>? selected,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: selected == null
            ? MarketsScreen(repository: repository, isSelected: true)
            : ValueListenableBuilder(
                valueListenable: selected,
                builder: (context, value, child) =>
                    MarketsScreen(repository: repository, isSelected: value),
              ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _MarketsRepository extends MockInvestmentRepository {
  _MarketsRepository() : super.seeded();

  final requests = <String>[];
  bool isOpen = false;
  Completer<MarketMap?>? pendingUS;
  MarketMap? korean;

  @override
  Future<MarketMap?> fetchMarketMap(String market) async {
    requests.add(market);
    if (market == 'KR') return korean;
    if (pendingUS case final pending?) return pending.future;
    return _map(isOpen: isOpen);
  }
}

MarketMap _map({required bool isOpen}) => MarketMap(
  market: 'US',
  asOf: DateTime.utc(2026, 6, 1, 17, 30),
  isOpen: isOpen,
  sectors: const [
    MarketMapSector(
      name: 'Technology',
      marketCap: 100,
      tiles: [
        MarketMapTile(
          ticker: 'AAPL',
          name: 'Apple',
          marketCap: 75,
          price: 196.45,
          changePercent: 0.012,
          currency: 'USD',
        ),
        MarketMapTile(
          ticker: 'AVGO',
          name: 'Broadcom',
          marketCap: 25,
          price: 165.25,
          changePercent: -0.0177,
          currency: 'USD',
        ),
      ],
    ),
  ],
);

class _SoldShareClassRepository extends _MarketsRepository {
  static const sold = Asset(
    ticker: 'BRK-B',
    name: 'Berkshire Hathaway',
    type: AssetType.stock,
    market: 'US',
    sector: 'Financials',
  );

  @override
  List<Asset> get allAssets => [...super.allAssets, sold];

  @override
  Future<MarketMap?> fetchMarketMap(String market) async => MarketMap(
    market: 'US',
    asOf: DateTime.utc(2026, 6, 1, 17, 30),
    isOpen: false,
    sectors: const [
      MarketMapSector(
        name: 'Financials',
        marketCap: 100,
        tiles: [
          MarketMapTile(
            ticker: 'BRK.B',
            name: 'Berkshire Hathaway B',
            marketCap: 100,
            price: 500,
            changePercent: 0.01,
            currency: 'USD',
          ),
        ],
      ),
    ],
  );
}
