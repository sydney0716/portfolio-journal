import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/charts/allocation_bar.dart';
import 'package:portfolio_journal/theme/app_theme.dart';

import '../support/pump_screen.dart';

void main() {
  testWidgets('bar sorts segments and merges values strictly below 2%', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      const AllocationBar(
        label: 'Sector',
        total: 1000,
        currency: 'KRW',
        values: {
          'Technology': 480,
          'Health': 480,
          'Cash': 20,
          'Small': 11,
          'Tiny': 9,
        },
      ),
    );

    final labels = [
      'Health ₩480 · 48.0%',
      'Technology ₩480 · 48.0%',
      'Cash ₩20 · 2.0%',
      'Other ₩20 · 2.0%',
    ];
    for (final label in labels) {
      expect(find.text(label), findsOneWidget);
    }
    final legend = tester.widget<Wrap>(find.byType(Wrap));
    expect(
      legend.children.map((item) {
        final entry = item as Row;
        return ((entry.children.last as Flexible).child as Text).data;
      }),
      labels,
    );
    expect(find.textContaining('Small'), findsNothing);
    expect(find.textContaining('Tiny'), findsNothing);

    Finder segment(Color color) => find.byWidgetPredicate(
      (widget) => widget is ColoredBox && widget.color == color,
    );
    final health = tester.getSize(segment(AppTheme.chartPalette.first));
    final cash = tester.getSize(segment(AppTheme.surfaceHover));
    expect(health.height, 12);
    expect(health.width / cash.width, closeTo(24, .001));
  });

  testWidgets('bar preserves signed cash exposure and handles a zero total', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      const AllocationBar(
        label: 'Type',
        total: 50,
        currency: 'USD',
        values: {'Stock': 100, 'Cash': -50},
      ),
    );

    expect(find.text(r'Stock $100.00 · 200.0%'), findsOneWidget);
    expect(find.text(r'Cash -$50.00 · -100.0%'), findsOneWidget);

    await pumpScreen(
      tester,
      const AllocationBar(
        label: 'Type',
        total: 0,
        currency: 'USD',
        values: {'Stock': 100, 'Cash': -100},
      ),
    );

    expect(find.text(r'Stock $100.00 · –'), findsOneWidget);
    expect(find.text(r'Cash -$100.00 · –'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
