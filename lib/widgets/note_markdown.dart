import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:url_launcher/url_launcher.dart';

import '../models/asset.dart';
import '../models/asset_price_history.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/note_tokens.dart';

class NoteMarkdown extends StatefulWidget {
  const NoteMarkdown({
    super.key,
    required this.body,
    required this.assets,
    required this.onAssetTap,
    this.latestCandles = const {},
  });

  final String body;
  final Iterable<Asset> assets;
  final ValueChanged<Asset> onAssetTap;
  final Map<String, List<AssetPriceCandle>> latestCandles;

  static String firstLine(String body, Iterable<Asset> assets) {
    final line = const LineSplitter().convert(body).firstOrNull ?? '';
    return _document(
      _NoteSyntax(assets),
    ).parse(line).map((node) => node.textContent).join(' ');
  }

  static Iterable<Asset> referencedAssets(String body, Iterable<Asset> assets) {
    final syntax = _NoteSyntax(assets);
    _document(syntax).parse(body);
    return {
      for (final asset in syntax.links.values)
        asset.ticker.toUpperCase(): asset,
      for (final value in syntax.values.values)
        if (value.asset case final Asset asset)
          asset.ticker.toUpperCase(): asset,
    }.values;
  }

  static Iterable<({Asset asset, MarketHistoryRange range})>
  liveHistoryRequests(String body, Iterable<Asset> assets) {
    final syntax = _NoteSyntax(assets);
    _document(syntax).parse(body);
    final requests = <String, ({Asset asset, MarketHistoryRange range})>{};
    for (final value in syntax.values.values) {
      final asset = value.asset;
      final command = value.token.definition;
      if (asset == null || !command.showsLive) continue;
      if (command.isIndicator) {
        // Share one response across all price and indicator tokens for this asset.
        requests[value.ticker] = (
          asset: asset,
          range: MarketHistoryRange.oneYear,
        );
      } else {
        requests.putIfAbsent(
          value.ticker,
          () => (asset: asset, range: MarketHistoryRange.oneMonth),
        );
      }
    }
    return requests.values;
  }

  @override
  State<NoteMarkdown> createState() => _NoteMarkdownState();
}

class _NoteMarkdownState extends State<NoteMarkdown> {
  late var _syntax = _NoteSyntax(widget.assets);

  @override
  void didUpdateWidget(NoteMarkdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.body != widget.body ||
        !listEquals(oldWidget.assets.toList(), widget.assets.toList())) {
      _syntax = _NoteSyntax(widget.assets);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MarkdownBody(
      // MarkdownBody caches the rendered document when only builders change.
      key: ValueKey((_syntax, widget.latestCandles)),
      data: widget.body,
      extensionSet: md.ExtensionSet.gitHubFlavored,
      inlineSyntaxes: [_syntax],
      builders: {
        'note-value': _NoteValueBuilder(_syntax, widget.latestCandles),
      },
      imageBuilder: (_, _, alt) => Text(alt ?? ''),
      onTapLink: (text, href, title) async {
        final asset = _syntax.links[href];
        if (asset != null) {
          widget.onAssetTap(asset);
          return;
        }
        final uri = href == null ? null : Uri.tryParse(href);
        if (uri != null &&
            uri.hasAuthority &&
            (uri.scheme == 'http' || uri.scheme == 'https')) {
          try {
            await launchUrl(uri, mode: LaunchMode.externalApplication);
          } on PlatformException {
            // External browsers may be unavailable.
          }
        }
      },
    );
  }
}

md.Document _document(_NoteSyntax syntax) => md.Document(
  extensionSet: md.ExtensionSet.gitHubFlavored,
  inlineSyntaxes: [syntax],
  encodeHtml: false,
);

class _NoteSyntax extends md.InlineSyntax {
  _NoteSyntax(Iterable<Asset> assets)
    : _assets = {for (final asset in assets) asset.ticker.toUpperCase(): asset},
      super(r'\[\[([^\[\]\r\n]+)\]\]|\{\{+[^{}\r\n]*\}\}+');

  final Map<String, Asset> _assets;
  final links = <String, Asset>{};
  final values = <String, _NoteValue>{};

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final raw = match[0]!;
    final link = match[1];
    if (link == null) {
      final token = NoteValueToken.tryParse(raw);
      if (token == null) {
        parser.addNode(md.Text(raw));
      } else {
        final value = _NoteValue(token, _assets[token.ticker.toUpperCase()]);
        values[raw] = value;
        parser.addNode(
          md.Element.text('note-value', value.frozenText)
            ..attributes['token'] = raw,
        );
      }
      return true;
    }
    final asset = _assets[link.toUpperCase()];
    if (asset == null) {
      parser.addNode(md.Text(raw));
    } else {
      final href = 'portfolio-asset:${Uri.encodeComponent(asset.ticker)}';
      links[href] = asset;
      parser.addNode(
        md.Element.text('a', asset.name.isEmpty ? asset.ticker : asset.name)
          ..attributes['href'] = href,
      );
    }
    return true;
  }
}

class _NoteValue {
  const _NoteValue(this.token, this.asset);

  final NoteValueToken token;
  final Asset? asset;

  String get ticker => token.ticker.toUpperCase();
  String get name =>
      asset?.name.isNotEmpty == true ? asset!.name : token.ticker;
  bool get isChange => token.definition.format == NoteValueFormat.percent;
  String get heading =>
      token.definition.isIndicator ? '$name ${token.indicatorLabel}' : name;
  String get dateText => ' (${formatDate(token.date)})';
  String get frozenText => '$heading ${valueText(token.result)}$dateText';

  String valueText(NoteCommandValue result) =>
      switch (token.definition.format) {
        NoteValueFormat.percent => formatSignedPercent(
          result.value / 100,
          decimals: 2,
        ),
        NoteValueFormat.price => priceText(result.value),
        NoteValueFormat.number => formatNumber(result.value),
        NoteValueFormat.bands =>
          '${priceText(result.value)} / ${priceText(result.lower!)}',
      };

  String priceText(double price) => asset == null
      ? formatNumber(price)
      : formatCurrency(price, currency: asset!.currency);
}

class _NoteValueBuilder extends MarkdownElementBuilder {
  _NoteValueBuilder(this.syntax, this.latestCandles);

  final _NoteSyntax syntax;
  final Map<String, List<AssetPriceCandle>> latestCandles;
  final _now = DateTime.now().toUtc();

  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final value = syntax.values[element.attributes['token']]!;
    final style = preferredStyle ?? parentStyle;
    TextSpan signed(String text, double amount) => TextSpan(
      text: text,
      style: (style ?? const TextStyle()).copyWith(
        color: AppTheme.changeColor(amount),
      ),
    );
    final current = value.token.liveValue(
      latestCandles[value.ticker] ?? const [],
      _now,
    );
    final isIndicator = value.token.definition.isIndicator;
    final since = current == null || isIndicator || value.token.value == 0
        ? null
        : (current.value - value.token.value) / value.token.value;
    final frozen = value.valueText(value.token.result);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '${value.heading} ', style: style),
          if (value.isChange)
            signed(frozen, value.token.value)
          else
            TextSpan(text: frozen, style: style),
          TextSpan(text: value.dateText, style: style),
          if (current != null) ...[
            if (isIndicator)
              TextSpan(text: ' · now ${value.valueText(current)}', style: style)
            else if (since != null && since.isFinite) ...[
              TextSpan(
                text: ' · now ${value.valueText(current)} ',
                style: style,
              ),
              signed(formatSignedPercent(since, decimals: 2), since),
            ],
          ],
        ],
      ),
    );
  }
}
