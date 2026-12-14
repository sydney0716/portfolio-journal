part of 'journal_screen.dart';

class _JournalNotesTab extends StatefulWidget {
  const _JournalNotesTab({
    required this.repository,
    required this.dataRevision,
    required this.onLedgerChanged,
  });

  final InvestmentRepository repository;
  final int dataRevision;
  final VoidCallback? onLedgerChanged;

  @override
  State<_JournalNotesTab> createState() => _JournalNotesTabState();
}

class _JournalNotesTabState extends State<_JournalNotesTab>
    with AutomaticKeepAliveClientMixin {
  late Future<List<Note>> _notes;
  (String?,)? _asset;
  String? _tag;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _notes = widget.repository.getNotes();
  }

  @override
  void didUpdateWidget(_JournalNotesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      _asset = null;
      _tag = null;
    }
    if (oldWidget.repository != widget.repository ||
        oldWidget.dataRevision != widget.dataRevision) {
      _notes = widget.repository.getNotes();
    }
  }

  void _reload() {
    final notes = widget.repository.getNotes();
    setState(() {
      _notes = notes;
    });
  }

  Future<void> _edit([Note? note]) async {
    final repository = widget.repository;
    final saved = await showNoteEditor(context, repository, note: note);
    if (saved != true || !mounted || repository != widget.repository) return;
    _reload();
    widget.onLedgerChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return FutureBuilder<List<Note>>(
      future: _notes,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return DataLoadErrorView(
            title: 'Could not load notes',
            error: snapshot.error,
            onRetry: _reload,
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return _buildNotes(context, snapshot.data!);
      },
    );
  }

  Widget _buildNotes(BuildContext context, List<Note> notes) {
    final assets = {
      for (final note in notes)
        if (note.asset case final Asset asset) asset.ticker: asset.name,
    };
    final tickers = assets.keys.toList()
      ..sort((a, b) => assets[a]!.compareTo(assets[b]!));
    final assetOptions = {
      (null,): 'None',
      for (final ticker in tickers) (ticker,): assets[ticker]!,
    };
    final tags = {for (final note in notes) ...note.tags}.toList()..sort();
    final asset = assetOptions.containsKey(_asset) ? _asset : null;
    final tag = tags.contains(_tag) ? _tag : null;
    final visible = notes.where((note) {
      return (asset == null || note.asset?.ticker == asset.$1) &&
          (tag == null || note.tags.contains(tag));
    }).toList()..sort((a, b) => b.date.compareTo(a.date));

    final layout = AdaptiveLayout.of(context);
    return CustomScrollView(
      key: const PageStorageKey('journal-notes-list'),
      slivers: [
        SliverPadding(
          padding: layout.screenPadding,
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: AppTheme.space12,
                  children: [
                    if (!widget.repository.storageStatus.isReadOnlyCache)
                      FilledButton(
                        onPressed: () => _edit(),
                        child: const Text('New note'),
                      ),
                    if (notes.isNotEmpty)
                      Wrap(
                        spacing: AppTheme.space12,
                        runSpacing: AppTheme.space8,
                        children: [
                          _JournalFilter<(String?,)>(
                            key: const Key('notes-asset-filter'),
                            label: 'Asset',
                            value: asset,
                            options: assetOptions,
                            onChanged: (value) =>
                                setState(() => _asset = value),
                          ),
                          _JournalFilter<String>(
                            key: const Key('notes-tag-filter'),
                            label: 'Tag',
                            value: tag,
                            options: {for (final tag in tags) tag: tag},
                            onChanged: (value) => setState(() => _tag = value),
                          ),
                        ],
                      ),
                    if (visible.isEmpty) const Text('No notes'),
                  ],
                ),
              ),
              SliverList.builder(
                itemCount: visible.length,
                itemBuilder: (context, index) {
                  final note = visible[index];
                  final preview = const LineSplitter()
                      .convert(note.body)
                      .firstOrNull;
                  return ListTile(
                    key: ValueKey('note-${note.id}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(note.title),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          [
                            formatDate(note.date),
                            ?note.asset?.name,
                            ...note.tags,
                          ].join(' · '),
                        ),
                        if (preview != null && preview.isNotEmpty)
                          Text(
                            preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                    onTap: () => _edit(note),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}
