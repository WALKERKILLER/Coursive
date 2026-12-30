import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../model/study_document.dart';
import '../model/study_geometry.dart';
import '../model/study_transform.dart';

enum DragOperation { move, copy }

typedef SnapGuide = ({double delta, Offset from, Offset to});

enum _Axis { horizontal, vertical }

/// One lock per axis, measured from raw contact displacement since down.
/// Candidates come from the current document index, never from preview geometry.
class CanvasSnap {
  CanvasSnap(this.frame, {this.operation = DragOperation.move});
  final DragOperation operation;
  final Rect frame;
  _Axis? _axis;
  final speed = SnapSpeed();
  final marks = <Measure>[];
  SnapGuide? _x, _y;
  Iterable<SnapGuide> get guides sync* {
    if (_x case final x?) yield x;
    if (_y case final y?) yield y;
  }

  Offset update(
    Offset raw,
    double zoom,
    Iterable<Rect> Function(Rect area) neighbors, {
    required bool shift,
    bool enabled = true,
  }) {
    if (!shift) _axis = null;
    if (shift && raw.distanceSquared > 0) {
      _axis ??= raw.dx.abs() >= raw.dy.abs() ? _Axis.horizontal : _Axis.vertical;
    }
    final dx = _axis == _Axis.vertical ? 0.0 : raw.dx;
    final dy = _axis == _Axis.horizontal ? 0.0 : raw.dy;
    marks.clear();
    if (!enabled) {
      _x = _y = null;
      return Offset(dx, dy);
    }
    final next = frame.shift(Offset(dx, dy));
    final targets = neighbors(next.inflate(240 / zoom)).toList(growable: false);
    _x = dx == 0 ? null : _snap(dx, zoom, next, targets, neighbors, true, _x);
    _y = dy == 0 ? null : _snap(dy, zoom, next, targets, neighbors, false, _y);
    final result = Offset(_x?.delta ?? dx, _y?.delta ?? dy);
    for (final guide in guides) {
      marks.add((from: guide.from, to: guide.to, length: null));
    }
    if (_x != null || _y != null) {
      final placed = frame.shift(result);
      for (final axis in [true, false]) {
        if ((axis ? _x : _y) == null) continue;
        final match = targets
            .where((r) => (axis ? (r.width - frame.width) : (r.height - frame.height)).abs() * zoom < .01)
            .fold<Rect?>(
              null,
              (a, b) =>
                  a == null || (b.center - placed.center).distanceSquared < (a.center - placed.center).distanceSquared
                  ? b
                  : a,
            );
        if (match == null) continue;
        for (final r in [placed, match]) {
          marks.add((from: axis ? r.bottomLeft : r.topRight, to: r.bottomRight, length: axis ? r.width : r.height));
        }
      }
    }
    return result;
  }

  SnapGuide? _snap(
    double raw,
    double zoom,
    Rect moved,
    List<Rect> targets,
    Neighbors neighbors,
    bool x,
    SnapGuide? lock,
  ) {
    double start(Rect r) => x ? r.left : r.top;
    double end(Rect r) => x ? r.right : r.bottom;
    double center(Rect r) => (start(r) + end(r)) / 2;
    double crossStart(Rect r) => x ? r.top : r.left;
    double crossEnd(Rect r) => x ? r.bottom : r.right;
    Offset point(double a, double b) => x ? Offset(a, b) : Offset(b, a);
    SnapGuide? best;
    var bestDistance = speed.radius;
    void offer(double adjustment, double line, Rect span) {
      final delta = raw + adjustment;
      final held = lock != null && (delta - lock.delta).abs() * zoom < 1e-6;
      final distance = adjustment.abs() * zoom;
      if (distance > (held ? 10 : bestDistance)) return;
      if (best != null && !held && distance == bestDistance && delta >= best!.delta) {
        return;
      }
      bestDistance = held ? -1 : distance;
      best = (delta: delta, from: point(line, crossStart(span)), to: point(line, crossEnd(span)));
    }

    Rect? before, after;
    for (final r in targets) {
      final span = moved.expandToInclude(r);
      final space = math.max(crossStart(r) - crossEnd(moved), crossStart(moved) - crossEnd(r));
      if (space * zoom > 240) continue;
      offer(start(r) - start(moved), start(r), span);
      offer(end(r) - end(moved), end(r), span);
      offer(center(r) - center(moved), center(r), span);
      offer(end(r) - start(moved), end(r), span);
      offer(start(r) - end(moved), start(r), span);
      if (space > 0) continue;
      if (end(r) < start(moved) && (before == null || end(r) > end(before))) {
        before = r;
      }
      if (start(r) > end(moved) && (after == null || start(r) < start(after))) {
        after = r;
      }
    }
    if (before != null && after != null) {
      final midpoint = (end(before) + start(after)) / 2;
      final shift = midpoint - center(moved);
      final gap = start(moved) + shift - end(before);
      if (gap > 0) {
        offer(shift, midpoint, moved);
        if (best != null && (best!.delta - raw - shift).abs() < 1e-7) {
          final at = (crossStart(moved) + crossEnd(moved)) / 2;
          marks.add((from: point(end(before), at), to: point(start(moved) + shift, at), length: gap));
          marks.add((from: point(end(moved) + shift, at), to: point(start(after), at), length: gap));
        }
      }
    }
    // At either end of a row, repeat the previous gap. Probe just the
    // expected far edge, so even a very wide intervening card needs only
    // one narrow index lookup rather than expanding the whole neighborhood.
    if ((before == null) != (after == null) && bestDistance >= 0) {
      final append = before != null;
      final neighbor = before ?? after!;
      final lo = math.max(crossStart(moved), crossStart(neighbor));
      final hi = math.min(crossEnd(moved), crossEnd(neighbor));
      final gap = append ? start(moved) - end(neighbor) : start(neighbor) - end(moved);
      if (hi > lo && gap * zoom <= 240) {
        final edge = append ? start(neighbor) - gap : end(neighbor) + gap;
        final strip = Rect.fromPoints(point(edge - 10.01 / zoom, lo), point(edge + 10.01 / zoom, hi));
        double? repeat;
        for (final other in neighbors(strip)) {
          if (!other.overlaps(strip)) continue;
          final target = append ? start(neighbor) - end(other) : start(other) - end(neighbor);
          if (target <= 0) continue;
          final shift = append ? target - gap : gap - target;
          offer(shift, (append ? start(moved) : end(moved)) + shift, moved);
          if (best != null && (best!.delta - raw - shift).abs() < 1e-7) {
            repeat = target;
          }
        }
        if (repeat != null) {
          final at = (lo + hi) / 2;
          for (final a in [start(neighbor) - repeat, end(neighbor)]) {
            marks.add((from: point(a, at), to: point(a + repeat, at), length: repeat));
          }
        }
      }
    }
    return best;
  }
}

typedef Port = ({StudyCard card, StudyCardEdge edge});

/// A port stays attached between its acquisition and release radii. A drop
/// uses the same target resolver as pointer feedback.
class PortSnap {
  (String, StudyCardEdge)? _locked;
  Port? nearby;

  Port? resolve(StudyDocument d, StudyCard source, StudyCardEdge from, Offset point) {
    Offset port(StudyCard c, StudyCardEdge edge) => StudyCardTransform(c).edgeCenter(edge);
    final previous = _locked;
    _locked = null;
    nearby = null;
    if (source.containsWorld(point)) return null;
    bool eligible(StudyCard c) => c.id != source.id && c.onCanvas && d.editable(c.layer);
    Port take(StudyCard c, StudyCardEdge edge) {
      _locked = (c.id, edge);
      return nearby = (card: c, edge: edge);
    }

    if (previous != null) {
      final c = d.cardById(previous.$1);
      if (c != null && eligible(c) && (port(c, previous.$2) - point).distance * d.zoom <= 30) {
        return take(c, previous.$2);
      }
    }
    final sourcePoint = port(source, from);
    final area = Rect.fromCircle(center: point, radius: 46 / d.zoom);
    Port? best, inside;
    var bestScore = double.infinity, nearest = double.infinity;
    // cardsIn is in paint order, so a tie goes to the topmost card.
    for (final c in d.cardsIn(area)) {
      if (!eligible(c)) continue;
      final transform = StudyCardTransform(c);
      if (c.containsWorld(point)) {
        inside = (card: c, edge: transform.nearestEdge(sourcePoint));
      }
      for (final edge in StudyCardEdge.values) {
        final at = transform.edgeCenter(edge);
        final distance = (at - point).distance * d.zoom;
        if (distance <= 46 && distance <= nearest) {
          nearby = (card: c, edge: edge);
          nearest = distance;
        }
        if (distance > 22) continue;
        final normal = at - c.rect.center, toward = sourcePoint - at;
        final facing =
            (normal.dx * toward.dx + normal.dy * toward.dy) / math.max(.001, normal.distance * toward.distance);
        final score = distance + 2.5 * (1 - facing);
        if (score <= bestScore) {
          best = (card: c, edge: edge);
          bestScore = score;
        }
      }
    }
    final chosen = best ?? inside;
    if (chosen != null) return take(chosen.card, chosen.edge);
    return null;
  }
}

class LinkPress {
  LinkPress(this.pointer, this.down, this.document, this.card, this.edge, {this.reconnect, this.body, this.slop = 6});
  final int pointer;
  final Offset down;
  final StudyDocument document;
  // A locked endpoint permits tapping the line but never reconnecting it.
  final StudyCard? card;
  final StudyCardEdge edge;
  final double slop;
  final ({StudyConnection link, bool fromEnd})? reconnect;
  final StudyConnection? body;
  final _ports = PortSnap();
  Port? get nearby => _ports.nearby;

  Port? resolve(Offset screen) =>
      card == null ? null : _ports.resolve(document, card!, edge, (screen - document.camera) / document.zoom);
}

class LinkTip extends ValueNotifier<(Offset, Port?)?> {
  LinkTip() : super(null);
  void update(Offset position, Port? target) {
    final next = (position, target);
    // Autopan changes the projection under a stationary tip.
    if (value == next) {
      notifyListeners();
    } else {
      value = next;
    }
  }
}

/// Only the transition into/out of reconnection invalidates static routes.
/// The tip layer consumes every raw position, even between rendered frames.
class ConnectionGesture extends ChangeNotifier {
  LinkPress? _press;
  LinkPress? get press => _press;
  final tip = LinkTip();
  // A moving tip only repaints. Mount or update the hint when its location
  // or lock changes, including a camera move under a stationary pointer.
  final hint = ValueNotifier<(Offset?, bool)?>(null);
  final feedback = ValueNotifier<(Offset, bool)?>(null);
  String? get draggingId => tip.value == null ? null : _press?.reconnect?.link.id;

  void begin(LinkPress next) {
    clear();
    feedback.value = null;
    _press = next;
  }

  void move(Offset screen) {
    final active = _press;
    if (active == null || active.card == null) return;
    final started = tip.value == null;
    final target = active.resolve(screen);
    tip.update(screen, target);
    final near = active.nearby;
    final d = active.document;
    final at = near == null ? null : StudyCardTransform(near.card).edgeCenter(near.edge) * d.zoom + d.camera;
    hint.value = (at, target != null);
    if (started && draggingId != null) notifyListeners();
  }

  void clear() {
    final repaint = draggingId != null;
    _press = null;
    tip.value = null;
    hint.value = null;
    if (repaint) notifyListeners();
  }

  @override
  void dispose() {
    feedback.dispose();
    hint.dispose();
    tip.dispose();
    super.dispose();
  }
}

typedef Measure = ({Offset from, Offset to, double? length});
typedef Neighbors = Iterable<Rect> Function(Rect area);

/// Screen speed changes only acquisition, never the ten-pixel release band.
class SnapSpeed {
  Duration? _time;
  Offset? _last;
  double radius = 6;

  void sample(Offset position, Duration time) {
    final previous = _time;
    _time = time;
    if (previous != null && time > previous) {
      final speed = (position - _last!).distance * 1e6 / (time - previous).inMicroseconds;
      radius = 6 - 5.5 * ((speed - 240) / 1350).clamp(0.0, 1.0);
    }
    _last = position;
  }
}

double _dot(Offset a, Offset b) => a.dx * b.dx + a.dy * b.dy;
typedef _Match = ({Offset normal, double error, double score, Rect other, int kind, double value});

/// A rotated visual edge is a linear function of local width and height.
/// Solve up to two independent constraints. With Shift there is just one
/// degree of freedom. Near-parallel constraints never amplify pointer motion.
class GripSnap {
  final speed = SnapSpeed();
  final marks = <Measure>[];
  final _locks = <(int, double)>{};
  bool get locked => _locks.isNotEmpty;
  Size? dimensions;

  Size resolve({
    required Size original,
    required Size raw,
    required Size minimum,
    required Offset center,
    required int corner,
    required double angle,
    required bool centered,
    required bool proportional,
    required double zoom,
    required Neighbors neighbors,
    bool enabled = true,
  }) {
    final cos = math.cos(angle), sin = math.sin(angle);
    final x = corner == 0 || corner == 3 ? -1.0 : 1.0, y = corner < 2 ? -1.0 : 1.0;
    final base = Offset(original.width, original.height);
    final w = Offset(cos.abs(), sin.abs()), h = Offset(sin.abs(), cos.abs());
    final cx = centered ? Offset.zero : Offset(cos * x, -sin * y) / 2;
    final cy = centered ? Offset.zero : Offset(sin * x, cos * y) / 2;
    Rect frame(Offset size) => Rect.fromCenter(
      center: center + Offset(_dot(cx, size - base), _dot(cy, size - base)),
      width: _dot(w, size),
      height: _dot(h, size),
    );
    var size = Offset(raw.width, raw.height);
    final axis = base / base.distance;
    if (proportional) {
      final ratio = (_dot(axis, size) / base.distance).clamp(
        math.max(minimum.width / base.dx, minimum.height / base.dy),
        100000 / math.max(base.dx, base.dy),
      );
      size = base * ratio.toDouble();
    }
    final bounds = frame(size);
    final old = _locks.toSet();
    marks.clear();
    _locks.clear();
    final normals = [cx - w / 2, cx + w / 2, cy - h / 2, cy + h / 2, w, h];
    final values = [bounds.left, bounds.right, bounds.top, bounds.bottom, bounds.width, bounds.height];
    _Match? horizontal, vertical;
    void offer(int kind, double target, Rect other) {
      final normal = normals[kind];
      final leverage = proportional ? _dot(normal, axis).abs() : normal.distance;
      if (leverage < .15) return;
      final error = target - values[kind];
      final held = old.contains((kind, target));
      final distance = error.abs() * zoom;
      if (distance > (held ? 10 : speed.radius) || distance / leverage > 20) {
        return;
      }
      final score = (held ? -24.0 : 0) + distance / leverage;
      final isX = kind == 0 || kind == 1 || kind == 4;
      final best = isX ? horizontal : vertical;
      if (best != null &&
          (score > best.score ||
              (score == best.score && (kind < best.kind || kind == best.kind && target >= best.value)))) {
        return;
      }
      final choice = (normal: normal, error: error, score: score, other: other, kind: kind, value: target);
      if (isX) {
        horizontal = choice;
      } else {
        vertical = choice;
      }
    }

    if (enabled) {
      for (final r in neighbors(bounds.inflate(240 / zoom))) {
        for (final target in [r.left, r.right]) {
          offer(0, target, r);
          offer(1, target, r);
        }
        for (final target in [r.top, r.bottom]) {
          offer(2, target, r);
          offer(3, target, r);
        }
        offer(4, r.width, r);
        offer(5, r.height, r);
      }
    }
    final candidates = <_Match>[?horizontal, ?vertical]..sort((a, b) => a.score.compareTo(b.score));
    final accepted = <_Match>[];
    var correction = Offset.zero;
    for (final c in candidates) {
      if (proportional && accepted.isNotEmpty) break;
      var direction = proportional ? axis : c.normal;
      if (accepted.isNotEmpty) {
        final n = accepted.first.normal;
        direction = Offset(-n.dy, n.dx) / n.distance;
      }
      final dot = _dot(c.normal, direction);
      if (dot.abs() < .02) continue;
      final next = correction + direction * ((c.error - _dot(c.normal, correction)) / dot);
      final fixed = size + next;
      if (next.distance * zoom > 22 ||
          fixed.dx < minimum.width ||
          fixed.dy < minimum.height ||
          fixed.dx > 100000 ||
          fixed.dy > 100000) {
        continue;
      }
      correction = next;
      accepted.add(c);
      _locks.add((c.kind, c.value));
    }
    size += correction;
    final result = frame(size);
    for (final c in accepted) {
      final span = result.expandToInclude(c.other);
      if (c.kind >= 4) {
        final width = c.kind == 4;
        for (final r in [result, c.other]) {
          marks.add((from: r.topLeft, to: width ? r.topRight : r.bottomLeft, length: c.value));
        }
      } else if (c.kind < 2) {
        marks.add((from: Offset(c.value, span.top), to: Offset(c.value, span.bottom), length: null));
      } else {
        marks.add((from: Offset(span.left, c.value), to: Offset(span.right, c.value), length: null));
      }
    }
    return dimensions = Size(size.dx, size.dy);
  }
}

class CanvasSelectionTransform {
  // Selection decoration and the tools displaying the selection share this
  // invalidation boundary. Content widgets are not subscribers.
  final controls = ValueNotifier(0);
  int? _lassoFrame;

  // The caller retains the latest box (and all freehand samples). Only the
  // preview is coalesced. Pointer up resolves exact membership synchronously.
  void scheduleLasso(VoidCallback preview) {
    _lassoFrame ??= SchedulerBinding.instance.scheduleFrameCallback((_) {
      _lassoFrame = null;
      preview();
    });
  }

  void cancelLasso() {
    if (_lassoFrame case final frame?) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(frame);
      _lassoFrame = null;
    }
  }

  void dispose() {
    cancelLasso();
    _guideFade?.dispose();
    transformSession?.dispose();
    controls.dispose();
  }

  ({Set<String> cards, Set<String> ink})? boxPreview;
  Offset? rotatePivot;
  double rotateLast = 0;
  StudyTransformSession? transformSession;
  CanvasSnap? drag;
  GripSnap? grip;
  AnimationController? _guideFade;
  List<Measure> guides = const [];
  bool _showing = false;
  double get opacity => _guideFade?.value ?? 1;

  bool presentGuides(TickerProvider vsync, ValueNotifier<int> cursor, bool reduceMotion) {
    final next = drag?.marks ?? grip?.marks ?? const <Measure>[];
    if (next.isNotEmpty) guides = List.of(next);
    if (next.isNotEmpty == _showing) return false;
    _showing = next.isNotEmpty;
    final fade = _guideFade ??= AnimationController(vsync: vsync, duration: const Duration(milliseconds: 90))
      ..addListener(() {
        if (!_showing && opacity == 0) guides = const [];
        cursor.value++;
      });
    if (reduceMotion) {
      fade.value = _showing ? 1 : 0;
    } else if (_showing) {
      fade.forward(from: .4);
    } else {
      fade.reverse();
    }
    return _showing;
  }

  void clearGuides() {
    _guideFade?.stop();
    guides = const [];
    grip = null;
    _showing = false;
  }

  int? transformPointer, transformCorner;
  Offset transformStart = Offset.zero, transformVector = Offset.zero;
  double rotationRaw = 0, rotationBase = 0;
  String? rotationLabel;
  StudyAngleSnap angleSnap = StudyAngleSnap();
  StudySelectionHandle? selectionHandle;
  Rect? selectionResizeStart;
  List<Offset> selectionResizePolygon = [];
  void clearResize() {
    selectionHandle = null;
    selectionResizeStart = null;
    selectionResizePolygon = [];
  }
}

enum Arrangement { left, centerX, right, top, centerY, bottom, distributeX, distributeY, equalWidth, equalHeight }

/// Operate on visual bounds in painting order. Slot identity survives sorting.
/// A crowded row grows to fit instead of producing a negative gap.
List<Rect> arrangeBounds(List<Rect> frames, Arrangement action) {
  if (frames.length < 2) return frames;
  final span = frames.reduce((a, b) => a.expandToInclude(b));
  final result = List.of(frames);
  final slots = List.generate(frames.length, (i) => i);
  void sort(double Function(Rect) key) {
    slots.sort((a, b) {
      final c = key(frames[a]).compareTo(key(frames[b]));
      return c == 0 ? a.compareTo(b) : c;
    });
  }

  if (action == Arrangement.distributeX || action == Arrangement.distributeY) {
    final horizontal = action == Arrangement.distributeX;
    double start(Rect r) => horizontal ? r.left : r.top;
    double length(Rect r) => horizontal ? r.width : r.height;
    sort(start);
    final total = frames.fold(0.0, (s, r) => s + length(r));
    final gap = math.max(0.0, (length(span) - total) / (frames.length - 1));
    var cursor = start(span);
    for (final index in slots) {
      final r = frames[index];
      result[index] = r.shift(horizontal ? Offset(cursor - r.left, 0) : Offset(0, cursor - r.top));
      cursor += length(r) + gap;
    }
    return result;
  }
  final w = frames.map((r) => r.width).reduce(math.max), h = frames.map((r) => r.height).reduce(math.max);
  return [
    for (final r in frames)
      switch (action) {
        Arrangement.left => r.shift(Offset(span.left - r.left, 0)),
        Arrangement.centerX => r.shift(Offset(span.center.dx - r.center.dx, 0)),
        Arrangement.right => r.shift(Offset(span.right - r.right, 0)),
        Arrangement.top => r.shift(Offset(0, span.top - r.top)),
        Arrangement.centerY => r.shift(Offset(0, span.center.dy - r.center.dy)),
        Arrangement.bottom => r.shift(Offset(0, span.bottom - r.bottom)),
        Arrangement.equalWidth => r.topLeft & Size(w, r.height),
        Arrangement.equalHeight => r.topLeft & Size(r.width, h),
        _ => r,
      },
  ];
}
