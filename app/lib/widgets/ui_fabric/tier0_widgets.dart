import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../states.dart';
import 'fabric_context.dart';
import 'fabric_parser.dart';

Widget fabricTier0(BuildContext context, FabricBinding view) {
  final b = view.block;
  if (b.kind == 'task') {
    final checked = b.value('checked').isNotEmpty;
    return CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      value: view.flag('checked', checked),
      title: view.markdown(b.items.first),
      onChanged: (_) => view.toggle('checked', checked),
    );
  }
  if (b.kind == 'table') {
    return _SortableTable(view, key: ValueKey((view.host.scopeId, b.hash)));
  }
  final theme = Theme.of(context), colors = theme.colorScheme;
  final (icon, label, color) = switch (b.kind) {
    'theorem' => (Icons.functions_rounded, l10n.fabricTheorem, colors.primary),
    'proof' => (Icons.rule_rounded, l10n.fabricProof, colors.secondary),
    'pitfall' => (Icons.report_rounded, l10n.fabricPitfall, colors.error),
    'warning' => (
      Icons.warning_amber_rounded,
      l10n.fabricWarning,
      colors.error,
    ),
    'tip' => (Icons.lightbulb_rounded, l10n.fabricTip, colors.tertiary),
    'example' => (Icons.menu_book_rounded, l10n.fabricExample, colors.primary),
    _ => (Icons.notes_rounded, l10n.fabricDetails, colors.secondary),
  };
  final expanded = b.value('collapsed') != '-';
  final open = view.flag('open', expanded);
  final light = b.kind == 'details';
  final body = !open
      ? const SizedBox.shrink()
      : Padding(
          padding: EdgeInsets.fromLTRB(
            light ? Space.xxl : Space.lg,
            0,
            Space.lg,
            Space.md,
          ),
          child: view.markdown(b.items.first),
        );
  return Material(
    color: light
        ? Colors.transparent
        : Color.alphaBlend(
            color.withValues(alpha: .09),
            colors.surfaceContainer,
          ),
    borderRadius: Corners.all(Corners.md),
    clipBehavior: Clip.antiAlias,
    child: Stack(
      children: [
        if (!light)
          PositionedDirectional(
            start: 0,
            top: 0,
            bottom: 0,
            width: Space.xs,
            child: ColoredBox(color: color),
          ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => view.toggle('open', expanded),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: light ? Space.xs : Space.lg,
                  vertical: Space.md,
                ),
                child: Row(
                  children: [
                    if (!light)
                      Icon(icon, color: color, semanticLabel: label, size: 20)
                    else
                      Icon(
                        open
                            ? Icons.expand_more_rounded
                            : Icons.chevron_right_rounded,
                        color: color,
                      ),
                    const SizedBox(width: Space.sm),
                    Expanded(
                      child: DefaultTextStyle(
                        style: theme.textTheme.titleSmall!.copyWith(
                          fontWeight: FontWeight.w600,
                          color: light ? colors.onSurface : color,
                        ),
                        child: view.markdown(b.title.isEmpty ? label : b.title),
                      ),
                    ),
                    if (!light)
                      Icon(
                        open
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        color: color,
                      ),
                  ],
                ),
              ),
            ),
            if (MediaQuery.disableAnimationsOf(context))
              body
            else
              AnimatedSize(
                alignment: Alignment.topCenter,
                duration: Motion.durationOf(context, Motion.short4),
                curve: Motion.emphasizedDecelerate,
                child: body,
              ),
          ],
        ),
      ],
    ),
  );
}

class _SortableTable extends StatefulWidget {
  const _SortableTable(this.view, {super.key});
  final FabricBinding view;
  @override
  State<_SortableTable> createState() => _TableState();
}

class _TableState extends State<_SortableTable> {
  final scroll = ScrollController();
  String filter = '';
  int? sort;
  bool descending = false;

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final cols = fabricCells(view.block.value('cols'));
    final rows = view.block.items.map(fabricCells).toList();
    final theme = Theme.of(context), cs = theme.colorScheme;
    final filterable = rows.length >= 6;
    if (filter.isNotEmpty) {
      rows.removeWhere((r) => !r.join(' ').toLowerCase().contains(filter));
    }
    String cell(List<String> r, int i) => r.elementAtOrNull(i) ?? '';
    final column = sort;
    if (column != null) {
      rows.sort((a, b) {
        final x = cell(a, column), y = cell(b, column);
        final l = num.tryParse(x), r = num.tryParse(y);
        return (descending ? -1 : 1) *
            (l != null && r != null ? l.compareTo(r) : x.compareTo(y));
      });
    }
    return Material(
      color: cs.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: Corners.all(Corners.md),
        side: BorderSide(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (filterable)
            Padding(
              padding: const EdgeInsets.all(Space.sm),
              child: TextFormField(
                maxLength: 100,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: l10n.fabricFilter,
                  counterText: '',
                  prefixIcon: const Icon(Icons.search_rounded),
                ),
                onChanged: (s) =>
                    setState(() => filter = s.trim().toLowerCase()),
              ),
            ),
          LayoutBuilder(
            builder: (_, bounds) {
              const copyWidth = 40.0;
              final minWidth = MediaQuery.textScalerOf(context)
                  .scale(76)
                  .clamp(76, 140);
              final width = math.max(
                bounds.maxWidth,
                cols.length * minWidth + copyWidth,
              );
              final overflow = width > bounds.maxWidth;
              Widget row(
                List<String> values, {
                bool header = false,
              }) => DecoratedBox(
                decoration: BoxDecoration(
                  color: header ? cs.surfaceContainerHighest : null,
                  border: Border(
                    bottom: BorderSide(width: .6, color: cs.outlineVariant),
                  ),
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < cols.length; i++)
                      Expanded(
                        child: header
                            ? InkWell(
                                onTap: () => setState(() {
                                  descending = sort == i && !descending;
                                  sort = i;
                                }),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: Space.sm,
                                    vertical: Space.md,
                                  ),
                                  child: Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          cols[i],
                                          style: theme.textTheme.labelLarge
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ),
                                      const SizedBox(width: Space.xs),
                                      Icon(
                                        sort == i
                                            ? (descending
                                                  ? Icons.arrow_downward_rounded
                                                  : Icons.arrow_upward_rounded)
                                            : Icons.unfold_more_rounded,
                                        size: 16,
                                        color: sort == i
                                            ? cs.primary
                                            : cs.onSurfaceVariant,
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : Padding(
                                padding: const EdgeInsets.all(Space.sm),
                                child: view.markdown(cell(values, i)),
                              ),
                      ),
                    SizedBox(
                      width: copyWidth,
                      child: header
                          ? null
                          : IconButton(
                              tooltip: l10n.fabricCopyRow,
                              constraints: const BoxConstraints.tightFor(
                                width: copyWidth,
                                height: copyWidth,
                              ),
                              padding: EdgeInsets.zero,
                              icon: Icon(
                                Icons.content_copy_rounded,
                                size: 17,
                                color: cs.onSurfaceVariant,
                              ),
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: values.join('\t')),
                                );
                                if (context.mounted) {
                                  showToast(
                                    context,
                                    l10n.commonCopied,
                                    kind: ToastKind.success,
                                  );
                                }
                              },
                            ),
                    ),
                  ],
                ),
              );
              return Scrollbar(
                controller: scroll,
                thumbVisibility: overflow,
                notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
                child: SingleChildScrollView(
                  controller: scroll,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: width,
                    child: Column(
                      children: [
                        row(cols, header: true),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 320),
                          child: ListView.builder(
                            primary: false,
                            shrinkWrap: true,
                            padding: EdgeInsets.zero,
                            itemCount: rows.length,
                            itemBuilder: (_, i) => row(rows[i]),
                          ),
                        ),
                        if (overflow) const SizedBox(height: Space.sm),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
