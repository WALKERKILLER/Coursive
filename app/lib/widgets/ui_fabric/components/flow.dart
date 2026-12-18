import 'package:flutter/material.dart';

import '../../../theme/tokens.dart';
import '../fabric_context.dart';
import '../fabric_parser.dart';

typedef _Edge = (String, String, String);

class FabricFlow extends StatelessWidget {
  const FabricFlow(this.view, {super.key});
  final FabricBinding view;
  @override
  Widget build(BuildContext context) {
    final preferRow = view.block.value('dir').toUpperCase() == 'LR';
    final nodes = <String, String>{};
    final edges = <_Edge>[];
    final plain = <String>[];
    for (final line in view.block.items) {
      final m = fabricEdge.firstMatch(line);
      if (m == null) {
        plain.add(line);
        continue;
      }
      for (final i in [1, 3]) {
        final id = m[i]!;
        nodes.putIfAbsent(id, () => id);
        if ((m[i + 1] ?? '').isNotEmpty) nodes[id] = m[i + 1]!;
      }
      edges.add((m[1]!, m[3]!, m[5] ?? ''));
    }
    if (nodes.isEmpty) return Text(view.block.body);
    // Layer the acyclic portion. Break a cycle at its first remaining node
    // without dropping its return edge or recursing through a user graph.
    final remaining = nodes.keys.toSet();
    final order = <String>[];
    while (remaining.isNotEmpty) {
      final incoming = {
        for (final e in edges)
          if (remaining.contains(e.$1)) e.$2,
      };
      final ready = remaining.difference(incoming);
      if (ready.isEmpty) ready.add(remaining.first);
      order.addAll(ready);
      remaining.removeAll(ready);
    }
    final focus = view.read('node');
    Set<String> trace(bool forward) {
      final visited = <String>{?focus};
      final stack = visited.toList();
      while (stack.isNotEmpty) {
        final id = stack.removeLast();
        for (final (a, b, _) in edges) {
          final next = forward ? b : a;
          if (id == (forward ? a : b) && visited.add(next)) stack.add(next);
        }
      }
      return visited;
    }

    final active = {...trace(true), ...trace(false)};
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final labels = theme.textTheme.labelMedium!;
    final branched =
        edges.length != order.length - 1 ||
        edges.any((e) => order.indexOf(e.$2) != order.indexOf(e.$1) + 1) ||
        edges.map((e) => e.$1).toSet().length != edges.length;
    Widget node(String id) {
      final selected = active.contains(id);
      final ink = selected ? colors.onPrimaryContainer : colors.onSurface;
      return Material(
        color: selected ? colors.primaryContainer : colors.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: Corners.all(Corners.md),
          side: BorderSide(
            color: selected ? colors.primary : colors.outlineVariant,
          ),
        ),
        child: InkWell(
          onTap: () => view.set('node', focus == id ? '' : id),
          child: Padding(
            padding: const EdgeInsets.all(Space.md),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (branched) ...[
                  Flexible(
                    child: Text(
                      id,
                      style: labels.copyWith(color: ink),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: Space.sm),
                ],
                Flexible(
                  flex: 4,
                  child: DefaultTextStyle.merge(
                    style: TextStyle(color: ink),
                    child: view.markdown(nodes[id]!),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget link(_Edge edge, bool row) {
      final (from, to, caption) = edge;
      final ink = active.contains(from) && active.contains(to)
          ? colors.primary
          : colors.onSurfaceVariant;
      final label = Text(
        caption,
        style: labels.copyWith(color: ink),
        textAlign: TextAlign.center,
      );
      final arrow = Icon(
        row ? Icons.arrow_forward_rounded : Icons.arrow_downward_rounded,
        size: 20,
        color: ink,
      );
      if (row) {
        return SizedBox(
          width: 88,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [if (caption.isNotEmpty) label, arrow],
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            arrow,
            if (caption.isNotEmpty) ...[
              const SizedBox(width: Space.xs),
              Flexible(child: label),
            ],
            if (branched) ...[
              const SizedBox(width: Space.sm),
              Flexible(
                child: Text(
                  to,
                  style: labels.copyWith(
                    color: ink,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    // Place labels and arrows in their own layout slots. Branches and
    // cycles name the destination rather than drawing through other nodes.
    return LayoutBuilder(
      builder: (_, bounds) {
        final row =
            !branched &&
            preferRow &&
            bounds.maxWidth >=
                order.length * MediaQuery.textScalerOf(context).scale(112) +
                    (order.length - 1) * 88;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (row)
              Row(
                children: [
                  for (final id in order) ...[
                    Expanded(child: node(id)),
                    for (final edge in edges.where((e) => e.$1 == id))
                      link(edge, true),
                  ],
                ],
              )
            else
              for (final id in order) ...[
                node(id),
                for (final edge in edges.where((e) => e.$1 == id))
                  link(edge, false),
                if (branched) const SizedBox(height: Space.xs),
              ],
            for (final line in plain) view.markdown(line),
          ],
        );
      },
    );
  }
}
