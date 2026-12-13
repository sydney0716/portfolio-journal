part of '../asset_detail_screen.dart';

class _ProfileValue extends StatelessWidget {
  const _ProfileValue({
    required this.label,
    required this.value,
    required this.usesCatalog,
    this.valueKey,
  });

  final String label;
  final String value;
  final bool usesCatalog;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return SizedBox(
      width: 240,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: textTheme.labelMedium),
          const SizedBox(height: AppTheme.space4),
          Text(
            value.trim().isEmpty ? '—' : value,
            key: valueKey,
            style: textTheme.titleSmall,
          ),
          if (usesCatalog)
            Text('From asset catalog', style: textTheme.labelSmall),
        ],
      ),
    );
  }
}

class _AssetProfileEdits {
  const _AssetProfileEdits({
    required this.nameOverride,
    required this.sectorOverride,
    required this.memo,
  });

  final String? nameOverride;
  final String? sectorOverride;
  final String memo;
}

class _AssetProfileDialog extends StatefulWidget {
  const _AssetProfileDialog({
    required this.asset,
    required this.profile,
    required this.effectiveName,
    required this.effectiveSector,
    required this.isReadOnly,
    required this.onSave,
  });

  final Asset asset;
  final AssetProfile? profile;
  final String effectiveName;
  final String effectiveSector;
  final bool isReadOnly;
  final Future<AssetProfile> Function(_AssetProfileEdits) onSave;

  @override
  State<_AssetProfileDialog> createState() => _AssetProfileDialogState();
}

class _AssetProfileDialogState extends State<_AssetProfileDialog> {
  bool _saving = false;
  String? _saveError;
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _sectorController;
  late final TextEditingController _memoController;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.profile?.nameOverride ?? '',
    );
    _sectorController = TextEditingController(
      text: widget.profile?.sectorOverride ?? '',
    );
    _memoController = TextEditingController(text: widget.profile?.memo ?? '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _sectorController.dispose();
    _memoController.dispose();
    super.dispose();
  }

  String? _validateOverride(String? value, int maxLength) {
    if ((value ?? '').trim().runes.length > maxLength) {
      return 'Use $maxLength characters or fewer.';
    }
    return null;
  }

  Future<void> _save() async {
    if (widget.isReadOnly) return;
    if (!_formKey.currentState!.validate()) return;
    String? normalize(String value) {
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    final edits = _AssetProfileEdits(
      nameOverride: normalize(_nameController.text),
      sectorOverride: normalize(_sectorController.text),
      memo: _memoController.text,
    );
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final saved = await widget.onSave(edits);
      if (mounted) Navigator.of(context).pop(saved);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError =
              'Could not save asset profile. Your draft is kept here; try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final dialogWidth = MediaQuery.sizeOf(context).width < 560
        ? double.maxFinite
        : 520.0;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        key: const Key('asset-settings-dialog'),
        title: Text('${widget.asset.ticker} asset settings'),
        scrollable: true,
        content: SizedBox(
          width: dialogWidth,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_saveError != null)
                    Text(
                      _saveError!,
                      key: const Key('profile-save-error'),
                      style: textTheme.bodyMedium?.copyWith(
                        color: AppTheme.negative,
                      ),
                    ),
                  SizedBox(
                    width: double.infinity,
                    child: Text(
                      '${widget.asset.ticker} · ${widget.asset.displayType} · '
                      '${widget.asset.market} · ${widget.asset.currency}\n'
                      'Ticker, type, market, currency, and accounting data are read-only.',
                      style: textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(height: AppTheme.space16),
                  Wrap(
                    spacing: AppTheme.space16,
                    runSpacing: AppTheme.space12,
                    children: [
                      _ProfileValue(
                        label: 'Display name',
                        value: widget.effectiveName,
                        usesCatalog: widget.profile?.nameOverride == null,
                        valueKey: const Key('asset-detail-settings-name'),
                      ),
                      _ProfileValue(
                        label: 'Sector',
                        value: widget.effectiveSector,
                        usesCatalog: widget.profile?.sectorOverride == null,
                        valueKey: const Key('asset-detail-settings-sector'),
                      ),
                    ],
                  ),
                  if (widget.isReadOnly) ...[
                    const SizedBox(height: AppTheme.space16),
                    Text(
                      'Connect to the portfolio server before editing this asset profile.',
                      style: textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: AppTheme.space16),
                  TextFormField(
                    key: const Key('asset-name-override'),
                    controller: _nameController,
                    enabled: !widget.isReadOnly && !_saving,
                    maxLength: AssetProfile.maxNameLength,
                    decoration: InputDecoration(
                      labelText: 'Display name override',
                      helperText:
                          'Leave blank to use catalog name: ${widget.asset.name}',
                    ),
                    validator: (value) =>
                        _validateOverride(value, AssetProfile.maxNameLength),
                  ),
                  const SizedBox(height: AppTheme.space8),
                  TextFormField(
                    key: const Key('asset-sector-override'),
                    controller: _sectorController,
                    enabled: !widget.isReadOnly && !_saving,
                    maxLength: AssetProfile.maxSectorLength,
                    decoration: InputDecoration(
                      labelText: 'Sector override',
                      helperText:
                          'Leave blank to use catalog sector: ${widget.asset.sector}',
                    ),
                    validator: (value) =>
                        _validateOverride(value, AssetProfile.maxSectorLength),
                  ),
                  const SizedBox(height: AppTheme.space8),
                  TextFormField(
                    key: const Key('asset-profile-memo'),
                    controller: _memoController,
                    enabled: !widget.isReadOnly && !_saving,
                    minLines: 4,
                    maxLines: 8,
                    maxLength: AssetProfile.maxMemoLength,
                    decoration: const InputDecoration(
                      labelText: 'Asset note',
                      alignLabelWithHint: true,
                    ),
                    validator: (value) {
                      if ((value ?? '').runes.length >
                          AssetProfile.maxMemoLength) {
                        return 'Use ${AssetProfile.maxMemoLength} characters or fewer.';
                      }
                      return null;
                    },
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      key: const Key('asset-profile-reset-overrides'),
                      onPressed: widget.isReadOnly
                          ? null
                          : () {
                              _nameController.clear();
                              _sectorController.clear();
                            },
                      child: const Text('Reset overrides to catalog'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('asset-profile-save'),
            onPressed: widget.isReadOnly || _saving ? null : _save,
            child: const Text('Save profile'),
          ),
        ],
      ),
    );
  }
}
