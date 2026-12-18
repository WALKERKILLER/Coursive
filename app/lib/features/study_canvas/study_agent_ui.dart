import 'canvas_ports.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui';

import 'package:flutter/material.dart' hide DrawerController;

import 'study_document.dart';
import 'study_theme.dart';
import 'study_transform.dart';

double selectionRasterRatio(Size viewport) =>
    math.min(4.0, math.sqrt(12000000 / math.max(1, viewport.width * viewport.height)));

Rect normalizeRegion(Rect r, Rect parent) => Rect.fromLTWH(
  ((r.left - parent.left) / parent.width).clamp(0, 1),
  ((r.top - parent.top) / parent.height).clamp(0, 1),
  (r.width / parent.width).clamp(.000001, 1),
  (r.height / parent.height).clamp(.000001, 1),
);

Rect sourceBounds(StudyCard card) {
  if (card.type != 'pdfdoc') return card.rect;
  final area = Rect.fromLTWH(
    card.rect.left,
    card.rect.top + 36,
    card.rect.width,
    math.max(1, card.rect.height - 72),
  );
  var width = area.width, height = width / card.pageAspect;
  if (height > area.height) {
    height = area.height;
    width = height * card.pageAspect;
  }
  return Rect.fromCenter(center: area.center, width: width, height: height);
}

mixin StudyAgentUI on DrawerBase {
  @override
  Future<void> editKnowledge(StudyCard original) async {
    final card = original.copy();
    final title = TextEditingController(text: card.title);
    final controls = <TextEditingController>[];
    final saved = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('编辑知识卡片'),
        content: SizedBox(
          width: 650,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: title,
                  maxLength: 240,
                  decoration: const InputDecoration(labelText: '标题'),
                ),
                for (final b in card.blocks)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Builder(
                      builder: (_) {
                        final value = b.type == 'table'
                            ? [b.columns, ...b.rows].map((r) => r.join('\t')).join('\n')
                            : b.type == 'list' || b.type == 'steps'
                            ? b.items.join('\n')
                            : b.text;
                        final ctl = TextEditingController(text: value);
                        controls.add(ctl);
                        return Column(
                          children: [
                            TextField(
                              controller: ctl,
                              minLines: 2,
                              maxLines: 9,
                              maxLength: 12000,
                              decoration: InputDecoration(
                                labelText: b.type == 'table'
                                    ? '表格：首行为列名，列用 Tab 分隔'
                                    : b.type == 'list' || b.type == 'steps'
                                    ? '每行一项'
                                    : b.type,
                              ),
                              onChanged: (v) {
                                if (b.type == 'table') {
                                  final rows = v.split('\n').map((s) => s.split('\t')).toList();
                                  b.columns = rows.first;
                                  b.rows = rows.skip(1).toList();
                                } else if (b.type == 'list' || b.type == 'steps') {
                                  b.items = v.split('\n');
                                } else {
                                  b.text = v;
                                }
                              },
                            ),
                            if (b.type == 'exercise') ...[
                              TextFormField(
                                initialValue: b.hint,
                                decoration: const InputDecoration(labelText: '提示'),
                                onChanged: (v) => b.hint = v,
                              ),
                              TextFormField(
                                initialValue: b.answer,
                                minLines: 2,
                                maxLines: 5,
                                decoration: const InputDecoration(labelText: '答案与解析'),
                                onChanged: (v) => b.answer = v,
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('保存')),
        ],
      ),
    );
    Future.delayed(const Duration(milliseconds: 400), () {
      title.dispose();
      for (final ctl in controls) {
        ctl.dispose();
      }
    });
    if (!mounted || saved != true) return;
    final d = document!;
    if (!d.editable(original.layer)) {
      toast('该图层不可编辑');
      return;
    }
    if (card.blocks.any(
      (b) =>
          b.type == 'table' &&
          (b.columns.isEmpty || b.columns.length > 8 || b.rows.any((r) => r.length != b.columns.length)),
    )) {
      toast('表格各行的列数须相同');
      return;
    }
    d.checkpoint();
    original
      ..title = title.text
      ..blocks = card.blocks;
    d.changed();
  }

  Future<void> _editConnection(StudyConnection link, Offset globalPoint) async {
    final d = document!;
    bool editable() =>
        d.connections.contains(link) &&
        [link.from, link.to].every((id) => d.cards.any((c) => c.id == id && d.editable(c.layer)));
    if (!editable()) return;
    final overlay = Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
    final point = overlay.globalToLocal(globalPoint);
    final previous = link.label;

    final label = await showMenu<String>(
      context: context,
      position: RelativeRect.fromSize(Rect.fromLTWH(point.dx, point.dy, 0, 0), overlay.size),
      requestFocus: true,
      items: [_ConnectionEditor(previous)],
    );
    if (!mounted) return;

    if (document != d || !editable() || link.label != previous || label == null || label == previous) {
      return;
    }
    d.checkpoint();
    link.label = label;
    link.showLabel = label.isNotEmpty;
    d.changed();
  }

  @override
  Future<void> connectionSettings() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, refresh) => SizedBox(
          height: 420,
          child: Column(
            children: [
              const ListTile(title: Text('知识关联'), subtitle: Text('关系随对象移动；更改与删除都可撤销。')),
              Expanded(
                child: ListView.builder(
                  itemCount: document!.connections.length,
                  itemBuilder: (c, i) {
                    final link = document!.connections[i];
                    final a = document!.cards.where((v) => v.id == link.from).firstOrNull,
                        b = document!.cards.where((v) => v.id == link.to).firstOrNull;
                    final editable =
                        a != null && b != null && document!.editable(a.layer) && document!.editable(b.layer);
                    return Builder(
                      builder: (rowContext) => ListTile(
                        title: Text('${a?.title ?? link.from} → ${b?.title ?? link.to}'),
                        subtitle: link.label.isEmpty ? null : Text(link.label),
                        onTap: editable
                            ? () async {
                                final row = rowContext.findRenderObject() as RenderBox;
                                await _editConnection(link, row.localToGlobal(row.size.center(Offset.zero)));
                                if (c.mounted) refresh(() {});
                              }
                            : null,
                        trailing: IconButton(
                          tooltip: '移除关联',
                          onPressed: editable
                              ? () {
                                  document!.checkpoint();
                                  document!.connections.remove(link);
                                  document!.changed();
                                  refresh(() {});
                                }
                              : null,
                          icon: const Icon(Icons.link_off),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConnectionEditor extends PopupMenuEntry<String> {
  const _ConnectionEditor(this.label);
  final String label;
  @override
  double get height => 64;
  @override
  bool represents(String? value) => false;
  @override
  State<_ConnectionEditor> createState() => _ConnectionEditorState();
}

class _ConnectionEditorState extends State<_ConnectionEditor> {
  late String label = widget.label;
  void save() => Navigator.of(context).pop(label.trim());
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: SizedBox(
      width: 260,
      child: Row(
        children: [
          Expanded(
            child: TextFormField(
              autofocus: true,
              initialValue: widget.label,
              maxLength: 240,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(labelText: l10n.studyConnectionLabel, counterText: ''),
              onChanged: (value) => label = value,
              onFieldSubmitted: (_) => save(),
            ),
          ),
          IconButton(onPressed: save, tooltip: l10n.commonSave, icon: const Icon(Icons.check)),
        ],
      ),
    ),
  );
}

class CanvasConnectionSurface extends StatefulWidget {
  const CanvasConnectionSurface({super.key, required this.painter, required this.hoverEnabled});
  final CanvasConnectionPainter painter;
  final bool hoverEnabled;

  @override
  State<CanvasConnectionSurface> createState() => _ConnectionSurfaceState();
}

class _ConnectionSurfaceState extends State<CanvasConnectionSurface> with SingleTickerProviderStateMixin {
  late final progress = AnimationController(vsync: this, duration: Motion.short2);
  final starts = <String, double>{};
  String? target;

  double amount(String id) =>
      ui.lerpDouble(starts[id] ?? 0, id == target ? 1 : 0, Motion.emphasized.transform(progress.value))!;

  void hover(String? next) {
    if (next == target) return;
    for (final id in starts.keys.toList()) {
      final value = amount(id);
      if (value == 0) {
        starts.remove(id);
      } else {
        starts[id] = value;
      }
    }
    target = next;
    if (next != null) starts.putIfAbsent(next, () => 0);
    if (MediaQuery.disableAnimationsOf(context)) {
      progress.value = 1;
    } else {
      progress.forward(from: 0);
    }
  }

  @override
  void didUpdateWidget(CanvasConnectionSurface old) {
    super.didUpdateWidget(old);
    if (!widget.hoverEnabled ||
        old.painter.stage != widget.painter.stage ||
        old.painter.document != widget.painter.document ||
        widget.painter.editingId != old.painter.editingId) {
      starts.clear();
      target = null;
      progress.stop();
    }
  }

  @override
  void dispose() {
    progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = widget.painter;
    return MouseRegion(
      opaque: false,
      onExit: (_) => hover(null),
      onHover: (e) {
        if (!widget.hoverEnabled || e.kind != PointerDeviceKind.mouse || e.buttons != 0) {
          return;
        }
        final point = e.localPosition + base.stage.topLeft;
        final radius = 9 / base.document.zoom;
        String? hit;
        final hitBox = Rect.fromCircle(center: point, radius: radius);
        for (final edge in base.document.connectionsIn(hitBox)) {
          final route = base.visibleRoutes[edge.id];
          if (route == null || !route.bounds.inflate(radius).contains(point)) continue;
          if (_pathHit(route.path, point, radius) != null) {
            hit = route.link.id;
          }
        }
        hover(hit);
      },
      child: IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(child: CustomPaint(painter: base)),
            RepaintBoundary(
              child: CustomPaint(
                key: const ValueKey('study-connection-hover'),
                painter: _HoverStrokePainter(this, base),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HoverStrokePainter extends CustomPainter {
  _HoverStrokePainter(this.motion, this.base) : super(repaint: motion.progress);
  final _ConnectionSurfaceState motion;
  final CanvasConnectionPainter base;

  @override
  void paint(Canvas canvas, Size size) {
    if (motion.starts.isEmpty) return;
    canvas.save();
    canvas.translate(-base.stage.left, -base.stage.top);
    for (final rect in base.labelRects) {
      canvas.clipRect(rect, clipOp: ui.ClipOp.difference);
    }
    for (final id in motion.starts.keys) {
      final t = motion.amount(id);
      final route = base.visibleRoutes[id];
      if (t <= 0 || route == null || id == base.editingId) continue;
      final color = route.link.color == 0 ? base.chrome.accent : Color(route.link.color);
      canvas.drawPath(
        route.path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = (1.8 + 1.5 * t) / base.document.zoom
          ..color = color.withValues(alpha: .85 * t),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HoverStrokePainter old) => old.base != base;
}

class CanvasConnectionPainter extends CustomPainter {
  CanvasConnectionPainter(
    this.document,
    this.stage,
    Listenable? repaint,
    this.chrome,
    this.editingId,
    this.editingLabel,
    this.draggingId, {
    this.excluded,
    this.moving,
  }) : super(repaint: repaint);
  final StudyTransformSession? excluded;
  final StudyTransformSession? moving;
  final StudyDocument document;
  final Rect stage;
  final StudyChrome chrome;
  final String? editingId;
  final bool editingLabel;
  final String? draggingId;
  final visibleRoutes = <String, ({StudyConnection link, Path path, Rect bounds})>{};
  final labelRects = <Rect>[];

  @override
  void paint(Canvas canvas, Size size) {
    final d = document;
    final endpoints = CanvasConnectionEndpoints(d, moving);
    canvas.save();
    canvas.translate(-stage.left, -stage.top);
    final viewport = stage;
    final dash = Paint()
      ..color = chrome.accent.withValues(alpha: .58)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 / d.zoom;
    final children = moving == null
        ? d.derivedCards.where((c) => excluded?.derived.contains(c.id) != true)
        : d.cardsById(moving!.derived);
    for (final child in children) {
      final b = endpoints.bounds(child.id);
      if (b == null) continue;
      for (final anchor in child.sources) {
        final a = anchor.kind == 'ink'
            ? (d.linkedInkBounds(anchor.strokeIds, region: anchor.inkRegion, project: moving?.inkBounds) ??
                  anchor.region)
            : endpoints.bounds(anchor.objectId);
        if (a == null || !a.expandToInclude(b).overlaps(viewport)) continue;
        final start = _edgeTowards(a, b.center), end = _edgeTowards(b, a.center);
        final mid = (start.dx + end.dx) / 2;
        final curve = Path()
          ..moveTo(start.dx, start.dy)
          ..cubicTo(mid, start.dy, mid, end.dy, end.dx, end.dy);
        // Bound path subdivision even if the two cards are kilometres apart.
        canvas.save();
        canvas.clipRect(viewport);
        for (final m in curve.computeMetrics()) {
          final step = math.max(10 / d.zoom, m.length / 512);
          for (double t = 0; t < m.length; t += step) {
            canvas.drawPath(m.extractPath(t, t + step / 2), dash);
          }
        }
        canvas.restore();
      }
    }
    visibleRoutes.clear();
    labelRects.clear();
    final links = moving != null
        ? moving!.links
        : d.connectionsIn(viewport).where((e) => excluded?.edgeIds.contains(e.id) != true);
    for (final curve in connectionPaths(d, endpoints, viewport, links: links)) {
      if (curve.link.id == draggingId) continue;
      visibleRoutes[curve.link.id] = (link: curve.link, path: curve.path, bounds: curve.path.getBounds());
      final selected = curve.link.id == editingId;
      final color = curve.link.color == 0 ? chrome.accent : Color(curve.link.color);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      if (selected) {
        canvas.drawPath(
          curve.path,
          paint
            ..color = color.withValues(alpha: .15)
            ..strokeWidth = 10 / d.zoom,
        );
      }
      canvas.drawPath(
        curve.path,
        paint
          ..color = color.withValues(alpha: selected ? 1 : .74)
          ..strokeWidth = (selected ? 3.5 : 1.8) / d.zoom,
      );
      final metric = curve.path.computeMetrics().firstOrNull;
      if (metric == null) continue;
      drawConnectionArrows(canvas, metric, curve.link.direction, color, d.zoom);
      if (!(selected && editingLabel) && curve.link.showLabel && curve.link.label.isNotEmpty) {
        final center = metric.getTangentForOffset(metric.length / 2)?.position;
        if (center == null) continue;
        final text = TextPainter(
          text: TextSpan(
            text: curve.link.label,
            style: TextStyle(fontSize: 13, color: chrome.ink),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: 220);
        canvas.save();
        canvas.translate(center.dx, center.dy);
        canvas.scale(1 / d.zoom);
        final rect = Rect.fromCenter(center: Offset.zero, width: text.width + 12, height: text.height + 4);
        labelRects.add(
          Rect.fromCenter(center: center, width: rect.width / d.zoom, height: rect.height / d.zoom),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(4)),
          Paint()..color = chrome.paper,
        );
        text.paint(canvas, Offset(-text.width / 2, -text.height / 2));
        canvas.restore();
        text.dispose();
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(CanvasConnectionPainter old) => true;
  @override
  bool shouldRebuildSemantics(CanvasConnectionPainter oldDelegate) => false;
}

Offset _edgeTowards(Rect r, Offset toward) {
  final delta = toward - r.center;
  final scale = math.min(
    delta.dx.abs() < .001 ? double.infinity : r.width / 2 / delta.dx.abs(),
    delta.dy.abs() < .001 ? double.infinity : r.height / 2 / delta.dy.abs(),
  );
  return scale.isFinite ? r.center + delta * scale : r.center;
}

class CanvasConnectionEndpoints {
  CanvasConnectionEndpoints(this.document, [this.moving]);
  final StudyTransformSession? moving;
  final StudyDocument document;
  StudyCard? card(String id) {
    final c = document.cardById(id);
    if (c == null || !c.onCanvas || !document.visible(c.layer)) return null;
    return moving?.cardIds.contains(id) == true ? moving!.projectedCard(c) : c;
  }

  Rect? bounds(String id) => card(id)?.visualBounds ?? document.pluginById(id)?.rect;
}

Iterable<({StudyConnection link, Path path, Offset end})> connectionPaths(
  StudyDocument d,
  CanvasConnectionEndpoints endpoints,
  Rect viewport, {
  Iterable<StudyConnection>? links,
}) sync* {
  for (final link in links ?? d.connectionsIn(viewport)) {
    final a = endpoints.bounds(link.from), b = endpoints.bounds(link.to);
    if (a == null || b == null) continue;
    final from = endpoints.card(link.from), to = endpoints.card(link.to);
    final start = from != null && link.fromEdge != null
        ? StudyCardTransform(from).edgeCenter(link.fromEdge!)
        : _edgeTowards(a, b.center);
    final end = to != null && link.toEdge != null
        ? StudyCardTransform(to).edgeCenter(link.toEdge!)
        : _edgeTowards(b, a.center);
    final fixed = link.fromEdge != null && link.toEdge != null;
    final bounds = fixed
        ? Rect.fromPoints(start, end).inflate(120 / d.zoom)
        : Rect.fromPoints(a.center, b.center).inflate(60);
    if (!bounds.overlaps(viewport)) continue;
    final midX = (start.dx + end.dx) / 2;
    final path = fixed
        ? cardLinkPath(start, end, from?.rect.center, to?.rect.center, d.zoom)
        : (Path()
            ..moveTo(start.dx, start.dy)
            ..cubicTo(midX, start.dy, midX, end.dy, end.dx, end.dy));
    yield (link: link, path: path, end: end);
  }
}

({StudyConnection link, bool fromEnd, Offset fixedPoint})? connectionAt(StudyDocument d, Offset point) {
  final radius = 10 / d.zoom;
  final area = Rect.fromCircle(center: point, radius: radius);
  ({StudyConnection link, bool fromEnd, Offset fixedPoint})? hit;
  double nearest = double.infinity;
  for (final curve in connectionPaths(d, CanvasConnectionEndpoints(d), area)) {
    if (!curve.path.getBounds().inflate(radius).contains(point)) continue;
    final position = _pathHit(curve.path, point, radius);
    if (position == null || position.distanceSquared > nearest) continue;
    nearest = position.distanceSquared;
    final metric = position.metric;
    final fromEnd = position.offset < metric.length / 2;
    hit = (
      link: curve.link,
      fromEnd: fromEnd,
      fixedPoint: metric.getTangentForOffset(fromEnd ? metric.length : 0)!.position,
    );
  }
  return hit;
}

({ui.PathMetric metric, double offset, double distanceSquared})? _pathHit(
  Path path,
  Offset point,
  double radius,
) {
  final metric = path.computeMetrics().firstOrNull;
  if (metric == null || metric.length == 0) return null;
  double? closest;
  double distanceSquared = radius * radius;
  double offset = 0;
  var start = metric.getTangentForOffset(0)!.position;
  while (offset < metric.length) {
    // A distant section cannot enter the hit radius before this arc step.
    final step = math.max(radius / 2, (start - point).distance - radius);
    final next = math.min(metric.length, offset + step);
    final end = metric.getTangentForOffset(next)!.position;
    final segment = end - start;
    final towards = point - start;
    final fraction = segment == Offset.zero
        ? 0.0
        : ((towards.dx * segment.dx + towards.dy * segment.dy) / segment.distanceSquared).clamp(0.0, 1.0);
    final distance = (start + segment * fraction - point).distanceSquared;
    if (distance <= distanceSquared) {
      distanceSquared = distance;
      closest = offset + (next - offset) * fraction;
    }
    offset = next;
    start = end;
  }
  return closest == null ? null : (metric: metric, offset: closest, distanceSquared: distanceSquared);
}

void drawConnectionArrows(Canvas canvas, ui.PathMetric metric, String direction, Color color, double zoom) {
  void arrow(double at, double sign) {
    final t = metric.getTangentForOffset(at);
    if (t == null) return;
    final back = t.vector * (sign * 9 / zoom);
    final base = t.position - back;
    final side = Offset(-back.dy, back.dx) * .48;
    canvas.drawPath(
      Path()
        ..moveTo(t.position.dx, t.position.dy)
        ..lineTo(base.dx + side.dx, base.dy + side.dy)
        ..lineTo(base.dx - side.dx, base.dy - side.dy)
        ..close(),
      Paint()..color = color,
    );
  }

  if (direction != 'none') arrow(metric.length, 1);
  if (direction == 'both') arrow(0, -1);
}

Path cardLinkPath(Offset start, Offset end, Offset? from, Offset? to, double zoom) {
  final reach = ((end - start).distance * .4).clamp(18 / zoom, 120 / zoom);
  Offset control(Offset point, Offset? center) {
    if (center == null) return point;
    final outward = point - center;
    return point + outward * (reach / math.max(.001, outward.distance));
  }

  final a = control(start, from), b = control(end, to);
  return Path()
    ..moveTo(start.dx, start.dy)
    ..cubicTo(a.dx, a.dy, b.dx, b.dy, end.dx, end.dy);
}
