import 'package:flutter/material.dart';

class SectionPanel extends StatelessWidget {
  const SectionPanel({
    super.key,
    required this.title,
    required this.child,
    this.actions,
  });

  final String title;
  final Widget child;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final panelActions = actions;
        final hasActions = panelActions != null && panelActions.isNotEmpty;
        final hasTitle = title.trim().isNotEmpty;
        final stackHeader = hasActions && constraints.maxWidth < 560;
        final titleBlock = hasTitle ? _PanelTitle(title: title) : null;
        final actionsBlock = hasActions
            ? Wrap(spacing: 8, runSpacing: 8, children: panelActions)
            : null;
        final header = _panelHeader(
          title: titleBlock,
          actions: actionsBlock,
          stack: stackHeader,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (header != null) ...[header, const SizedBox(height: 14)],
            child,
          ],
        );
      },
    );
  }
}

Widget? _panelHeader({Widget? title, Widget? actions, required bool stack}) {
  if (title == null && actions == null) return null;
  if (title == null) {
    return Align(alignment: Alignment.centerRight, child: actions);
  }
  if (actions == null) return title;
  if (stack) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title,
        const SizedBox(height: 12),
        Align(alignment: Alignment.centerLeft, child: actions),
      ],
    );
  }
  return Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(child: title),
      const SizedBox(width: 12),
      Flexible(
        child: Align(alignment: Alignment.centerRight, child: actions),
      ),
    ],
  );
}

class _PanelTitle extends StatelessWidget {
  const _PanelTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(title, style: Theme.of(context).textTheme.titleMedium);
  }
}
