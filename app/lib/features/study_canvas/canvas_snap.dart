import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'study_document.dart';
import 'study_transform.dart';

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
  }) {
    if (!shift) _axis = null;
    if (shift && raw.distanceSquared > 0) {
      _axis ??= raw.dx.abs() >= raw.dy.abs()
          ? _Axis.horizontal
          : _Axis.vertical;
    }
    final dx = _axis == _Axis.vertical ? 0.0 : raw.dx;
    final dy = _axis == _Axis.horizontal ? 0.0 : raw.dy;
    final next = frame.shift(Offset(dx, dy));
    final targets = neighbors(next.inflate(240 / zoom)).toList(growable: false);
    _x = dx == 0 ? null : _snap(dx, zoom, next, targets, true, _x);
    _y = dy == 0 ? null : _snap(dy, zoom, next, targets, false, _y);
    return Offset(_x?.delta ?? dx, _y?.delta ?? dy);
  }

  SnapGuide? _snap(
    double raw,
    double zoom,
    Rect moved,
    List<Rect> targets,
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
    var bestDistance = 6.0;
    void offer(double adjustment, double line, Rect span) {
      final delta = raw + adjustment;
      final held = lock != null && (delta - lock.delta).abs() * zoom < 1e-6;
      final distance = adjustment.abs() * zoom;
      if (distance > (held ? 10 : bestDistance)) return;
      bestDistance = held ? -1 : distance;
      best = (
        delta: delta,
        from: point(line, crossStart(span)),
        to: point(line, crossEnd(span)),
      );
    }

    Rect? before, after;
    for (final r in targets) {
      final span = moved.expandToInclude(r);
      final space = math.max(
        crossStart(r) - crossEnd(moved),
        crossStart(moved) - crossEnd(r),
      );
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
      offer(midpoint - center(moved), midpoint, moved);
    }
    return best;
  }
}

typedef Port = ({StudyCard card, StudyCardEdge edge});

/// A port stays attached between its acquisition and release radii. A drop
/// uses the same target resolver as pointer feedback.
class PortSnap {
  (String, StudyCardEdge)? _locked;

  Port? resolve(
    StudyDocument d,
    StudyCard source,
    StudyCardEdge from,
    Offset point,
  ) {
    Offset port(StudyCard c, StudyCardEdge edge) =>
        StudyCardTransform(c).edgeCenter(edge);
    final previous = _locked;
    _locked = null;
    if (source.containsWorld(point)) return null;
    bool eligible(StudyCard c) =>
        c.id != source.id && c.onCanvas && d.editable(c.layer);
    Port take(StudyCard c, StudyCardEdge edge) {
      _locked = (c.id, edge);
      return (card: c, edge: edge);
    }

    if (previous != null) {
      final c = d.cardById(previous.$1);
      if (c != null &&
          eligible(c) &&
          (port(c, previous.$2) - point).distance * d.zoom <= 30) {
        return take(c, previous.$2);
      }
    }
    final radius = 22 / d.zoom, sourcePoint = port(source, from);
    for (final c
        in d
            .cardsIn(Rect.fromCircle(center: point, radius: radius))
            .toList()
            .reversed) {
      if (!eligible(c)) continue;
      final edge = StudyCardTransform(c).nearestEdge(point);
      if ((port(c, edge) - point).distance <= radius) return take(c, edge);
      if (c.containsWorld(point)) {
        return take(c, StudyCardTransform(c).nearestEdge(sourcePoint));
      }
    }
    return null;
  }
}

class LinkPress {
  LinkPress(
    this.pointer,
    this.down,
    this.document,
    this.card,
    this.edge, {
    this.reconnect,
    this.slop = 6,
  });
  final int pointer;
  final Offset down;
  final StudyDocument document;
  // A locked endpoint permits tapping the line but never reconnecting it.
  final StudyCard? card;
  final StudyCardEdge edge;
  final double slop;
  final ({StudyConnection link, bool fromEnd})? reconnect;
  final _ports = PortSnap();

  Port? resolve(Offset screen) => card == null
      ? null
      : _ports.resolve(
          document,
          card!,
          edge,
          (screen - document.camera) / document.zoom,
        );
}

/// Only the transition into/out of reconnection invalidates static routes.
/// The tip layer consumes every raw position, even between rendered frames.
class ConnectionGesture extends ChangeNotifier {
  LinkPress? _press;
  LinkPress? get press => _press;
  final tip = ValueNotifier<(Offset, Port?)?>(null);
  String? get draggingId =>
      tip.value == null ? null : _press?.reconnect?.link.id;

  void begin(LinkPress next) {
    clear();
    _press = next;
  }

  void move(Offset screen) {
    final active = _press;
    if (active == null || active.card == null) return;
    final started = tip.value == null;
    tip.value = (screen, active.resolve(screen));
    if (started && draggingId != null) notifyListeners();
  }

  void clear() {
    final repaint = draggingId != null;
    _press = null;
    tip.value = null;
    if (repaint) notifyListeners();
  }

  @override
  void dispose() {
    tip.dispose();
    super.dispose();
  }
}
