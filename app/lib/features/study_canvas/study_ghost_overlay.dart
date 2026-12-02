import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import 'study_document.dart';

typedef ReviewGhost = Future<bool> Function(
  String draft,
  String? operation,
  bool accept,
);
typedef GhostPen = void Function(Map draft, Map op, PointerDownEvent event);

Rect? ghostRect(Map op, StudyDocument doc) {
  final raw = op['card'];
  final fork = op['fork'];
  if (op['op'] == 'fork_card' && fork is Map) {
    return Rect.fromLTWH(
      (fork['x'] as num).toDouble(),
      (fork['y'] as num).toDouble(),
      320,
      200,
    );
  }
  if (raw is! Map) return null;
  final existing = doc.cards.where((c) => c.id == raw['id']).firstOrNull;
  if (op['op'] == 'update') return existing?.rect;
  double field(String key, double fallback) =>
      (raw[key] as num?)?.toDouble() ?? fallback;
  return Rect.fromLTWH(
    field('x', 0),
    field('y', 0),
    math.max(24, field('w', existing?.rect.width ?? 320)),
    math.max(24, field('h', existing?.rect.height ?? 200)),
  );
}

class GhostDraftOverlay extends StatelessWidget {
  const GhostDraftOverlay({
    super.key,
    required this.drafts,
    required this.document,
    required this.camera,
    required this.review,
    required this.evidence,
    required this.hoverEvidence,
    required this.focus,
    required this.pen,
    required this.history,
    required this.hasHistory,
  });
  final List<Map> drafts;
  final StudyDocument document;
  final Listenable camera;
  final ReviewGhost review;
  final ValueChanged<Map> evidence;
  final void Function(Map, bool) hoverEvidence;
  final ValueChanged<Rect> focus;
  final GhostPen pen;
  final VoidCallback history;
  final bool hasHistory;

  @override
  Widget build(BuildContext context) {
    if (drafts.isEmpty && !hasHistory) return const SizedBox.shrink();
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) => ListenableBuilder(
          listenable: camera,
          builder: (context, _) {
            final world = document;
            final screen = Offset.zero & constraints.biggest;
            Rect project(Rect r) => Rect.fromLTWH(
              world.camera.dx + r.left * world.zoom,
              world.camera.dy + r.top * world.zoom,
              r.width * world.zoom,
              r.height * world.zoom,
            );
            final nodes = <Widget>[], lines = <({Offset from, Offset to})>[];
            final centers = {
              for (final c in world.cards) c.id: project(c.rect).center,
            };
            final offscreen = <Rect>[];
            for (final draft in drafts) {
              final ops = (draft['operations'] as List).whereType<Map>().where(
                (op) => op['status'] == 'pending',
              );
              for (final op in ops) {
                final rect = ghostRect(op, world);
                if (rect == null) continue;
                final bounds = project(rect), raw = op['card'] as Map? ?? {};
                if (raw['id'] is String) {
                  centers[raw['id'] as String] = bounds.center;
                }
                if (!screen.overlaps(bounds)) {
                  offscreen.add(rect);
                  continue;
                }
                final refs = (draft['evidence'] as List? ?? [])
                    .whereType<Map>()
                    .where(
                      (e) =>
                          (op['evidence_ids'] as List? ?? []).contains(e['id']),
                    );
                final scheme = Theme.of(context).colorScheme;
                nodes.add(
                  Positioned.fromRect(
                    rect: bounds,
                    child: Listener(
                      key: ValueKey('ghost-${op['op_id']}'),
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (e) {
                        if (e.kind == PointerDeviceKind.stylus &&
                            (op['op'] == 'add' ||
                                op['op'] == 'add_widget' ||
                                op['op'] == 'fork_card')) {
                          pen(draft, op, e);
                        }
                      },
                      child: CustomPaint(
                        foregroundPainter: _GhostBorder(scheme.primary),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer.withValues(
                              alpha: .62,
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: ClipRect(
                            child: SingleChildScrollView(
                              physics: const NeverScrollableScrollPhysics(),
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '${raw['title'] ?? draft['title']}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: l10n.ghostAccept,
                                          onPressed: () => review(
                                            draft['draft_id'],
                                            op['op_id'],
                                            true,
                                          ),
                                          icon: const Icon(Icons.check),
                                        ),
                                        IconButton(
                                          tooltip: l10n.ghostReject,
                                          onPressed: () => review(
                                            draft['draft_id'],
                                            op['op_id'],
                                            false,
                                          ),
                                          icon: const Icon(Icons.close),
                                        ),
                                      ],
                                    ),
                                    if (raw['text'] is String)
                                      Text(
                                        raw['text'],
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    Wrap(
                                      children: [
                                        for (final e in refs)
                                          MouseRegion(
                                            onEnter: (_) =>
                                                hoverEvidence(e, true),
                                            onExit: (_) =>
                                                hoverEvidence(e, false),
                                            child: ActionChip(
                                              label: Text(
                                                '${e['label'] ?? e['id']}',
                                              ),
                                              onPressed: () => evidence(e),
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
                      ),
                    ),
                  ),
                );
              }
              for (final op in ops) {
                final edge = op['connection'];
                if (edge is! Map) continue;
                final from = centers[edge['from']], to = centers[edge['to']];
                if (from != null && to != null) lines.add((from: from, to: to));
              }
            }
            return Stack(
              children: [
                if (lines.isNotEmpty)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _GhostLines(
                          lines,
                          Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                  ),
                ...nodes,
                if (drafts.isNotEmpty)
                  Positioned(
                    top: 60,
                    left: 12,
                    right: 12,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Material(
                        elevation: 3,
                        borderRadius: BorderRadius.circular(12),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                child: Text(
                                  '${drafts.first['author']['label']} · ${drafts.first['title']}',
                                ),
                              ),
                              TextButton(
                                onPressed: () => review(
                                  drafts.first['draft_id'],
                                  null,
                                  true,
                                ),
                                child: Text(l10n.ghostAcceptAll),
                              ),
                              TextButton(
                                onPressed: () => review(
                                  drafts.first['draft_id'],
                                  null,
                                  false,
                                ),
                                child: Text(l10n.ghostRejectAll),
                              ),
                              IconButton(
                                tooltip: l10n.ghostHistory,
                                onPressed: history,
                                icon: const Icon(Icons.history),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                if (drafts.isEmpty && hasHistory)
                  Positioned(
                    right: 12,
                    top: 60,
                    child: IconButton.filledTonal(
                      tooltip: l10n.ghostHistory,
                      onPressed: history,
                      icon: const Icon(Icons.history),
                    ),
                  ),
                if (offscreen.isNotEmpty)
                  Positioned(
                    right: 12,
                    bottom: 76,
                    child: ActionChip(
                      label: Text(l10n.ghostOffscreen(offscreen.length)),
                      onPressed: () => focus(offscreen.first),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

void _dashed(Canvas canvas, Path path, Paint paint) {
  for (final PathMetric metric in path.computeMetrics()) {
    for (var i = 0.0; i < metric.length; i += 12) {
      canvas.drawPath(
        metric.extractPath(i, math.min(metric.length, i + 7)),
        paint,
      );
    }
  }
}

class _GhostBorder extends CustomPainter {
  _GhostBorder(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) => _dashed(
    canvas,
    Path()..addRRect(
      RRect.fromRectAndRadius(
        (Offset.zero & size).deflate(1),
        const Radius.circular(8),
      ),
    ),
    Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5,
  );
  @override
  bool shouldRepaint(_GhostBorder old) => old.color != color;
}

class _GhostLines extends CustomPainter {
  _GhostLines(this.lines, this.color);
  final List<({Offset from, Offset to})> lines;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..color = color
      ..strokeWidth = 2;
    for (final line in lines) {
      _dashed(
        canvas,
        Path()
          ..moveTo(line.from.dx, line.from.dy)
          ..lineTo(line.to.dx, line.to.dy),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_GhostLines old) => true;
}
