import 'dart:math' as math;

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
    final horizontal = view.block.value('dir').toUpperCase() == 'LR';
    final nodes = <String, String>{};
    final edges = <_Edge>[];
    final plain = <String>[];
    for (final line in view.block.items) {
      final m = fabricEdge.firstMatch(line);
      if (m == null) {
        plain.add(line);
        continue;
      }
      nodes[m[1]!] = m[2] ?? nodes[m[1]] ?? m[1]!;
      nodes[m[3]!] = m[4] ?? nodes[m[3]] ?? m[3]!;
      edges.add((m[1]!, m[3]!, m[5] ?? ''));
    }
    if (nodes.isEmpty) return Text(view.block.body);
    // Layer the acyclic portion. Break a cycle at its first remaining node
    // without dropping its return edge or recursing through a user graph.
    final remaining = nodes.keys.toSet();
    final positions = <String, Rect>{};
    var layer = 0;
    while (remaining.isNotEmpty) {
      final incoming = {
        for (final e in edges)
          if (remaining.contains(e.$1)) e.$2,
      };
      final ready = remaining.difference(incoming);
      if (ready.isEmpty) ready.add(remaining.first);
      for (final (i, id) in ready.indexed) {
        final x = horizontal ? layer * 232.0 : i * 164.0;
        final y = horizontal ? i * 100.0 : layer * 136.0;
        positions[id] = Rect.fromLTWH(x, y, 148, 80);
      }
      remaining.removeAll(ready);
      layer++;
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
    final bounds = positions.values.reduce((a, b) => a.expandToInclude(b));
    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: CustomPaint(
            painter: _Edges(
              edges,
              positions,
              horizontal,
              active,
              colors,
              Theme.of(context).textTheme.labelMedium!,
            ),
            child: SizedBox(
              width: bounds.width,
              height: bounds.height,
              child: Stack(
                children: [
                  for (final id in nodes.keys)
                    Positioned.fromRect(
                      rect: positions[id]!,
                      child: Material(
                        borderRadius: Corners.all(Corners.md),
                        color: active.contains(id)
                            ? colors.primaryContainer
                            : colors.surface,
                        child: InkWell(
                          onTap: () => view.set('node', focus == id ? '' : id),
                          child: Center(
                            child: SingleChildScrollView(
                              primary: false,
                              padding: const EdgeInsets.all(Space.sm),
                              child: view.markdown(nodes[id]!),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        for (final line in plain) view.markdown(line),
      ],
    );
  }
}

class _Edges extends CustomPainter {
  _Edges(
    this.edges,
    this.nodes,
    this.horizontal,
    this.active,
    this.colors,
    this.labelStyle,
  );
  final TextStyle labelStyle;
  final List<_Edge> edges;
  final Map<String, Rect> nodes;
  final bool horizontal;
  final Set<String> active;
  final ColorScheme colors;
  @override
  void paint(Canvas canvas, Size size) {
    for (final (from, to, label) in edges) {
      final a = nodes[from]!, b = nodes[to]!;
      final reverse = horizontal ? b.left <= a.left : b.top <= a.top;
      final start = horizontal
          ? (reverse ? a.centerLeft : a.centerRight)
          : (reverse ? a.topCenter : a.bottomCenter);
      final end = horizontal
          ? (reverse ? b.centerRight : b.centerLeft)
          : (reverse ? b.bottomCenter : b.topCenter);
      final color = active.contains(from) && active.contains(to)
          ? colors.primary
          : colors.outline;
      final paint = Paint()
        ..strokeWidth = 2
        ..color = color;
      canvas.drawLine(start, end, paint);
      final theta = (start - end).direction;
      for (final angle in [-math.pi / 6, math.pi / 6]) {
        canvas.drawLine(
          end,
          end + Offset.fromDirection(theta + angle, Space.sm),
          paint,
        );
      }
      if (label.isNotEmpty) {
        final text = TextPainter(
          text: TextSpan(
            text: label,
            style: labelStyle.copyWith(
              color: colors.onSurface,
              backgroundColor: colors.surfaceContainerHigh,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 2,
          ellipsis: '…',
        )..layout(maxWidth: horizontal ? 74 : 120);
        text.paint(canvas, (start + end) / 2 - text.size.center(Offset.zero));
        text.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(_Edges old) => true;
}
