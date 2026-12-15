import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/asset.dart';
import 'package:portfolio_journal/widgets/note_markdown.dart';

const _apple = Asset(
  ticker: 'AAPL',
  name: 'Apple Inc.',
  type: AssetType.stock,
  market: 'US',
  sector: 'Technology',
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
