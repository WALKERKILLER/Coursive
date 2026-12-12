part of 'study_document.dart';

class _IndexedStrokes extends SpatialList<StudyStroke> {
  _IndexedStrokes(Iterable<StudyStroke> values)
    : super(
        (s) => s.id,
        (s) => s.points.isEmpty ? null : s.bounds,
        cellSize: 128,
      ) {
    addAll(values);
  }
  final _anchors = <String, Set<String>>{}, _gestures = <String, Set<String>>{};
  int pointCount = 0;
  Iterable<StudyStroke> anchored(String id) =>
      ordered(_anchors[id] ?? const []);
  Iterable<StudyStroke> gestures(Set<String> ids) =>
      ordered(ids.expand((id) => _gestures[id] ?? const <String>{}));

  @override
  void attached(StudyStroke value) {
    pointCount += value.points.length;
    (_anchors[value.anchor] ??= {}).add(value.id);
    (_gestures[value.gesture] ??= {}).add(value.id);
  }

  @override
  void detached(StudyStroke value) {
    pointCount -= value.points.length;
    _anchors[value.anchor]?.remove(value.id);
    _gestures[value.gesture]?.remove(value.id);
    if (_anchors[value.anchor]?.isEmpty == true) _anchors.remove(value.anchor);
    if (_gestures[value.gesture]?.isEmpty == true) {
      _gestures.remove(value.gesture);
    }
  }
}

class _CardIndex extends SpatialList<StudyCard> {
  _CardIndex() : super((c) => c.id, (c) => c.visualBounds);
  final derived = <String>{};
  void _track(StudyCard value) {
    if (value.derivedAsideCard) {
      derived.add(value.id);
    } else {
      derived.remove(value.id);
    }
  }

  void moved(StudyCard card) {
    _track(card);
    refresh(card.id);
  }

  @override
  void attached(StudyCard value) {
    _track(value);
    value._indexes.add(this);
  }

  @override
  void detached(StudyCard value) {
    derived.remove(value.id);
    value._indexes.remove(this);
  }

  void release() {
    for (final c in this) {
      detached(c);
    }
    boundsChanged = null;
  }
}

class _ConnectionIndex extends SpatialList<StudyConnection> {
  _ConnectionIndex(Rect? Function(String) resolve)
    : super((e) => e.id, (e) {
        final a = resolve(e.from), b = resolve(e.to);
        return a == null || b == null ? null : a.expandToInclude(b);
      }, cellSize: 1024);
  final adjacent = <String, Set<String>>{};
  @override
  void attached(StudyConnection value) {
    for (final id in [value.from, value.to]) {
      (adjacent[id] ??= {}).add(value.id);
    }
  }

  @override
  void detached(StudyConnection value) {
    for (final id in [value.from, value.to]) {
      adjacent[id]?.remove(value.id);
      if (adjacent[id]?.isEmpty == true) adjacent.remove(id);
    }
  }

  void moved(String id) {
    for (final edge in adjacent[id] ?? const <String>{}) {
      refresh(edge);
    }
  }
}
