import 'dart:convert';
import 'dart:io';

import 'package:portfolio_journal/app/app_configuration.dart';
import 'package:portfolio_journal/models/models.dart';
import 'package:portfolio_journal/repositories/local_json_investment_repository.dart';
import 'package:portfolio_journal/services/portfolio_server_client.dart';

Future<void> main(List<String> arguments) async {
  final options = _BackfillOptions.parse(arguments);
  if (options.showHelp) {
    stdout.writeln(_usage);
    return;
  }

  try {
    final source = await _loadLedgerSource(options);
    if (options.templateFile != null) {
      await _writeTemplate(source.ledger, options);
      return;
    }

    final metadataFile = options.metadataFile;
    if (metadataFile == null) {
      stderr.writeln('Missing --metadata <path>.');
      stderr.writeln(_usage);
      exitCode = 64;
      return;
    }

    final patches = await loadAssetMetadataPatches(metadataFile);
    final result = applyAssetMetadataBackfill(source.ledger, patches);
    _printResult(result, source.description);

    if (result.changes.isEmpty) {
      stdout.writeln('No ledger metadata changes are needed.');
      return;
    }
    if (!options.confirmWrite) {
      stderr.writeln(
        'Dry run only. Re-run with --confirm-write to update the ledger.',
      );
      exitCode = 64;
      return;
    }

    await source.write(result.ledger);
    stdout.writeln('Asset metadata backfill applied.');
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exitCode = 65;
  } on ArgumentError catch (error) {
    stderr.writeln(error.message);
    exitCode = 64;
  } on StateError catch (error) {
    stderr.writeln(error.message);
    exitCode = 70;
  } on PortfolioServerException catch (error) {
    stderr.writeln(error.message);
    exitCode = error.statusCode ?? 70;
  } on IOException catch (error) {
    stderr.writeln(error);
    exitCode = 74;
  }
}

Future<List<AssetMetadataPatch>> loadAssetMetadataPatches(File file) async {
  if (!await file.exists()) {
    throw FormatException('Metadata file does not exist: ${file.path}');
  }
  final decoded = jsonDecode(await file.readAsString());
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Metadata file must be a JSON object.');
  }

  final patches = <AssetMetadataPatch>[];
  for (final entry in decoded.entries) {
    final value = entry.value;
    if (value is! Map<String, dynamic>) {
      throw FormatException('Metadata for ${entry.key} must be a JSON object.');
    }
    patches.add(AssetMetadataPatch.fromJson(entry.key, value));
  }
  return patches;
}

Map<String, dynamic> buildAssetMetadataTemplate(
  Map<String, dynamic> ledger, {
  bool includeAllAssets = false,
}) {
  final assets = _collectLedgerAssets(ledger);
  final selected = <String, Map<String, dynamic>>{};
  final tickers = assets.keys.toList()..sort();
  for (final ticker in tickers) {
    final asset = assets[ticker]!;
    if (!includeAllAssets && !_needsMetadataBackfill(asset)) continue;
    selected[ticker] = {
      'name': asset['name']?.toString() ?? '',
      'sector': asset['sector']?.toString() ?? '',
      'market': asset['market']?.toString() ?? '',
      'currency': asset['currency']?.toString() ?? '',
      'type': asset['type']?.toString() ?? '',
    };
  }
  return selected;
}

AssetMetadataBackfillResult applyAssetMetadataBackfill(
  Map<String, dynamic> ledger,
  Iterable<AssetMetadataPatch> patches,
) {
  final output = _jsonClone(ledger);
  final patchByTicker = {
    for (final patch in patches) patch.ticker.toUpperCase(): patch,
  };
  final foundTickers = <String>{};
  final changes = <AssetMetadataChange>[];

  void applyToAsset(Object? value, String location) {
    if (value is! Map<String, dynamic>) return;
    final ticker = value['ticker'];
    if (ticker is! String || ticker.trim().isEmpty) return;
    final patch = patchByTicker[ticker.toUpperCase()];
    if (patch == null) return;
    foundTickers.add(patch.ticker.toUpperCase());

    for (final entry in patch.fields.entries) {
      final previous = value[entry.key]?.toString();
      if (previous == entry.value) continue;
      changes.add(
        AssetMetadataChange(
          ticker: ticker,
          location: location,
          field: entry.key,
          before: previous,
          after: entry.value,
        ),
      );
      value[entry.key] = entry.value;
    }
  }

  final assets = _requiredList(output, 'assets');
  for (var index = 0; index < assets.length; index++) {
    applyToAsset(assets[index], 'assets[$index]');
  }

  final transactions = _requiredList(output, 'transactions');
  for (final transaction in transactions) {
    if (transaction is! Map<String, dynamic>) continue;
    final id = transaction['id']?.toString() ?? '?';
    applyToAsset(transaction['asset'], 'transactions[$id].asset');
    applyToAsset(transaction['linkedAsset'], 'transactions[$id].linkedAsset');
  }

  final journalEntries = _requiredList(output, 'journalEntries');
  for (final entry in journalEntries) {
    if (entry is! Map<String, dynamic>) continue;
    final id = entry['id']?.toString() ?? '?';
    applyToAsset(entry['asset'], 'journalEntries[$id].asset');
  }

  return AssetMetadataBackfillResult(
    ledger: output,
    changes: changes,
    missingTickers: [
      for (final patch in patches)
        if (!foundTickers.contains(patch.ticker.toUpperCase())) patch.ticker,
    ]..sort(),
  );
}

class AssetMetadataPatch {
  const AssetMetadataPatch({
    required this.ticker,
    this.name,
    this.sector,
    this.market,
    this.currency,
    this.type,
  });

  factory AssetMetadataPatch.fromJson(
    String ticker,
    Map<String, dynamic> json,
  ) {
    final normalizedTicker = ticker.trim().toUpperCase();
    if (normalizedTicker.isEmpty) {
      throw const FormatException('Metadata ticker cannot be empty.');
    }
    final type = _optionalNonEmptyString(json, 'type');
    if (type != null && !AssetType.values.any((value) => value.name == type)) {
      throw FormatException(
        'Metadata for $normalizedTicker has unsupported type "$type".',
      );
    }
    return AssetMetadataPatch(
      ticker: normalizedTicker,
      name: _optionalNonEmptyString(json, 'name'),
      sector: _optionalNonEmptyString(json, 'sector'),
      market: _optionalNonEmptyString(json, 'market')?.toUpperCase(),
      currency: _optionalNonEmptyString(json, 'currency')?.toUpperCase(),
      type: type,
    );
  }

  final String ticker;
  final String? name;
  final String? sector;
  final String? market;
  final String? currency;
  final String? type;

  Map<String, String> get fields {
    final result = <String, String>{};
    void add(String key, String? value) {
      if (value != null) result[key] = value;
    }

    add('name', name);
    add('sector', sector);
    add('market', market);
    add('currency', currency);
    add('type', type);
    return result;
  }
}

class AssetMetadataBackfillResult {
  const AssetMetadataBackfillResult({
    required this.ledger,
    required this.changes,
    required this.missingTickers,
  });

  final Map<String, dynamic> ledger;
  final List<AssetMetadataChange> changes;
  final List<String> missingTickers;

  Map<String, int> get changedOccurrenceCounts {
    final counts = <String, int>{};
    for (final change in changes) {
      final key = '${change.ticker}:${change.location}';
      counts[key] = 1;
    }
    final byTicker = <String, int>{};
    for (final key in counts.keys) {
      final ticker = key.split(':').first;
      byTicker.update(ticker, (count) => count + 1, ifAbsent: () => 1);
    }
    return byTicker;
  }
}

class AssetMetadataChange {
  const AssetMetadataChange({
    required this.ticker,
    required this.location,
    required this.field,
    required this.before,
    required this.after,
  });

  final String ticker;
  final String location;
  final String field;
  final String? before;
  final String after;
}

class _BackfillOptions {
  const _BackfillOptions({
    required this.showHelp,
    required this.confirmWrite,
    required this.useServer,
    required this.includeAllAssets,
    required this.overwriteTemplate,
    this.metadataFile,
    this.templateFile,
    this.storageFile,
  });

  factory _BackfillOptions.parse(List<String> arguments) {
    var showHelp = false;
    var confirmWrite = false;
    var useServer = false;
    var includeAllAssets = false;
    var overwriteTemplate = false;
    File? metadataFile;
    File? templateFile;
    File? storageFile;

    for (var index = 0; index < arguments.length; index++) {
      final argument = arguments[index];
      switch (argument) {
        case '--help':
        case '-h':
          showHelp = true;
        case '--confirm-write':
          confirmWrite = true;
        case '--server':
          useServer = true;
        case '--all-assets':
          includeAllAssets = true;
        case '--overwrite':
          overwriteTemplate = true;
        case '--metadata':
          metadataFile = File(
            _requiredOptionValue(arguments, ++index, argument),
          );
        case '--write-template':
          templateFile = File(
            _requiredOptionValue(arguments, ++index, argument),
          );
        case '--storage-file':
          storageFile = File(
            _requiredOptionValue(arguments, ++index, argument),
          );
        default:
          throw ArgumentError('Unknown argument: $argument');
      }
    }

    if (metadataFile != null && templateFile != null) {
      throw ArgumentError(
        'Use either --metadata or --write-template, not both.',
      );
    }
    if (useServer && storageFile != null) {
      throw ArgumentError('--storage-file cannot be combined with --server.');
    }
    return _BackfillOptions(
      showHelp: showHelp,
      confirmWrite: confirmWrite,
      useServer: useServer,
      includeAllAssets: includeAllAssets,
      overwriteTemplate: overwriteTemplate,
      metadataFile: metadataFile,
      templateFile: templateFile,
      storageFile: storageFile,
    );
  }

  final bool showHelp;
  final bool confirmWrite;
  final bool useServer;
  final bool includeAllAssets;
  final bool overwriteTemplate;
  final File? metadataFile;
  final File? templateFile;
  final File? storageFile;
}

class _LedgerSource {
  const _LedgerSource({
    required this.description,
    required this.ledger,
    required this.write,
  });

  final String description;
  final Map<String, dynamic> ledger;
  final Future<void> Function(Map<String, dynamic> ledger) write;
}

Future<_LedgerSource> _loadLedgerSource(_BackfillOptions options) async {
  if (options.useServer) return _loadServerLedgerSource();
  return _loadLocalLedgerSource(options.storageFile);
}

Future<_LedgerSource> _loadLocalLedgerSource(File? storageFile) async {
  final file =
      storageFile ?? await LocalJsonInvestmentRepository.defaultStorageFile();
  if (!await file.exists()) {
    throw StateError('Local portfolio file does not exist at ${file.path}.');
  }
  final repository = await LocalJsonInvestmentRepository.open(
    storageFile: file,
  );
  return _LedgerSource(
    description: file.path,
    ledger: repository.exportLedgerDocument(),
    write: repository.replaceLedgerDocument,
  );
}

Future<_LedgerSource> _loadServerLedgerSource() async {
  final configuration = _serverConfiguration();
  final client = HttpPortfolioServerClient(
    baseUrl: configuration.serverUrl!,
    bearerToken: configuration.serverToken!,
  );
  final remote = await client.fetchState();
  if (remote == null) {
    throw const PortfolioServerException(
      'The server portfolio has not been initialized.',
      statusCode: HttpStatus.notFound,
    );
  }
  return _LedgerSource(
    description: configuration.serverUrl!.origin,
    ledger: remote.ledger,
    write: (ledger) => client.replaceState(
      expectedRevision: remote.revision,
      ledger: ledger,
      idempotencyKey: 'asset-metadata-backfill-v1-${remote.revision}',
    ),
  );
}

AppConfiguration _serverConfiguration() {
  final environment = Platform.environment;
  return AppConfiguration.fromValues(
    dataMode: 'server',
    serverUrl:
        environment['PORTFOLIO_JOURNAL_SERVER_URL'] ??
        environment['MYFINANCE_SERVER_URL'],
    serverToken:
        environment['PORTFOLIO_JOURNAL_SERVER_TOKEN'] ??
        environment['MYFINANCE_SERVER_TOKEN'],
  );
}

Future<void> _writeTemplate(
  Map<String, dynamic> ledger,
  _BackfillOptions options,
) async {
  final templateFile = options.templateFile!;
  if (await templateFile.exists() && !options.overwriteTemplate) {
    throw StateError(
      'Template file already exists at ${templateFile.path}. '
      'Re-run with --overwrite to replace it.',
    );
  }
  final template = buildAssetMetadataTemplate(
    ledger,
    includeAllAssets: options.includeAllAssets,
  );
  const encoder = JsonEncoder.withIndent('  ');
  await templateFile.writeAsString('${encoder.convert(template)}\n');
  stdout.writeln(
    'Wrote ${template.length} metadata entries to ${templateFile.path}.',
  );
  if (template.isEmpty && !options.includeAllAssets) {
    stdout.writeln(
      'No empty, Unknown, or Other sectors were found. '
      'Use --all-assets to write a full asset template.',
    );
  }
}

void _printResult(AssetMetadataBackfillResult result, String description) {
  stdout.writeln('Ledger source: $description');
  stdout.writeln('Changed fields: ${result.changes.length}');
  final counts = result.changedOccurrenceCounts;
  final tickers = counts.keys.toList()..sort();
  for (final ticker in tickers) {
    stdout.writeln('  $ticker: ${counts[ticker]} ledger records');
  }
  if (result.missingTickers.isNotEmpty) {
    stdout.writeln('Missing tickers: ${result.missingTickers.join(', ')}');
  }
}

Map<String, Map<String, dynamic>> _collectLedgerAssets(
  Map<String, dynamic> ledger,
) {
  final assets = <String, Map<String, dynamic>>{};

  void collect(Object? value) {
    if (value is! Map<String, dynamic>) return;
    final ticker = value['ticker'];
    if (ticker is! String || ticker.trim().isEmpty) return;
    assets.putIfAbsent(ticker.toUpperCase(), () => value);
  }

  for (final asset in _requiredList(ledger, 'assets')) {
    collect(asset);
  }
  for (final transaction in _requiredList(ledger, 'transactions')) {
    if (transaction is! Map<String, dynamic>) continue;
    collect(transaction['asset']);
    collect(transaction['linkedAsset']);
  }
  for (final entry in _requiredList(ledger, 'journalEntries')) {
    if (entry is! Map<String, dynamic>) continue;
    collect(entry['asset']);
  }

  return assets;
}

bool _needsMetadataBackfill(Map<String, dynamic> asset) {
  final sector = asset['sector']?.toString().trim().toLowerCase();
  return sector == null ||
      sector.isEmpty ||
      sector == 'unknown' ||
      sector == 'other';
}

List<dynamic> _requiredList(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! List<dynamic>) {
    throw FormatException('Ledger field "$key" must be a list.');
  }
  return value;
}

Map<String, dynamic> _jsonClone(Map<String, dynamic> json) {
  return jsonDecode(jsonEncode(json)) as Map<String, dynamic>;
}

String? _optionalNonEmptyString(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) return null;
  final text = value.toString().trim();
  if (text.isEmpty) return null;
  return text;
}

String _requiredOptionValue(List<String> arguments, int index, String option) {
  if (index >= arguments.length || arguments[index].startsWith('--')) {
    throw ArgumentError('Missing value for $option.');
  }
  return arguments[index];
}

const _usage = '''
Backfill asset metadata in a Portfolio Journal ledger.

Generate a reviewable metadata file:
  dart run tool/backfill_asset_metadata.dart --write-template asset_metadata.json

Apply to local storage as a dry run:
  dart run tool/backfill_asset_metadata.dart --metadata asset_metadata.json

Apply to local storage:
  dart run tool/backfill_asset_metadata.dart --metadata asset_metadata.json --confirm-write

Apply to the configured server ledger:
  PORTFOLIO_JOURNAL_SERVER_URL=https://... \\
  PORTFOLIO_JOURNAL_SERVER_TOKEN=... \\
  dart run tool/backfill_asset_metadata.dart --server --metadata asset_metadata.json --confirm-write

Options:
  --metadata <path>        JSON object keyed by ticker with name/sector/market/currency/type fields.
  --write-template <path>  Write a metadata template from the current ledger.
  --all-assets             Include all assets in the template, not only Unknown/Other/empty sectors.
  --overwrite              Allow replacing an existing template file.
  --storage-file <path>    Use a specific local portfolio JSON file.
  --server                 Read and write the configured server ledger.
  --confirm-write          Required for actual ledger updates.
  --help                   Show this message.
''';
