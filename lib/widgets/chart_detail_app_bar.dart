import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/price_history_session.dart';
import '../theme/app_theme.dart';
import '../utils/adaptive_layout.dart';
import 'chart_indicators_dialog.dart';

class ChartDetailAppBar extends StatelessWidget implements PreferredSizeWidget {
  ChartDetailAppBar({
    super.key,
    required BuildContext context,
    required this.title,
    required this.session,
    this.range,
    this.onRangeChanged,
    this.trailing,
  }) : _layout = AdaptiveLayout.of(context);

  final Widget title;
  final PriceHistorySession session;
  final MarketHistoryRange? range;
  final ValueChanged<MarketHistoryRange>? onRangeChanged;
  final Widget? trailing;
  final AdaptiveLayout _layout;

  static const _controlsHeight = 42.0;

  bool get _split => onRangeChanged != null && _layout.width < 900;

  @override
  Size get preferredSize =>
      Size.fromHeight(_layout.appBarHeight + (_split ? _controlsHeight : 0));

  @override
  Widget build(BuildContext context) {
    final controls = onRangeChanged == null ? null : _buildControls(context);
    return AppBar(
      leading: const BackButton(),
      toolbarHeight: _layout.appBarHeight,
      titleSpacing: AppTheme.space4,
      title: controls == null || _split
          ? title
          : Row(
              children: [
                Flexible(child: title),
                const SizedBox(width: AppTheme.space16),
                controls,
              ],
            ),
      actions: [?trailing],
      bottom: _split
          ? PreferredSize(
              preferredSize: const Size.fromHeight(_controlsHeight),
              child: SizedBox(
                height: _controlsHeight,
                width: double.infinity,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppTheme.space8,
                  ),
                  child: controls,
                ),
              ),
            )
          : null,
    );
  }

  Widget _buildControls(BuildContext context) {
    final buttonStyle = TextButton.styleFrom(
      minimumSize: const Size(36, 32),
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.space8),
      foregroundColor: AppTheme.textMuted,
      textStyle: Theme.of(context).textTheme.labelLarge,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          key: const Key('asset-history-range-selector'),
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final value in MarketHistoryRange.chartPresets)
              TextButton(
                key: value == range
                    ? const Key('asset-history-range-selected')
                    : null,
                onPressed: () => onRangeChanged!(value),
                style: value == range
                    ? buttonStyle.copyWith(
                        foregroundColor: const WidgetStatePropertyAll(
                          AppTheme.text,
                        ),
                        backgroundColor: const WidgetStatePropertyAll(
                          AppTheme.surfaceHover,
                        ),
                      )
                    : buttonStyle,
                child: Text(
                  value.buttonLabel,
                  key: Key('asset-history-range-${value.label}'),
                ),
              ),
          ],
        ),
        const SizedBox(
          height: 20,
          child: VerticalDivider(width: 17, color: AppTheme.border),
        ),
        Tooltip(
          message: _split ? 'Indicators' : '',
          child: TextButton(
            key: const Key('asset-history-indicators'),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => ChartIndicatorsDialog(session: session),
            ),
            style: buttonStyle,
            child: Text(_split ? 'ƒx' : 'ƒx  Indicators'),
          ),
        ),
      ],
    );
  }
}
