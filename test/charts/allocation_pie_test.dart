import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/charts/allocation_pie.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/theme/app_theme.dart';

import '../support/pump_screen.dart';

Holding _holding(String name, double value, {String currency = 'KRW'}) {
  return Holding(
    asset: Asset(
      ticker: name,
      name: name,
      type: AssetType.stock,
      market: currency == 'KRW' ? 'KR' : 'US',
      sector: '',
      currency: currency,
    ),
    quantity: 1,
    averagePrice: value,
    latestPrice: value,
  );
}

void main() {
  testWidgets(
    'pie converts holdings, groups strict sub-2% and retains tiny cash',
    (tester) async {
      await pumpScreen(
        tester,
        AllocationPie(
          snapshot: PortfolioSnapshot(
            holdings: [
              _holding('US Stock', 95, currency: 'USD'),
              _holding('Boundary', 2000),
              _holding('Small', 1500),
              _holding('Tiny', 1000),
            ],
            cashBalances: const {'KRW': 200, 'USD': .3},
            exchangeRates: const {'USD': 1000},
            refreshedAt: DateTime.utc(2026),
          ),
        ),
      );

      expect(find.text('US Stock 95.0%'), findsOneWidget);
      expect(find.text('Boundary 2.0%'), findsOneWidget);
      expect(find.text('Other 2.5%'), findsOneWidget);
      expect(find.text('Cash (KRW) 0.2%'), findsOneWidget);
      expect(find.text('Cash (USD) 0.3%'), findsOneWidget);
      expect(find.textContaining('Small'), findsNothing);
      expect(find.textContaining('Tiny'), findsNothing);
    },
  );

  testWidgets('negative cash appears in the legend without a slice', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      AllocationPie(
        snapshot: PortfolioSnapshot(
          holdings: [_holding('Stock', 100)],
          cashBalance: -250,
          refreshedAt: DateTime.utc(2026),
        ),
      ),
    );

    expect(find.text('Stock 100.0%'), findsOneWidget);
    expect(find.text('Cash (KRW) -250.0%'), findsOneWidget);

    final pie = find.descendant(
      of: find.byType(AllocationPie),
      matching: find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter != null,
      ),
    );
    expect(
      tester.renderObject(pie),
      paints..circle(color: AppTheme.chartPalette.first),
    );
  });

  testWidgets('hovering a slice shows its name and percent', (tester) async {
    await pumpScreen(
      tester,
      AllocationPie(
        snapshot: PortfolioSnapshot(
          holdings: [_holding('Big', 75), _holding('Small', 25)],
          cashBalance: 0,
          refreshedAt: DateTime.utc(2026),
        ),
      ),
    );
    final pie = tester.getRect(
      find.descendant(
        of: find.byType(AllocationPie),
        matching: find.byType(AspectRatio),
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);

    // Big fills the first three quarters, clockwise from the top.
    await mouse.moveTo(pie.center + Offset(pie.width / 4, 0));
    await tester.pump();
    expect(find.text('Big  75.0%'), findsOneWidget);

    await mouse.moveTo(pie.center - Offset(pie.width / 5, pie.width / 5));
    await tester.pump();
    expect(find.text('Small  25.0%'), findsOneWidget);
    expect(find.text('Big  75.0%'), findsNothing);

    await mouse.moveTo(pie.topLeft + const Offset(2, 2));
    await tester.pump();
    expect(find.text('Small  25.0%'), findsNothing);
  });
}
