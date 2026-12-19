import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/formatters.dart';
import '../utils/note_tokens.dart';
import '../widgets/asset_picker.dart';
import '../widgets/calendar_date_field.dart';
import '../widgets/note_markdown.dart';
import 'asset_detail_screen.dart';

Future<bool?> showNoteEditor(
  BuildContext context,
  InvestmentRepository repository, {
  Note? note,
}) {
  if (AdaptiveLayout.of(context).isCompact) {
    return Navigator.of(context, rootNavigator: true).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) =>
            _NoteEditor(repository: repository, note: note, compact: true),
      ),
    );
  }
  return showDialog<bool>(
    context: context,
    builder: (context) =>
        _NoteEditor(repository: repository, note: note, compact: false),
  );
}

class _NoteEditor extends StatefulWidget {
  const _NoteEditor({
    required this.repository,
    required this.note,
    required this.compact,
  });

  final InvestmentRepository repository;
  final Note? note;
  final bool compact;

  @override
  State<_NoteEditor> createState() => _NoteEditorState();
}

typedef _CommandDraft = ({
  String name,
  Asset asset,
  String text,
  int start,
  int end,
});

class _NoteEditorState extends State<_NoteEditor> {
  final _form = GlobalKey<FormState>();
  final _indicatorOptions = GlobalKey<_IndicatorOptionsState>();
  late final _id =
      widget.note?.id ?? 'note-${DateTime.now().microsecondsSinceEpoch}';
  late Asset? _asset = widget.note?.asset;
  final _pickedAssets = <String, Asset>{};
  late bool _preview = widget.note != null;
  bool _pickingInline = false;
  _CommandDraft? _pendingCommand;
  ({int start, String prefix})? _commandQuery;
  static final _commandPrefix = RegExp(r'^[a-zA-Z]*$');
  static final _whitespace = RegExp(r'\s');
  Future<Map<String, List<AssetPriceCandle>>>? _previewCandles;
  late final _date = TextEditingController(
    text: formatDateInput(widget.note?.date ?? DateTime.now()),
  );
  late final _title = TextEditingController(text: widget.note?.title);
  late final _body = TextEditingController(text: widget.note?.body);
  late final _initialTags = widget.note?.tags.join(', ') ?? '';
  late final _tags = TextEditingController(text: _initialTags);
  bool _busy = false;
  String? _error;

  bool get _readOnly => widget.repository.storageStatus.isReadOnlyCache;

  Iterable<Asset> get _previewAssets => [
    ..._pickedAssets.values,
    ...widget.repository.allAssets,
  ];

  List<String> get _parsedTags =>
      _tags.text == _initialTags && widget.note != null
      ? widget.note!.tags
      : parseJournalTags(_tags.text);

  @override
  void initState() {
    super.initState();
    _body.addListener(_updateCommandQuery);
    if (_preview && !_readOnly) _previewCandles = _loadPreviewCandles();
  }

  @override
  void dispose() {
    _date.dispose();
    _title.dispose();
    _body.dispose();
    _tags.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || _readOnly) return;
    if (!_form.currentState!.validate()) {
      if (_preview && _body.text.runes.length > Note.maxBodyLength) {
        _setPreview(false);
      }
      return;
    }
    final original = widget.note;
    final date = parseDateInput(_date.text)!;
    final note = Note(
      id: _id,
      asset: _asset,
      date: original != null && _date.text == formatDateInput(original.date)
          ? original.date
          : DateTime.utc(date.year, date.month, date.day),
      title: _title.text,
      body: _body.text,
      tags: _parsedTags,
    );
    await _submit(
      () => widget.repository.saveNote(
        note,
        linkedAssets: NoteMarkdown.referencedAssets(
          note.body,
          _pickedAssets.values,
        ),
      ),
      'Could not save note',
    );
  }

  Future<void> _pickAsset() async {
    _dismissCommands();
    final asset = await AssetPicker.show(context, widget.repository);
    if (!mounted || asset == null) return;
    setState(() {
      _asset = asset;
      _pickedAssets[asset.ticker.toUpperCase()] = asset;
    });
  }

  Future<void> _bodyChanged(String text) async {
    final selection = _body.selection;
    final end = selection.baseOffset;
    if (_pickingInline ||
        !selection.isCollapsed ||
        end < 2 ||
        !text.startsWith('[[', end - 2)) {
      return;
    }
    _pickingInline = true;
    final asset = await AssetPicker.show(context, widget.repository);
    if (!mounted) return;
    _pickingInline = false;
    if (asset == null || _body.text != text) return;
    final link = '[[${asset.ticker}]]';
    final start = end - 2;
    _insertReference(asset, start, end, link);
  }

  void _updateCommandQuery() {
    final value = _body.value;
    final end = value.selection.baseOffset;
    final text = value.text;
    final pending = _pendingCommand;
    if (pending != null && pending.text != text) {
      setState(() => _pendingCommand = null);
    }
    ({int start, String prefix})? query;
    if (!_preview &&
        !_readOnly &&
        !_busy &&
        _pendingCommand == null &&
        end > 0 &&
        value.selection.isCollapsed) {
      final start = text.lastIndexOf('/', end - 1);
      if (start >= 0 && (start == 0 || _whitespace.hasMatch(text[start - 1]))) {
        final prefix = text.substring(start + 1, end);
        if (_commandPrefix.hasMatch(prefix)) {
          query = (start: start, prefix: prefix.toLowerCase());
        }
      }
    }
    if (query != _commandQuery) setState(() => _commandQuery = query);
  }

  void _dismissCommands() {
    if (_commandQuery == null && _pendingCommand == null) return;
    setState(() {
      _commandQuery = null;
      _pendingCommand = null;
    });
  }

  Future<void> _insertCommand(String name, int start) async {
    if (_pickingInline || _busy || _readOnly) return;
    final original = _body.value;
    _dismissCommands();
    _pickingInline = true;
    try {
      final asset = await AssetPicker.show(context, widget.repository);
      if (!mounted ||
          asset == null ||
          _preview ||
          _busy ||
          _body.text != original.text ||
          _body.selection != original.selection) {
        return;
      }
      final draft = (
        name: name,
        asset: asset,
        text: original.text,
        start: start,
        end: original.selection.baseOffset,
      );
      final command = noteCommands[name]!;
      if (command.isIndicator) {
        setState(() => _pendingCommand = draft);
      } else {
        await _freezeCommand(draft, command.defaults);
      }
    } finally {
      _pickingInline = false;
    }
  }

  Future<void> _acceptIndicator(NoteCommandOptions options) async {
    final draft = _pendingCommand;
    if (draft == null || _busy || _readOnly) return;
    _dismissCommands();
    _pickingInline = true;
    try {
      await _freezeCommand(draft, options);
    } finally {
      _pickingInline = false;
    }
  }

  Future<void> _freezeCommand(
    _CommandDraft draft,
    NoteCommandOptions options,
  ) async {
    final command = noteCommands[draft.name]!;
    final ranges = command.isIndicator
        ? noteIndicatorHistoryWindows.keys
        : const [MarketHistoryRange.oneMonth];
    for (final range in ranges) {
      final window = noteIndicatorHistoryWindows[range];
      if (window != null &&
          !command.hasEnoughCandles(window.inDays + 1, options)) {
        continue;
      }
      final candles = await _loadDailyCandles(draft.asset, range);
      if (!mounted ||
          _busy ||
          _preview ||
          _body.text != draft.text ||
          (!command.isIndicator &&
              (!_body.selection.isCollapsed ||
                  _body.selection.baseOffset != draft.end))) {
        return;
      }
      if (_readOnly || candles == null) break;
      if (!command.hasEnoughCandles(candles.length, options)) continue;
      final token = NoteValueToken.freeze(
        draft.name,
        draft.asset.ticker,
        candles,
        options: options,
      );
      if (token == null) break;
      _insertReference(draft.asset, draft.start, draft.end, token.toString());
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          command.isIndicator ? 'Indicator unavailable' : 'Price unavailable',
        ),
      ),
    );
  }

  void _insertReference(Asset asset, int start, int end, String reference) {
    _pickedAssets[asset.ticker.toUpperCase()] = asset;
    _body.value = TextEditingValue(
      text: _body.text.replaceRange(start, end, reference),
      selection: TextSelection.collapsed(offset: start + reference.length),
    );
  }

  Future<List<AssetPriceCandle>?> _loadDailyCandles(
    Asset asset,
    MarketHistoryRange range,
  ) async {
    if (_readOnly) return null;
    try {
      final history = await widget.repository.fetchAssetPriceHistory(
        asset,
        range: range,
      );
      return history.freshness.status.isProblem ? null : history.candles;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, List<AssetPriceCandle>>> _loadPreviewCandles() async {
    final requests = NoteMarkdown.liveHistoryRequests(
      _body.text,
      _previewAssets,
    );
    final results = await Future.wait(
      requests.map((request) async {
        final candles = await _loadDailyCandles(request.asset, request.range);
        return (request.asset.ticker.toUpperCase(), candles);
      }),
    );
    return {
      for (final (ticker, candles) in results)
        if (candles != null && candles.isNotEmpty) ticker: candles,
    };
  }

  void _setPreview(bool preview) {
    if (preview == _preview) return;
    final candles = preview && !_readOnly ? _loadPreviewCandles() : null;
    setState(() {
      _preview = preview;
      _previewCandles = candles;
      _commandQuery = null;
      _pendingCommand = null;
    });
  }

  void _openAsset(Asset asset) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) =>
            AssetDetailScreen(repository: widget.repository, asset: asset),
      ),
    );
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete note?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _busy || _readOnly) return;
    await _submit(
      () => widget.repository.deleteNote(widget.note!.id),
      'Could not delete note',
    );
  }

  Future<void> _submit(Future<void> Function() change, String error) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await change();
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final editable = !_readOnly && !_busy;
    final pending = editable && !_preview ? _pendingCommand : null;
    final query = editable && !_preview ? _commandQuery : null;
    final commands = query == null
        ? const <MapEntry<String, NoteCommand>>[]
        : noteCommands.entries
              .where((command) => command.key.startsWith(query.prefix))
              .toList();
    final title = Text(
      widget.note == null
          ? 'New note'
          : _readOnly
          ? 'Note'
          : 'Edit note',
    );
    final fields = Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: AppTheme.space12,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error case final String error)
            Text(error, style: const TextStyle(color: AppTheme.negative)),
          InkWell(
            key: const Key('note-editor-asset'),
            onTap: editable ? _pickAsset : null,
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: 'Asset',
                enabled: editable,
                suffixIcon: !editable
                    ? null
                    : _asset == null
                    ? const Icon(Icons.arrow_drop_down)
                    : IconButton(
                        tooltip: 'Clear asset',
                        onPressed: () => setState(() => _asset = null),
                        icon: const Icon(Icons.clear),
                      ),
              ),
              child: Text(
                _asset?.name ?? 'None',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          CalendarDateField(
            fieldKey: const Key('note-editor-date'),
            controller: _date,
            firstDate: DateTime(1),
            lastDate: DateTime(9999, 12, 31),
            enabled: editable,
            validator: (value) =>
                parseDateInput(value ?? '') == null ? 'Date is required' : null,
          ),
          TextFormField(
            key: const Key('note-editor-title'),
            controller: _title,
            enabled: editable,
            decoration: const InputDecoration(labelText: 'Title'),
            validator: (value) {
              final title = value ?? '';
              if (title.trim().isEmpty) return 'Title is required';
              if (title.runes.length > Note.maxTitleLength) {
                return 'Use at most ${Note.maxTitleLength} characters';
              }
              return null;
            },
          ),
          if (!_readOnly)
            Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Edit')),
                  ButtonSegment(value: true, label: Text('Preview')),
                ],
                selected: {_preview},
                onSelectionChanged: editable
                    ? (selection) => _setPreview(selection.single)
                    : null,
                showSelectedIcon: false,
              ),
            ),
          Visibility(
            visible: !_preview,
            maintainState: true,
            child: TextFormField(
              key: const Key('note-editor-body'),
              controller: _body,
              enabled: editable,
              minLines: 4,
              maxLines: 8,
              decoration: const InputDecoration(labelText: 'Body'),
              onChanged: _bodyChanged,
              validator: (value) =>
                  (value ?? '').runes.length > Note.maxBodyLength
                  ? 'Use at most ${Note.maxBodyLength} characters'
                  : null,
            ),
          ),
          if (query != null && commands.isNotEmpty)
            Wrap(
              children: [
                for (final command in commands)
                  TextButton(
                    onPressed: () => _insertCommand(command.key, query.start),
                    child: Text(command.value.label),
                  ),
              ],
            ),
          if (pending != null)
            _IndicatorOptions(
              key: _indicatorOptions,
              command: noteCommands[pending.name]!,
              onAccept: _acceptIndicator,
              onCancel: _dismissCommands,
            ),
          if (_preview)
            FutureBuilder(
              future: _previewCandles,
              builder: (context, snapshot) => NoteMarkdown(
                body: _body.text,
                assets: _previewAssets,
                onAssetTap: _openAsset,
                latestCandles: _readOnly ? const {} : snapshot.data ?? const {},
              ),
            ),
          TextFormField(
            key: const Key('note-editor-tags'),
            controller: _tags,
            enabled: editable,
            decoration: const InputDecoration(
              labelText: 'Tags (comma-separated)',
            ),
            validator: (_) => _parsedTags.length > Note.maxTags
                ? 'Use at most ${Note.maxTags} tags'
                : null,
          ),
        ],
      ),
    );
    final actions = [
      if (!_readOnly && widget.note != null)
        TextButton(
          onPressed: editable ? _delete : null,
          child: const Text('Delete'),
        ),
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      if (!_readOnly)
        FilledButton(
          onPressed: editable ? _save : null,
          child: const Text('Save'),
        ),
    ];
    final editor = PopScope(
      canPop: !_busy,
      child: widget.compact
          ? Scaffold(
              appBar: AppBar(title: title, automaticallyImplyLeading: false),
              body: SafeArea(
                child: ListView(
                  padding: AdaptiveLayout.of(context).screenPadding,
                  children: [
                    fields,
                    const SizedBox(height: AppTheme.space12),
                    OverflowBar(
                      alignment: MainAxisAlignment.end,
                      children: actions,
                    ),
                  ],
                ),
              ),
            )
          : AlertDialog(
              title: title,
              scrollable: true,
              content: SizedBox(width: 480, child: fields),
              actions: actions,
            ),
    );
    return CallbackShortcuts(
      bindings: {
        if (commands.isNotEmpty || pending != null)
          const SingleActivator(LogicalKeyboardKey.escape): _dismissCommands,
        if (pending != null) ...{
          const SingleActivator(LogicalKeyboardKey.enter):
              _acceptIndicatorOptions,
          const SingleActivator(LogicalKeyboardKey.numpadEnter):
              _acceptIndicatorOptions,
        },
      },
      child: editor,
    );
  }

  void _acceptIndicatorOptions() => _indicatorOptions.currentState?._accept();
}

class _IndicatorOptions extends StatefulWidget {
  const _IndicatorOptions({
    super.key,
    required this.command,
    required this.onAccept,
    required this.onCancel,
  });

  final NoteCommand command;
  final ValueChanged<NoteCommandOptions> onAccept;
  final VoidCallback onCancel;

  @override
  State<_IndicatorOptions> createState() => _IndicatorOptionsState();
}

class _IndicatorOptionsState extends State<_IndicatorOptions> {
  final _form = GlobalKey<FormState>();
  late int _period = widget.command.defaults.period!;
  late double? _deviation = widget.command.defaults.deviation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.ensureVisible(context, alignment: 0.5);
    });
  }

  void _accept() {
    final form = _form.currentState!;
    if (!form.validate()) return;
    form.save();
    widget.onAccept(NoteCommandOptions(period: _period, deviation: _deviation));
  }

  @override
  Widget build(BuildContext context) {
    final command = widget.command;
    const periodDecoration = InputDecoration(labelText: 'Period');
    return Form(
      key: _form,
      child: Wrap(
        spacing: AppTheme.space8,
        runSpacing: AppTheme.space8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 112,
            child: command.periodChoices.isEmpty
                ? TextFormField(
                    decoration: periodDecoration,
                    initialValue: _period.toString(),
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: (_) => _accept(),
                    validator: (text) => (int.tryParse(text!.trim()) ?? 0) <= 0
                        ? 'Enter a positive integer'
                        : null,
                    onSaved: (text) => _period = int.parse(text!.trim()),
                  )
                : DropdownButtonFormField<int>(
                    decoration: periodDecoration,
                    initialValue: _period,
                    items: [
                      for (final period in command.periodChoices)
                        DropdownMenuItem(value: period, child: Text('$period')),
                    ],
                    onChanged: (period) => _period = period!,
                  ),
          ),
          if (command.hasDeviation)
            SizedBox(
              width: 112,
              child: TextFormField(
                decoration: const InputDecoration(labelText: 'Deviations'),
                initialValue: _deviation!.toString(),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _accept(),
                validator: (text) {
                  final number = double.tryParse(text!.trim());
                  return number == null || !number.isFinite || number <= 0
                      ? 'Enter a positive number'
                      : null;
                },
                onSaved: (text) => _deviation = double.parse(text!.trim()),
              ),
            ),
          FilledButton.tonal(onPressed: _accept, child: const Text('Insert')),
          IconButton(
            onPressed: widget.onCancel,
            tooltip: 'Cancel indicator',
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}
