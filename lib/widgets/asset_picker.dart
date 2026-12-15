import 'dart:async';

import 'package:flutter/material.dart';

import '../models/asset.dart';
import '../repositories/investment_repository.dart';
import '../theme/app_theme.dart';

class AssetPicker extends StatefulWidget {
  const AssetPicker({super.key, required this.repository});

  final InvestmentRepository repository;

  static Future<Asset?> show(
    BuildContext context,
    InvestmentRepository repository,
  ) => showDialog<Asset>(
    context: context,
    builder: (context) => AssetPicker(repository: repository),
  );

  @override
  State<AssetPicker> createState() => _AssetPickerState();
}

class _AssetPickerState extends State<AssetPicker> {
  Timer? _debounce;
  int _request = 0;
  List<Asset>? _results;

  @override
  void initState() {
    super.initState();
    _search('', _request);
  }

  void _queryChanged(String query) {
    final request = ++_request;
    _debounce?.cancel();
    setState(() => _results = null);
    _debounce = Timer(
      const Duration(milliseconds: 300),
      () => _search(query, request),
    );
  }

  Future<void> _search(String query, int request) async {
    final assets = await widget.repository.searchAssets(query);
    if (mounted && request == _request) setState(() => _results = assets);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    return AlertDialog(
      content: SizedBox(
        width: 420,
        height: 360,
        child: Column(
          spacing: AppTheme.space12,
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Search assets'),
              onChanged: _queryChanged,
            ),
            Expanded(
              child: switch (results) {
                null => const Center(child: CircularProgressIndicator()),
                [] => const Center(child: Text('No results')),
                final assets => ListView.builder(
                  itemCount: assets.length,
                  itemBuilder: (context, index) {
                    final asset = assets[index];
                    return ListTile(
                      title: Text(asset.name),
                      subtitle: Text('${asset.ticker} · ${asset.market}'),
                      onTap: () => Navigator.pop(context, asset),
                    );
                  },
                ),
              },
            ),
          ],
        ),
      ),
    );
  }
}
