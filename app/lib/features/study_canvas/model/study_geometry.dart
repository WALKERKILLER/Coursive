import 'dart:math' as math;
import 'dart:ui';

String studyId() => '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${_nextId++}';
int _nextId = 0;
double studyNumber(dynamic v, [double fallback = 0]) => v is num && v.isFinite ? v.toDouble() : fallback;

/// Project the extreme corner for each axis without allocating four corners.
/// Use actual edge offsets, not width/2, to match fractional frame painting.
Rect rotatedFrameBounds(Rect r, double angle) {
  if (angle == 0) return r;
  final center = r.center;
  final left = r.left - center.dx, right = r.right - center.dx;
  final top = r.top - center.dy, bottom = r.bottom - center.dy;
  final c = math.cos(angle), s = math.sin(angle);
  final x0 = left * c, x1 = right * c, x2 = top * s, x3 = bottom * s;
  final y0 = left * s, y1 = right * s, y2 = top * c, y3 = bottom * c;
  return Rect.fromLTRB(
    center.dx + (math.min(x0, x1) - math.max(x2, x3)),
    center.dy + (math.min(y0, y1) + math.min(y2, y3)),
    center.dx + (math.max(x0, x1) - math.min(x2, x3)),
    center.dy + (math.max(y0, y1) + math.max(y2, y3)),
  );
}

double distanceToInkSegment(Offset p, Offset a, Offset b) {
  final v = b - a;
  final t = v.distanceSquared == 0
      ? 0.0
      : (((p - a).dx * v.dx + (p - a).dy * v.dy) / v.distanceSquared).clamp(0.0, 1.0);
  return (p - a - v * t).distance;
}

bool segmentsNear(Offset a, Offset b, Offset c, Offset d, double r) {
  double cross(Offset p, Offset q) => p.dx * q.dy - p.dy * q.dx;
  final v = b - a, w = d - c, denominator = cross(v, w);
  if (denominator.abs() > 1e-8) {
    final t = cross(c - a, w) / denominator, u = cross(c - a, v) / denominator;
    if (t >= 0 && t <= 1 && u >= 0 && u <= 1) return true;
  }
  return math.min(
        math.min(distanceToInkSegment(a, c, d), distanceToInkSegment(b, c, d)),
        math.min(distanceToInkSegment(c, a, b), distanceToInkSegment(d, a, b)),
      ) <=
      r;
}

/// The original cubic defines metrics and arrows. Hit testing refines only
/// the part near the pointer and retains no sampled point arrays.
class LinkCurve {
  LinkCurve(this.start, this.a, this.b, this.end);
  final Offset start, a, b, end;
  late final path = Path()
    ..moveTo(start.dx, start.dy)
    ..cubicTo(a.dx, a.dy, b.dx, b.dy, end.dx, end.dy);
  late final metric = path.computeMetrics().firstOrNull;
  late final bounds = Rect.fromPoints(start, end).expandToInclude(Rect.fromPoints(a, b));

  // A cubic can double back past its endpoints. Only the exact horizontal
  // or vertical segment with both controls inside its extent is a line.
  late final bool straight =
      start != end && (bounds.width == 0 || bounds.height == 0) && bounds == Rect.fromPoints(start, end);

  // B'' is linear. On an interval of length h, the interpolation error
  // is bounded by max |B''| * h² / 8. Each bisection quarters that bound.
  // Cache coefficients once and reject distant chords before subdividing.
  late final double _error = .75 * math.max((start - a * 2 + b).distance, (a - b * 2 + end).distance);
  late final Offset _linear = (a - start) * 3;
  late final Offset _quadratic = (start - a * 2 + b) * 3;
  late final Offset _cubic = end - start - _linear - _quadratic;

  double? hit(Offset point, double radius, {required double zoom}) {
    if (!bounds.inflate(radius).contains(point)) return null;
    return _distance(point.dx, point.dy, radius, 0, 1, start.dx, start.dy, end.dx, end.dy, _error, .20 / zoom);
  }

  double? _distance(
    double x,
    double y,
    double radius,
    double t0,
    double t1,
    double x0,
    double y0,
    double x1,
    double y1,
    double error,
    double tolerance,
  ) {
    final dx = x - x0, dy = y - y0;
    final vx = x1 - x0, vy = y1 - y0;
    final length = vx * vx + vy * vy;
    final t = length == 0 ? 0.0 : ((dx * vx + dy * vy) / length).clamp(0.0, 1.0);
    final rx = dx - vx * t, ry = dy - vy * t;
    final dist = rx * rx + ry * ry;
    if (dist > (radius + error) * (radius + error)) return null;
    if (error <= tolerance || t1 - t0 <= 1 / 65536) {
      return dist <= radius * radius ? dist : null;
    }
    final mid = (t0 + t1) * .5;
    final mx = ((_cubic.dx * mid + _quadratic.dx) * mid + _linear.dx) * mid + start.dx;
    final my = ((_cubic.dy * mid + _quadratic.dy) * mid + _linear.dy) * mid + start.dy;
    final left = _distance(x, y, radius, t0, mid, x0, y0, mx, my, error * .25, tolerance);
    final right = _distance(x, y, radius, mid, t1, mx, my, x1, y1, error * .25, tolerance);
    return left == null
        ? right
        : right == null
        ? left
        : math.min(left, right);
  }
}

LinkCurve linkCurve(Offset start, Offset end, Offset? from, Offset? to, {bool fixed = true}) {
  if (!fixed) {
    final mid = (start.dx + end.dx) / 2;
    return LinkCurve(start, Offset(mid, start.dy), Offset(mid, end.dy), end);
  }
  final reach = ((end - start).distance * .4).clamp(18.0, 120.0);
  Offset control(Offset point, Offset? center) {
    if (center == null) return point;
    final outward = point - center;
    return point + outward * (reach / math.max(.001, outward.distance));
  }

  return LinkCurve(start, control(start, from), control(end, to), end);
}

/// At most one current geometry per link, scoped to its document. The key
/// includes exact control inputs even if a rotation leaves the AABB unchanged.
class LinkGeometryCache {
  LinkGeometryCache({this.capacity = 1536});
  final int capacity;
  final _entries = <String, ((Offset, Offset, Offset?, Offset?, bool), LinkCurve)>{};
  int get length => _entries.length;
  void remove(String id) => _entries.remove(id);
  void clear() => _entries.clear();
  LinkCurve resolve(String id, Offset start, Offset end, Offset? from, Offset? to, {required bool fixed}) {
    final key = (start, end, from, to, fixed);
    final old = _entries[id];
    if (old != null && old.$1 == key) return old.$2;
    final curve = linkCurve(start, end, from, to, fixed: fixed);
    if (capacity > 0) {
      if (old == null && length >= capacity) remove(_entries.keys.first);
      _entries[id] = (key, curve);
    }
    return curve;
  }
}

// Independently implemented region editing. Reference observations are indexed
// in docs/notein-input-reference.md; these handles change the crop, not objects.
enum StudySelectionHandle { topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left }

Map<StudySelectionHandle, Offset> studySelectionHandles(Rect r) => {
  StudySelectionHandle.topLeft: r.topLeft,
  StudySelectionHandle.top: r.topCenter,
  StudySelectionHandle.topRight: r.topRight,
  StudySelectionHandle.right: r.centerRight,
  StudySelectionHandle.bottomRight: r.bottomRight,
  StudySelectionHandle.bottom: r.bottomCenter,
  StudySelectionHandle.bottomLeft: r.bottomLeft,
  StudySelectionHandle.left: r.centerLeft,
};

StudySelectionHandle? studySelectionHandleAt(Rect r, Offset p, double tolerance) {
  // Choose the nearest visible handle, including on very small selections.
  final handles = studySelectionHandles(r).entries.toList()
    ..sort((a, b) => (a.value - p).distance.compareTo((b.value - p).distance));
  if ((handles.first.value - p).distance <= tolerance) return handles.first.key;
  if (p.dx >= r.left && p.dx <= r.right) {
    if ((p.dy - r.top).abs() <= tolerance) return StudySelectionHandle.top;
    if ((p.dy - r.bottom).abs() <= tolerance) {
      return StudySelectionHandle.bottom;
    }
  }
  if (p.dy >= r.top && p.dy <= r.bottom) {
    if ((p.dx - r.left).abs() <= tolerance) return StudySelectionHandle.left;
    if ((p.dx - r.right).abs() <= tolerance) return StudySelectionHandle.right;
  }
  return null;
}

Rect studyResizeSelection(Rect r, StudySelectionHandle h, Offset delta, double minimum) {
  final left = [StudySelectionHandle.left, StudySelectionHandle.topLeft, StudySelectionHandle.bottomLeft].contains(h);
  final right = [
    StudySelectionHandle.right,
    StudySelectionHandle.topRight,
    StudySelectionHandle.bottomRight,
  ].contains(h);
  final top = [StudySelectionHandle.top, StudySelectionHandle.topLeft, StudySelectionHandle.topRight].contains(h);
  final bottom = [
    StudySelectionHandle.bottom,
    StudySelectionHandle.bottomLeft,
    StudySelectionHandle.bottomRight,
  ].contains(h);
  return Rect.fromLTRB(
    left ? math.min(r.right - minimum, r.left + delta.dx) : r.left,
    top ? math.min(r.bottom - minimum, r.top + delta.dy) : r.top,
    right ? math.max(r.left + minimum, r.right + delta.dx) : r.right,
    bottom ? math.max(r.top + minimum, r.bottom + delta.dy) : r.bottom,
  );
}

/// Find actual empty space; never clamp a toolbar back onto the selected area.
/// A null result asks the host for a separate footer outside the canvas.
Rect? studySelectionMenuRect(Rect selection, Rect viewport, List<Rect> obstacles) {
  var free = [viewport];
  for (final blocked in [selection.inflate(12), ...obstacles.map((r) => r.inflate(6))]) {
    free = _maximal([for (final r in free) ..._subtract(r, blocked)]);
  }
  final choices = <Rect>[];
  for (final r in free) {
    if (r.width < 144 || r.height < 48) continue;
    final width = math.min(600.0, r.width);
    final x = (selection.center.dx - width / 2).clamp(r.left, r.right - width);
    final y = (selection.top - 60).clamp(r.top, r.bottom - 48);
    choices.add(Rect.fromLTWH(x, y, width, 48));
  }
  double score(Rect r) => (r.center - selection.topCenter).distance + (600 - r.width) * .15;
  choices.sort((a, b) => score(a).compareTo(score(b)));
  return choices.firstOrNull;
}

/// Where a floating control of [size] fits in empty space by the selection:
/// centered above it if it can, otherwise as near to that as the free
/// space allows, never over the selection or [obstacles]. Null when nothing
/// fits.
Offset? studyFloatingPosition(Rect selection, Rect viewport, List<Rect> obstacles, Size size, {double gap = 8}) {
  var free = [viewport];
  for (final blocked in [selection.inflate(gap), ...obstacles.map((r) => r.inflate(6))]) {
    free = _maximal([for (final r in free) ..._subtract(r, blocked)]);
  }
  if (viewport.width < size.width || viewport.height < size.height) return null;
  final visible = selection.intersect(viewport);
  final center = visible.isEmpty ? selection.center.dx : visible.center.dx;
  final x = (center - size.width / 2).clamp(viewport.left, viewport.right - size.width);
  final ideal = Offset(x, selection.top - gap - size.height);
  for (final point in [ideal, Offset(x, selection.bottom + gap)]) {
    final bar = point & size;
    if (free.any((r) => r.left <= bar.left && r.right >= bar.right && r.top <= bar.top && r.bottom >= bar.bottom)) {
      return point;
    }
  }
  Offset? best;
  var distance = double.infinity;
  for (final r in free) {
    if (r.width < size.width || r.height < size.height) continue;
    final p = Offset(ideal.dx.clamp(r.left, r.right - size.width), ideal.dy.clamp(r.top, r.bottom - size.height));
    if ((p - ideal).distance < distance) {
      distance = (p - ideal).distance;
      best = p;
    }
  }
  return best;
}

/// Drops free rectangles another one already contains.
List<Rect> _maximal(List<Rect> free) => [
  for (var i = 0; i < free.length; i++)
    if (!free.indexed.any(
      (o) =>
          o.$1 != i &&
          o.$2.left <= free[i].left &&
          o.$2.top <= free[i].top &&
          o.$2.right >= free[i].right &&
          o.$2.bottom >= free[i].bottom &&
          (o.$2 != free[i] || o.$1 < i),
    ))
      free[i],
];

/// The largest free rectangles left of [r] around [blocked]. They overlap,
/// so a control can use space beside a small dock as well as above it.
List<Rect> _subtract(Rect r, Rect blocked) {
  if (!r.overlaps(blocked)) return [r];
  final cut = r.intersect(blocked);
  return [
    Rect.fromLTRB(r.left, r.top, r.right, cut.top),
    Rect.fromLTRB(r.left, cut.bottom, r.right, r.bottom),
    Rect.fromLTRB(r.left, r.top, cut.left, r.bottom),
    Rect.fromLTRB(cut.right, r.top, r.right, r.bottom),
  ].where((r) => !r.isEmpty).toList();
}

/// The edge index follows the four clockwise corners from the top left.
/// Keep links clear of corner grips, even on rotated or very small cards.
Rect studyLinkTarget(List<Offset> points, int i, double cornerRadius) {
  final a = points[i], b = points[(i + 1) % 4];
  final midpoint = (a + b) / 2;
  final opposite = (points[(i + 2) % 4] + points[(i + 3) % 4]) / 2;
  final across = midpoint - opposite;
  final clearance = (a - b).distance / 2;
  final radius = math.min(18.0, math.min(math.max(6.0, clearance - cornerRadius), math.max(6.0, across.distance / 3)));
  final at = across.distance < 24 && across.distance > 0 ? midpoint + across / across.distance * 6 : midpoint;
  return Rect.fromCircle(center: at, radius: radius);
}
