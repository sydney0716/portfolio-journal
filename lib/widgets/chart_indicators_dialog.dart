import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/chart_indicator.dart';
import '../services/price_history_session.dart';
import '../theme/app_theme.dart';

class ChartIndicatorsDialog extends StatefulWidget {
  const ChartIndicatorsDialog({super.key, required this.session});

  final PriceHistorySession session;

  @override
  State<ChartIndicatorsDialog> createState() => _ChartIndicatorsDialogState();
}

class _ChartIndicatorsDialogState extends State<ChartIndicatorsDialog> {
  final _scroll = ScrollController();
  String _query = '';

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _add(ChartIndicatorKind kind) {
    final indicators = widget.session.indicators.value;
    if (indicators.length >= ChartIndicator.maxCount) return;
    widget.session.setIndicators([...indicators, ChartIndicator.initial(kind)]);
  }

  void _replace(int index, ChartIndicator indicator) {
    widget.session.setIndicators(
      [...widget.session.indicators.value]..[index] = indicator,
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = {
      for (final group in ChartIndicatorGroup.values)
        group: group.kinds
            .where(
              (kind) =>
                  kind.abbreviation.toLowerCase().contains(_query) ||
                  kind.label.toLowerCase().contains(_query),
            )
            .toList(),
    }..removeWhere((_, kinds) => kinds.isEmpty);
    final firstMatch = groups.values.firstOrNull?.first;
    void addFirstMatch() {
      if (firstMatch != null) _add(firstMatch);
    }

    return Dialog(
      constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
      insetPadding: const EdgeInsets.all(AppTheme.space16),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppTheme.space24,
                AppTheme.space8,
                AppTheme.space12,
                AppTheme.space4,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Indicators',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppTheme.space16,
                0,
                AppTheme.space16,
                AppTheme.space12,
              ),
              child: CallbackShortcuts(
                bindings: _enterShortcuts(addFirstMatch),
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: 'Search indicators',
                    prefixIcon: Icon(Icons.search),
                  ),
                  textInputAction: TextInputAction.search,
                  onChanged: (text) {
                    final query = text.trim().toLowerCase();
                    if (query == _query) return;
                    _scroll.jumpTo(0);
                    setState(() => _query = query);
                  },
                  onSubmitted: (_) => addFirstMatch(),
                ),
              ),
            ),
            const Divider(),
            Expanded(
              child: ValueListenableBuilder(
                valueListenable: widget.session.indicators,
                builder: (context, indicators, _) {
                  final canAdd = indicators.length < ChartIndicator.maxCount;
                  return SingleChildScrollView(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(
                      AppTheme.space16,
                      0,
                      AppTheme.space16,
                      AppTheme.space16,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_query.isEmpty && indicators.isNotEmpty) ...[
                          _heading(context, 'On chart'),
                          for (final (index, indicator) in indicators.indexed)
                            _onChartRow(context, index, indicator),
                          const SizedBox(height: AppTheme.space8),
                          const Divider(),
                        ],
                        for (final entry in groups.entries) ...[
                          _heading(context, entry.key.label),
                          for (final kind in entry.value)
                            _CatalogueRow(
                              kind: kind,
                              count: indicators
                                  .where((indicator) => indicator.kind == kind)
                                  .length,
                              onAdd: canAdd ? () => _add(kind) : null,
                            ),
                        ],
                        if (groups.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(AppTheme.space12),
                            child: Text(
                              'No matches',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _heading(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.fromLTRB(
      AppTheme.space8,
      AppTheme.space12,
      AppTheme.space8,
      AppTheme.space4,
    ),
    child: Semantics(
      header: true,
      child: Text(label, style: Theme.of(context).textTheme.labelMedium),
    ),
  );

  Widget _onChartRow(
    BuildContext context,
    int index,
    ChartIndicator indicator,
  ) {
    final colors = switch (indicator.kind) {
      ChartIndicatorKind.superTrend => [AppTheme.positive, AppTheme.negative],
      ChartIndicatorKind.kdj ||
      ChartIndicatorKind.dmi => [AppTheme.chartPalette.first],
      _ => [AppTheme.chartPalette[index % AppTheme.chartPalette.length]],
    };

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.space8),
      child: Row(
        children: [
          for (final color in colors)
            SizedBox(
              width: AppTheme.space4,
              height: AppTheme.space8,
              child: ColoredBox(color: color),
            ),
          if (colors.length == 1) const SizedBox(width: AppTheme.space4),
          const SizedBox(width: AppTheme.space8),
          Expanded(
            child: Text(
              indicator.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Semantics(
            label: indicator.label,
            child: Switch(
              value: indicator.enabled,
              onChanged: (enabled) =>
                  _replace(index, indicator.withEnabled(enabled)),
            ),
          ),
          SizedBox(
            width: 88,
            child: indicator.kind.parameters.isEmpty
                ? null
                : TextButton(
                    onPressed: () async {
                      final updated = await showDialog<ChartIndicator>(
                        context: context,
                        builder: (_) =>
                            _IndicatorSettings(indicator: indicator),
                      );
                      if (updated != null && context.mounted) {
                        _replace(index, updated);
                      }
                    },
                    child: const Text('Settings', softWrap: false),
                  ),
          ),
          IconButton(
            tooltip: 'Remove ${indicator.label}',
            onPressed: () => widget.session.setIndicators(
              [...widget.session.indicators.value]..removeAt(index),
            ),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}

class _CatalogueRow extends StatelessWidget {
  const _CatalogueRow({
    required this.kind,
    required this.count,
    required this.onAdd,
  });

  final ChartIndicatorKind kind;
  final int count;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final foreground = onAdd == null ? AppTheme.textSubtle : AppTheme.text;
    final secondary = onAdd == null ? AppTheme.textSubtle : AppTheme.textMuted;
    return Semantics(
      button: true,
      enabled: onAdd != null,
      child: InkWell(
        onTap: onAdd,
        onFocusChange: (focused) {
          if (focused) Scrollable.ensureVisible(context);
        },
        hoverColor: AppTheme.surfaceHover,
        focusColor: AppTheme.accent.withValues(alpha: .18),
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        child: SizedBox(
          height: 40,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.space8),
            child: Row(
              children: [
                SizedBox(
                  width: 56,
                  child: Text(
                    kind.abbreviation,
                    style: text.labelLarge?.copyWith(color: foreground),
                  ),
                ),
                Expanded(
                  child: Text(
                    kind.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium?.copyWith(color: secondary),
                  ),
                ),
                const SizedBox(width: AppTheme.space8),
                SizedBox(
                  width: 40,
                  child: Text(
                    kind.isOverlay ? 'Price' : 'Pane',
                    textAlign: TextAlign.end,
                    style: text.labelMedium?.copyWith(color: secondary),
                  ),
                ),
                SizedBox(
                  width: 32,
                  child: count == 0
                      ? null
                      : Semantics(
                          label: '$count added',
                          excludeSemantics: true,
                          child: Text(
                            '$count',
                            textAlign: TextAlign.end,
                            style: text.labelMedium?.copyWith(color: secondary),
                          ),
                        ),
                ),
                const SizedBox(width: AppTheme.space12),
                Icon(Icons.add, color: foreground),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Map<ShortcutActivator, VoidCallback> _enterShortcuts(VoidCallback submit) => {
  const SingleActivator(LogicalKeyboardKey.enter): submit,
  const SingleActivator(LogicalKeyboardKey.numpadEnter): submit,
};

class _IndicatorSettings extends StatefulWidget {
  const _IndicatorSettings({required this.indicator});

  final ChartIndicator indicator;

  @override
  State<_IndicatorSettings> createState() => _IndicatorSettingsState();
}

class _IndicatorSettingsState extends State<_IndicatorSettings> {
  final _form = GlobalKey<FormState>();
  late final _controllers = {
    for (final field in widget.indicator.kind.parameters)
      field.key: TextEditingController(
        text: widget.indicator[field.key].toStringAsFixed(field.decimals),
      ),
  };

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _validate(IndicatorParameter parameter, String? input) {
    final error = parameter.validate(input);
    if (error != null) return error;
    if (parameter.key == 'fast') {
      final slow = num.tryParse(_controllers['slow']!.text.trim());
      final fast = num.parse(input!.trim());
      if (slow != null && fast >= slow) return 'Must be less than slow';
    }
    return null;
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final indicator = ChartIndicator.tryCreate(widget.indicator.kind, {
      for (final entry in _controllers.entries)
        entry.key: num.parse(entry.value.text.trim()),
    }, enabled: widget.indicator.enabled);
    if (indicator != null) Navigator.of(context).pop(indicator);
  }

  void _reset() {
    for (final parameter in widget.indicator.kind.parameters) {
      _controllers[parameter.key]!.text = parameter.initial.toStringAsFixed(
        parameter.decimals,
      );
    }
    _form.currentState!.clearError();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Dialog(
      constraints: const BoxConstraints(maxWidth: 420, maxHeight: 640),
      insetPadding: const EdgeInsets.all(AppTheme.space16),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppTheme.space16),
              child: Text(widget.indicator.kind.label, style: text.titleLarge),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  AppTheme.space16,
                  0,
                  AppTheme.space16,
                  AppTheme.space16,
                ),
                child: CallbackShortcuts(
                  bindings: _enterShortcuts(_save),
                  child: Form(
                    key: _form,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: AppTheme.space8,
                      children: [
                        for (final parameter
                            in widget.indicator.kind.parameters)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                    top: AppTheme.space12,
                                    right: AppTheme.space8,
                                  ),
                                  child: ExcludeSemantics(
                                    child: Text(
                                      parameter.label,
                                      style: text.bodyMedium,
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 152,
                                child: Semantics(
                                  label: parameter.label,
                                  child: TextFormField(
                                    controller: _controllers[parameter.key],
                                    decoration: const InputDecoration(
                                      errorMaxLines: 3,
                                    ),
                                    keyboardType:
                                        TextInputType.numberWithOptions(
                                          decimal: parameter.decimals != 0,
                                        ),
                                    textInputAction: TextInputAction.done,
                                    onFieldSubmitted: (_) => _save(),
                                    validator: (input) =>
                                        _validate(parameter, input),
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.all(AppTheme.space8),
              child: Row(
                children: [
                  TextButton(onPressed: _reset, child: const Text('Reset')),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: AppTheme.space4),
                  FilledButton(onPressed: _save, child: const Text('Save')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
