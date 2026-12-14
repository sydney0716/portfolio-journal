import 'package:flutter/material.dart';

import '../models/models.dart';
import '../repositories/investment_repository.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/formatters.dart';
import '../widgets/calendar_date_field.dart';

Future<bool?> showNoteEditor(
  BuildContext context,
  InvestmentRepository repository, {
  Note? note,
}) {
  if (AdaptiveLayout.of(context).isCompact) {
    return Navigator.of(context).push<bool>(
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

class _NoteEditorState extends State<_NoteEditor> {
  final _form = GlobalKey<FormState>();
  late final _id =
      widget.note?.id ?? 'note-${DateTime.now().microsecondsSinceEpoch}';
  late final _assets = widget.repository.allAssets;
  late Asset? _asset = widget.note?.asset;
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

  List<String> get _parsedTags =>
      _tags.text == _initialTags && widget.note != null
      ? widget.note!.tags
      : parseJournalTags(_tags.text);

  @override
  void dispose() {
    _date.dispose();
    _title.dispose();
    _body.dispose();
    _tags.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || _readOnly || !_form.currentState!.validate()) return;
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
      () => widget.repository.saveNote(note),
      'Could not save note',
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
          DropdownButtonFormField<String>(
            key: const Key('note-editor-asset'),
            initialValue: _asset?.ticker ?? '',
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Asset'),
            items: [
              const DropdownMenuItem(value: '', child: Text('None')),
              for (final asset in _assets)
                DropdownMenuItem(
                  value: asset.ticker,
                  child: Text(asset.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: editable
                ? (ticker) => _asset = _assets
                      .where((asset) => asset.ticker == ticker)
                      .firstOrNull
                : null,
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
          TextFormField(
            key: const Key('note-editor-body'),
            controller: _body,
            enabled: editable,
            minLines: 4,
            maxLines: 8,
            decoration: const InputDecoration(labelText: 'Body'),
            validator: (value) =>
                (value ?? '').runes.length > Note.maxBodyLength
                ? 'Use at most ${Note.maxBodyLength} characters'
                : null,
          ),
          TextFormField(
            key: const Key('note-editor-tags'),
            controller: _tags,
            enabled: editable,
            decoration: const InputDecoration(labelText: 'Tags'),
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
    return PopScope(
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
  }
}
