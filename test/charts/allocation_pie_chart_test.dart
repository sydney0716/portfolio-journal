import 'dart:ui' show SemanticsAction;

import 'package:portfolio_journal/charts/allocation_pie_chart.dart';
import 'package:portfolio_journal/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('allocation segments and duplicate labels report stable IDs', (
    tester,
  ) async {
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: SizedBox(
            width: 560,
            child: AllocationPieChart(
              allocations: const {},
              items: const [
                AllocationPieItem(id: 'FIRST', label: 'Same label', value: 75),
                AllocationPieItem(id: 'SECOND', label: 'Same label', value: 25),
              ],
              onAllocationSelected: (value) => selected = value,
            ),
          ),
        ),
      ),
    );

    final chartRect = tester.getRect(
      find.byKey(const ValueKey('allocation-pie-chart-canvas')),
    );
    await tester.tapAt(Offset(chartRect.center.dx, chartRect.top + 8));
    expect(selected, 'FIRST');

    await tester.tap(find.byKey(const Key('allocation-legend-SECOND')));
    expect(selected, 'SECOND');
    expect(find.text('Same label'), findsNWidgets(2));
  });

  testWidgets('allocation legend is sorted by largest value first', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: SizedBox(
            width: 560,
            child: AllocationPieChart(
              allocations: {'Small': 10.0, 'Large': 90.0, 'Medium': 30.0},
            ),
          ),
        ),
      ),
    );

    final largeY = tester.getTopLeft(find.text('Large')).dy;
    final mediumY = tester.getTopLeft(find.text('Medium')).dy;
    final smallY = tester.getTopLeft(find.text('Small')).dy;

    expect(largeY, lessThan(mediumY));
    expect(mediumY, lessThan(smallY));
  });

  testWidgets('allocation legend stays beside pie on compact widths', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: SizedBox(
            width: 390,
            child: AllocationPieChart(
              allocations: {'Stock': 90.0, 'Cash': 10.0},
            ),
          ),
        ),
      ),
    );

    final chartRight = tester
        .getTopRight(find.byKey(const ValueKey('allocation-pie-chart-canvas')))
        .dx;
    final legendLeft = tester.getTopLeft(find.text('Stock')).dx;

    expect(legendLeft, greaterThan(chartRight));
  });

  testWidgets('allocation center value stays inside pie without subtitle', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: SizedBox(
            width: 390,
            child: AllocationPieChart(
              allocations: {'Stock': 120000000, 'Cash': 35000000},
            ),
          ),
        ),
      ),
    );

    expect(find.text('Allocated'), findsNothing);

    final chartRect = tester.getRect(
      find.byKey(const ValueKey('allocation-pie-chart-canvas')),
    );
    final valueRect = tester.getRect(find.text('₩155,000,000'));

    expect(valueRect.left, greaterThan(chartRect.left));
    expect(valueRect.right, lessThan(chartRect.right));
  });

  testWidgets('allocation without callback stays non-interactive', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: SizedBox(
            width: 560,
            child: AllocationPieChart(allocations: {'Stock': 90, 'Cash': 10}),
          ),
        ),
      ),
    );

    final legend = tester.widget<InkWell>(
      find.byKey(const Key('allocation-legend-Stock')),
    );
    final chartGesture = tester.widget<GestureDetector>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('allocation-pie-chart-canvas')),
            matching: find.byType(GestureDetector),
          )
          .first,
    );
    final semanticsData = tester
        .getSemantics(find.text('Stock'))
        .getSemanticsData();

    expect(legend.onTap, isNull);
    expect(chartGesture.onTapUp, isNull);
    expect(semanticsData.flagsCollection.isButton, isFalse);
    expect(semanticsData.hasAction(SemanticsAction.tap), isFalse);
    semantics.dispose();
  });

  testWidgets('allocation legend supports keyboard activation', (tester) async {
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: SizedBox(
            width: 800,
            child: AllocationPieChart(
              allocations: const {'AAPL': 100},
              onAllocationSelected: (value) => selected = value,
            ),
          ),
        ),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(selected, 'AAPL');
  });
}
