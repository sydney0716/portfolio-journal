part of '../asset_detail_screen.dart';

class _ProfileValue extends StatelessWidget {
  const _ProfileValue({
    required this.label,
    required this.value,
    this.valueKey,
  });

  final String label;
  final String value;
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
        ],
      ),
    );
  }
}

class _AssetProfileDialog extends StatefulWidget {
  const _AssetProfileDialog({
    required this.asset,
    required this.profile,
    required this.isReadOnly,
    required this.onSave,
  });

  final Asset asset;
  final AssetProfile? profile;
  final bool isReadOnly;
  final Future<AssetProfile> Function(String memo) onSave;

  @override
  State<_AssetProfileDialog> createState() => _AssetProfileDialogState();
}

class _AssetProfileDialogState extends State<_AssetProfileDialog> {
  bool _saving = false;
  String? _saveError;
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _memoController;

  @override
  void initState() {
    super.initState();
    _memoController = TextEditingController(text: widget.profile?.memo ?? '');
  }

  @override
  void dispose() {
    _memoController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (widget.isReadOnly) return;
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final saved = await widget.onSave(_memoController.text);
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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_saveError != null)
                  Text(
                    _saveError!,
                    key: const Key('profile-save-error'),
                    style: textTheme.bodyMedium?.copyWith(
                      color: AppTheme.negative,
                    ),
                  ),
                if (widget.isReadOnly) const Text('Offline'),
                Wrap(
                  spacing: AppTheme.space16,
                  runSpacing: AppTheme.space12,
                  children: [
                    _ProfileValue(
                      label: 'Type',
                      value: widget.asset.displayType,
                    ),
                    _ProfileValue(label: 'Market', value: widget.asset.market),
                    _ProfileValue(
                      label: 'Currency',
                      value: widget.asset.currency,
                    ),
                    _ProfileValue(
                      label: 'Sector',
                      value: widget.asset.sector,
                      valueKey: const Key('asset-detail-settings-sector'),
                    ),
                  ],
                ),
                const SizedBox(height: AppTheme.space16),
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
              ],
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
