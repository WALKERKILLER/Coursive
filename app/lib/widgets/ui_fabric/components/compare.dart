import 'package:flutter/material.dart';

import '../../../theme/tokens.dart';
import '../fabric_context.dart';
import '../fabric_parser.dart';

Widget fabricCompare(BuildContext context, FabricBinding view) {
  final cols = fabricCells(view.block.value('cols'));
  final rows = view.block.items.map(fabricCells).toList();
  final verdict = view.block.value('verdict');
  final colors = Theme.of(context).colorScheme;
  if (cols.length < 2 || rows.isEmpty) return Text(view.block.body);
  return LayoutBuilder(
    builder: (_, size) {
      final narrow = size.maxWidth <= 420;
      Widget row(List<String> values, int index) {
        final selected = view.read('row') == '$index';
        final cells = [
          for (var i = 0; i < cols.length; i++)
            Padding(
              padding: const EdgeInsets.all(Space.sm),
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  color: selected
                      ? colors.onSecondaryContainer
                      : colors.onSurface,
                  fontWeight: index < 0 ? FontWeight.w600 : null,
                ),
                child: narrow
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 2,
                            child: Text(
                              cols[i],
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: Space.sm),
                          Expanded(
                            flex: 3,
                            child: view.markdown(
                              values.elementAtOrNull(i) ?? '',
                            ),
                          ),
                        ],
                      )
                    : view.markdown(values.elementAtOrNull(i) ?? ''),
              ),
            ),
        ];
        return Material(
          color: index < 0
              ? colors.surfaceContainerHighest
              : selected
              ? colors.secondaryContainer
              : Colors.transparent,
          borderRadius: Corners.all(Corners.sm),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: index < 0
                ? null
                : () => view.set('row', selected ? '' : '$index'),
            child: narrow
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: cells,
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [for (final c in cells) Expanded(child: c)],
                  ),
          ),
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!narrow) row(cols, -1),
          for (var i = 0; i < rows.length; i++) ...[
            row(rows[i], i),
            if (i + 1 < rows.length) const Divider(height: Space.sm),
          ],
          if (verdict.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: Space.md),
              padding: const EdgeInsets.all(Space.md),
              decoration: BoxDecoration(
                color: colors.tertiaryContainer,
                borderRadius: Corners.all(Corners.md),
              ),
              child: DefaultTextStyle.merge(
                style: TextStyle(color: colors.onTertiaryContainer),
                child: view.markdown(verdict),
              ),
            ),
        ],
      );
    },
  );
}
