import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:url_launcher/url_launcher.dart';

import '../models/asset.dart';

class NoteMarkdown extends StatefulWidget {
  const NoteMarkdown({
    super.key,
    required this.body,
    required this.assets,
    required this.onAssetTap,
  });

  final String body;
  final Iterable<Asset> assets;
  final ValueChanged<Asset> onAssetTap;

  static String firstLine(String body, Iterable<Asset> assets) {
    final line = const LineSplitter().convert(body).firstOrNull ?? '';
    return _document(
      _AssetLinkSyntax(assets),
    ).parse(line).map((node) => node.textContent).join(' ');
  }

  static Iterable<Asset> referencedAssets(String body, Iterable<Asset> assets) {
    final syntax = _AssetLinkSyntax(assets);
    _document(syntax).parse(body);
    return syntax.links.values;
  }

  @override
  State<NoteMarkdown> createState() => _NoteMarkdownState();
}

class _NoteMarkdownState extends State<NoteMarkdown> {
  late var _syntax = _AssetLinkSyntax(widget.assets);

  @override
  void didUpdateWidget(NoteMarkdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.body != widget.body ||
        !listEquals(oldWidget.assets.toList(), widget.assets.toList())) {
      _syntax = _AssetLinkSyntax(widget.assets);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MarkdownBody(
      // MarkdownBody caches its parsed document when only inlineSyntaxes change.
      key: ObjectKey(_syntax),
      data: widget.body,
      extensionSet: md.ExtensionSet.gitHubFlavored,
      inlineSyntaxes: [_syntax],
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

md.Document _document(_AssetLinkSyntax syntax) => md.Document(
  extensionSet: md.ExtensionSet.gitHubFlavored,
  inlineSyntaxes: [syntax],
  encodeHtml: false,
);

class _AssetLinkSyntax extends md.InlineSyntax {
  _AssetLinkSyntax(Iterable<Asset> assets)
    : _assets = {for (final asset in assets) asset.ticker.toUpperCase(): asset},
      super(r'\[\[([^\[\]\r\n]+)\]\]');

  final Map<String, Asset> _assets;
  final links = <String, Asset>{};

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final asset = _assets[match[1]!.toUpperCase()];
    if (asset == null) {
      parser.addNode(md.Text(match[0]!));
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
