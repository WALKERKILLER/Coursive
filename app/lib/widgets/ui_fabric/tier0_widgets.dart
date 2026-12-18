import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/tokens.dart';
import '../../l10n/l10n.dart';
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
  if (b.kind == 'table') return _SortableTable(view);
  final colors = Theme.of(context).colorScheme;
  final (icon, label, color) = switch (b.kind) {
    'theorem' => (Icons.functions, l10n.fabricTheorem, colors.primary),
    'proof' => (Icons.rule, l10n.fabricProof, colors.secondary),
    'pitfall' => (Icons.report_outlined, l10n.fabricPitfall, colors.error),
    'warning' => (Icons.warning_amber, l10n.fabricWarning, colors.error),
    'tip' => (Icons.lightbulb_outline, l10n.fabricTip, colors.tertiary),
    'example' => (Icons.menu_book, l10n.fabricExample, colors.primary),
    _ => (Icons.notes, l10n.fabricDetails, colors.secondary),
  };
  final expanded = b.value('collapsed') != '-';
  final open = view.flag('open', expanded);
  return Material(
    color: Color.alphaBlend(
      color.withValues(alpha: .06),
      colors.surfaceContainerHigh,
    ),
    borderRadius: Corners.all(Corners.md),
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: color, width: Space.xs),
        ),
        borderRadius: Corners.all(Corners.md),
      ),
      child: AnimatedSwitcher(
        duration: Motion.durationOf(context, Motion.short4),
        child: Column(
          key: ValueKey(open),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              dense: true,
              leading: Icon(icon, color: color, semanticLabel: label),
              title: view.markdown(b.title.isEmpty ? label : b.title),
              trailing: Icon(open ? Icons.expand_less : Icons.expand_more),
              onTap: () => view.toggle('open', expanded),
            ),
            if (open)
              Padding(
                padding: const EdgeInsets.all(Space.md),
                child: view.markdown(b.items.first),
              ),
          ],
        ),
      ),
    ),
  );
}

class _SortableTable extends StatelessWidget {
  const _SortableTable(this.view);
  final FabricBinding view;

  @override
  Widget build(BuildContext context) {
    final cols = fabricCells(view.block.value('cols'));
    final rows = view.block.items.map(fabricCells).toList();
    final filter = view.read('filter') ?? '';
    rows.removeWhere(
      (r) => !r.join(' ').toLowerCase().contains(filter.toLowerCase()),
    );
    final sort = int.tryParse(view.read('sort') ?? '');
    final descending = view.flag('desc');
    String cell(List<String> r, int i) => r.elementAtOrNull(i) ?? '';
    if (sort != null && sort >= 0 && sort < cols.length) {
      rows.sort((a, b) {
        final x = cell(a, sort), y = cell(b, sort);
        final l = num.tryParse(x), r = num.tryParse(y);
        return (descending ? -1 : 1) *
            (l != null && r != null ? l.compareTo(r) : x.compareTo(y));
      });
    }
    Widget row(List<String> values, {bool header = false}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < cols.length; i++)
          SizedBox(
            width: 160,
            child: Padding(
              padding: const EdgeInsets.all(Space.xs),
              child: header
                  ? TextButton(
                      onPressed: () {
                        view.set('desc', sort == i && !descending ? '1' : '0');
                        view.set('sort', '$i');
                      },
                      child: Text(
                        '${cols[i]}${sort == i ? (descending ? " ↓" : " ↑") : ""}',
                      ),
                    )
                  : view.markdown(cell(values, i)),
            ),
          ),
        if (!header)
          IconButton(
            tooltip: l10n.fabricCopyRow,
            onPressed: () =>
                Clipboard.setData(ClipboardData(text: values.join('\t'))),
            icon: const Icon(Icons.copy_outlined),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          initialValue: filter,
          maxLength: 100,
          decoration: InputDecoration(
            hintText: l10n.fabricFilter,
            counterText: '',
            prefixIcon: const Icon(Icons.search),
          ),
          onChanged: (s) => view.set('filter', s),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              row(cols, header: true),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: SizedBox(
                  width: 160.0 * cols.length + Space.xxxl,
                  child: ListView.builder(
                    primary: false,
                    shrinkWrap: true,
                    itemCount: rows.length,
                    itemBuilder: (_, i) => row(rows[i]),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
