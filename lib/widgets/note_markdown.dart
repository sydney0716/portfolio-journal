import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:url_launcher/url_launcher.dart';

import '../models/asset.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/note_tokens.dart';

class NoteMarkdown extends StatefulWidget {
  const NoteMarkdown({
    super.key,
    required this.body,
    required this.assets,
    required this.onAssetTap,
    this.latestCloses = const {},
  });

  final String body;
  final Iterable<Asset> assets;
  final ValueChanged<Asset> onAssetTap;
  final Map<String, double> latestCloses;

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

  static Iterable<Asset> livePriceAssets(String body, Iterable<Asset> assets) {
    final syntax = _NoteSyntax(assets);
    _document(syntax).parse(body);
    return {
      for (final value in syntax.values.values)
        if (value.asset case final Asset asset
            when value.token.command == 'price')
          value.ticker: asset,
    }.values;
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
      key: ValueKey((_syntax, widget.latestCloses)),
      data: widget.body,
      extensionSet: md.ExtensionSet.gitHubFlavored,
      inlineSyntaxes: [_syntax],
      builders: {'note-value': _NoteValueBuilder(_syntax, widget.latestCloses)},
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
  bool get isChange => token.command == 'change';
  String get valueText => isChange
      ? formatSignedPercent(token.value / 100, decimals: 2)
      : priceText(token.value);
  String get dateText => ' (${formatDate(token.date)})';
  String get frozenText => '$name $valueText$dateText';

  String priceText(double price) => asset == null
      ? formatNumber(price)
      : formatCurrency(price, currency: asset!.currency);
}

class _NoteValueBuilder extends MarkdownElementBuilder {
  _NoteValueBuilder(this.syntax, this.latestCloses);

  final _NoteSyntax syntax;
  final Map<String, double> latestCloses;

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
    final now = latestCloses[value.ticker];
    final since =
        now == null || value.token.command != 'price' || value.token.value == 0
        ? null
        : (now - value.token.value) / value.token.value;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '${value.name} ', style: style),
          if (value.isChange)
            signed(value.valueText, value.token.value)
          else
            TextSpan(text: value.valueText, style: style),
          TextSpan(text: value.dateText, style: style),
          if (since != null && since.isFinite) ...[
            TextSpan(text: ' · now ${value.priceText(now!)} ', style: style),
            signed(formatSignedPercent(since, decimals: 2), since),
          ],
        ],
      ),
    );
  }
}
