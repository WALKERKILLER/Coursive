part of 'study_document.dart';

// Readers draw individual document strokes. The canvas records batches via
// recordInk instead, so recording a batch never populates this cache.
class _StrokePictures {
  static const _limit = 2048;
  Map<StudyStroke, (Picture, bool)>? _live = Map.identity();
  late final handle = WeakReference(this);

  void paint(Canvas canvas, StudyStroke ink, bool dark) {
    final entries = _live;
    if (entries == null) {
      ink.recordInk(canvas, dark: dark);
      return;
    }
    final old = entries[ink];
    if (old != null && old.$2 == dark) {
      canvas.drawPicture(old.$1);
      return;
    }
    if (old != null) remove(ink);
    if (entries.length >= _limit) remove(entries.keys.first);
    final recorder = PictureRecorder();
    ink.recordInk(Canvas(recorder), dark: dark);
    final picture = recorder.endRecording();
    entries[ink] = (picture, dark);
    canvas.drawPicture(picture);
  }

  void remove(StudyStroke ink) => _live?.remove(ink)?.$1.dispose();

  void dispose() {
    final entries = _live;
    if (entries == null) return;
    _live = null;
    for (final entry in entries.values) {
      entry.$1.dispose();
    }
  }
}

class _IndexedStrokes extends SpatialList<StudyStroke> {
  _IndexedStrokes(Iterable<StudyStroke> values)
    : super(
        (s) => s.id,
        (s) => s.points.isEmpty ? null : s.bounds,
        cellSize: 128,
      ) {
    addAll(values);
  }
  final _anchors = <String, Set<String>>{};
  // The main index already covers strokes whose ID is their gesture ID.
  // Keep only additional members, including chunks and eraser fragments.
  final _fragments = <String, Set<String>>{};
  final pictures = _StrokePictures();
  int pointCount = 0;
  Iterable<StudyStroke> anchored(String id) =>
      ordered(_anchors[id] ?? const []);
  Iterable<StudyStroke> gestures(Set<String> ids) => ordered([
    for (final id in ids) ...[
      if (byId(id)?.gesture == id) id,
      ...?_fragments[id],
    ],
  ]);

  @override
  void attached(StudyStroke value) {
    if (value.points.length <= 65) value._pictures = pictures.handle;
    pointCount += value.points.length;
    (_anchors[value.anchor] ??= {}).add(value.id);
    if (value.gesture != value.id) {
      (_fragments[value.gesture] ??= {}).add(value.id);
    }
  }

  @override
  void detached(StudyStroke value) {
    pictures.remove(value);
    if (value._pictures?.target == pictures) value._pictures = null;
    pointCount -= value.points.length;
    _anchors[value.anchor]?.remove(value.id);
    if (_anchors[value.anchor]?.isEmpty == true) _anchors.remove(value.anchor);
    if (value.gesture == value.id) return;
    final parts = _fragments[value.gesture];
    parts?.remove(value.id);
    if (parts?.isEmpty == true) _fragments.remove(value.gesture);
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
