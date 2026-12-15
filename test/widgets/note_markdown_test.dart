import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/asset.dart';
import 'package:portfolio_journal/models/asset_price_history.dart';
import 'package:portfolio_journal/theme/app_theme.dart';
import 'package:portfolio_journal/widgets/note_markdown.dart';

const _apple = Asset(
  ticker: 'AAPL',
  name: 'Apple Inc.',
  type: AssetType.stock,
  market: 'US',
  sector: 'Technology',
);

const _samsung = Asset(
  ticker: '005930',
  name: 'Samsung Electronics',
  type: AssetType.stock,
  market: 'KR',
  sector: 'Technology',
  currency: 'KRW',
);

void main() {
  test('first-line summary strips Markdown and resolves catalog names', () {
    expect(
      NoteMarkdown.firstLine(
        '# **Review** [[aapl]] and [[UNKNOWN]]\n- Another line',
        [_apple],
      ),
      'Review Apple Inc. and [[UNKNOWN]]',
    );
    expect(
      NoteMarkdown.referencedAssets('Code: `[[AAPL]]`\n\n```\n[[AAPL]]\n```', [
        _apple,
      ]),
      isEmpty,
    );
  });

  test(
    'first-line summary shows frozen values and preserves invalid tokens',
    () {
      expect(
        NoteMarkdown.firstLine(
          r'**Close** {{price 005930 72300 2026-12-14}} · '
          '{{change AAPL -1.25 2026-12-14}}\n'
          '{{price AAPL 123 2026-12-15}}',
          [_apple, _samsung],
        ),
        'Close Samsung Electronics ₩72,300 (26-12-14) · '
        'Apple Inc. -1.25% (26-12-14)',
      );
      const invalid = '{{price AAPL **72** 2026-12-14}}';
      expect(NoteMarkdown.firstLine(invalid, [_apple]), invalid);
      expect(
        NoteMarkdown.referencedAssets(
          '`{{price AAPL 125 2026-12-14}}` and '
          '{{change 005930 1.25 2026-12-14}}',
          [_apple, _samsung],
        ),
        [_samsung],
      );
    },
  );

  testWidgets('renders frozen values and colors only signed percentages', (
    tester,
  ) async {
    Widget build(Map<String, double> closes) => MaterialApp(
      home: Scaffold(
        body: NoteMarkdown(
          body:
              '{{price AAPL 100 2026-12-14}}\n\n'
              '{{change 005930 -1.25 2026-12-14}}\n\n'
              '{{price AAPL 125 2026-12-14}}',
          assets: const [_apple, _samsung],
          onAssetTap: (_) {},
          latestCandles: {
            for (final entry in closes.entries)
              entry.key: _dailyCloses([entry.value]),
          },
        ),
      ),
    );

    await tester.pumpWidget(build({}));
    expect(
      find.text(r'Apple Inc. $100.00 (26-12-14)', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('· now', findRichText: true), findsNothing);

    await tester.pumpWidget(build({'AAPL': 110, '005930': 72300}));
    expect(
      find.text(
        r'Apple Inc. $100.00 (26-12-14) · now $110.00 +10.00%',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        r'Apple Inc. $125.00 (26-12-14) · now $110.00 -12.00%',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(
      find.text('Samsung Electronics -1.25% (26-12-14)', findRichText: true),
      findsOneWidget,
    );

    final colors = <String, Color?>{};
    for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
      rich.text.visitChildren((span) {
        if (span is TextSpan && span.text != null) {
          colors[span.text!] = span.style?.color;
        }
        return true;
      });
    }
    expect(colors['+10.00%'], AppTheme.positive);
    expect(colors['-12.00%'], AppTheme.negative);
    expect(colors['-1.25%'], AppTheme.negative);
  });

  testWidgets(
    'formats indicator values in Preview and keeps summaries frozen',
    (tester) async {
      const body =
          '{{ma AAPL 5 9.5 2026-12-14}} · {{bb AAPL 2 2.5 13 7 2026-12-14}}'
          ' · {{rsi AAPL 2 50 2026-12-14}}';
      expect(
        NoteMarkdown.firstLine(body, [_apple]),
        r'Apple Inc. MA5 $9.50 (26-12-14) · Apple Inc. BB2,2.5 $13.00 / $7.00 '
        '(26-12-14) · Apple Inc. RSI2 50.00 (26-12-14)',
      );
      expect(
        NoteMarkdown.firstLine('{{rsi AAPL 0 50 2026-12-14}}', [_apple]),
        '{{rsi AAPL 0 50 2026-12-14}}',
      );
      expect(NoteMarkdown.referencedAssets(body, [_apple]), [_apple]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NoteMarkdown(
              body: body.replaceAll(' · ', '\n\n'),
              assets: const [_apple],
              onAssetTap: (_) {},
              latestCandles: {
                'AAPL': _dailyCloses([8, 10, 10, 10, 12]),
              },
            ),
          ),
        ),
      );
      expect(
        find.text(
          r'Apple Inc. MA5 $9.50 (26-12-14) · now $10.00',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          r'Apple Inc. BB2,2.5 $13.00 / $7.00 (26-12-14) · now $13.50 / $8.50',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Apple Inc. RSI2 50.00 (26-12-14) · now 100.00',
          findRichText: true,
        ),
        findsOneWidget,
      );
      for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
        rich.text.visitChildren((span) {
          expect(
            span.style?.color,
            isNot(anyOf(AppTheme.positive, AppTheme.negative)),
          );
          return true;
        });
      }
    },
  );

  testWidgets('renders heading, list, code, and known and unknown links', (
    tester,
  ) async {
    Asset? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteMarkdown(
            body: '# Review\n\n- [[AAPL]]\n- [[UNKNOWN]]\n\n`[[AAPL]]`',
            assets: const [_apple],
            onAssetTap: (asset) => opened = asset,
          ),
        ),
      ),
    );
    expect(find.text('Review', findRichText: true), findsOneWidget);
    expect(find.text('[[UNKNOWN]]', findRichText: true), findsOneWidget);
    expect(find.text('[[AAPL]]', findRichText: true), findsOneWidget);
    await tester.tapOnText(find.textRange.ofSubstring('[[UNKNOWN]]'));
    expect(opened, isNull);
    await tester.tapOnText(find.textRange.ofSubstring('Apple Inc.'));
    expect(opened, _apple);
  });

  testWidgets('updates links when the catalog changes', (tester) async {
    Asset? opened;
    Widget build(List<Asset> assets) => MaterialApp(
      home: Scaffold(
        body: NoteMarkdown(
          body: '[[AAPL]]',
          assets: assets,
          onAssetTap: (asset) => opened = asset,
        ),
      ),
    );

    await tester.pumpWidget(build([]));
    expect(find.text('[[AAPL]]', findRichText: true), findsOneWidget);
    await tester.pumpWidget(build([_apple]));
    expect(find.text('Apple Inc.', findRichText: true), findsOneWidget);
    await tester.pumpWidget(build([_apple]));
    await tester.tapOnText(find.textRange.ofSubstring('Apple Inc.'));
    expect(opened, _apple);
  });
}

List<AssetPriceCandle> _dailyCloses(List<double> closes) {
  final now = DateTime.now().toUtc();
  return [
    for (final (index, price) in closes.indexed)
      AssetPriceCandle(
        time: now.subtract(Duration(days: closes.length - index)),
        open: price,
        high: price,
        low: price,
        close: price,
      ),
  ];
}
