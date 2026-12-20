import 'package:flutter/material.dart';

import '../models/chart_indicator.dart';
import '../services/price_history_session.dart';
import '../theme/app_theme.dart';

class ChartIndicatorsDialog extends StatelessWidget {
  const ChartIndicatorsDialog({super.key, required this.session});

  final PriceHistorySession session;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: session.indicators,
      builder: (context, indicators, _) => AlertDialog(
        title: const Text('Indicators'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (index, indicator) in indicators.indexed)
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(width: 112, child: Text(indicator.label)),
                    Switch(
                      value: indicator.enabled,
                      onChanged: (enabled) => _replace(
                        indicators,
                        index,
                        indicator.withEnabled(enabled),
                      ),
                    ),
                    if (indicator.kind.parameters.isNotEmpty)
                      TextButton(
                        onPressed: () async {
                          final updated = await showDialog<ChartIndicator>(
                            context: context,
                            builder: (_) =>
                                _IndicatorSettings(indicator: indicator),
                          );
                          if (updated != null && context.mounted) {
                            _replace(session.indicators.value, index, updated);
                          }
                        },
                        child: const Text('Settings'),
                      ),
                    TextButton(
                      onPressed: () => session.setIndicators(
                        [...indicators]..removeAt(index),
                      ),
                      child: const Text('Remove'),
                    ),
                  ],
                ),
              PopupMenuButton<ChartIndicatorKind>(
                enabled: indicators.length < ChartIndicator.maxCount,
                onSelected: (kind) => session.setIndicators([
                  ...session.indicators.value,
                  ChartIndicator.initial(kind),
                ]),
                itemBuilder: (_) => [
                  for (final kind in ChartIndicatorKind.values.where(
                    (kind) => kind.isOverlay,
                  ))
                    PopupMenuItem(value: kind, child: Text(kind.label)),
                  const PopupMenuDivider(),
                  for (final kind in ChartIndicatorKind.values.where(
                    (kind) => !kind.isOverlay,
                  ))
                    PopupMenuItem(value: kind, child: Text(kind.label)),
                ],
                child: Padding(
                  padding: const EdgeInsets.all(AppTheme.space12),
                  child: Text(
                    'Add',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: indicators.length < ChartIndicator.maxCount
                          ? AppTheme.text
                          : AppTheme.textSubtle,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  void _replace(
    List<ChartIndicator> indicators,
    int index,
    ChartIndicator indicator,
  ) {
    session.setIndicators([...indicators]..[index] = indicator);
  }
}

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

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.indicator.kind.label),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final parameter in widget.indicator.kind.parameters)
              Padding(
                padding: const EdgeInsets.only(bottom: AppTheme.space12),
                child: TextFormField(
                  controller: _controllers[parameter.key],
                  decoration: InputDecoration(labelText: parameter.label),
                  keyboardType: TextInputType.numberWithOptions(
                    decimal: parameter.decimals != 0,
                  ),
                  validator: (input) => _validate(parameter, input),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
