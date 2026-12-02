part of 'study_document.dart';

/// Strokes keep their document order. Nearby handwriting is usually consecutive,
/// so a block outside the query can be skipped without visiting its samples.
class _StrokeBlock {
  _StrokeBlock(List<StudyStroke> strokes, int start, int end) {
    for (var i = start; i < end; i++) {
      final stroke = strokes[i];
      points += stroke.points.length;
      if (stroke.points.isEmpty) continue;
      bounds = bounds?.expandToInclude(stroke.bounds) ?? stroke.bounds;
      if (stroke.anchor.isNotEmpty) anchors.add(stroke.anchor);
    }
  }
  Rect? bounds;
  int points = 0;
  final anchors = <String>{};
}

class _IndexedStrokes extends ListBase<StudyStroke> {
  _IndexedStrokes(Iterable<StudyStroke> values) : _items = List.of(values);
  static const _blockSize = 64;
  final List<StudyStroke> _items;
  final _blocks = <_StrokeBlock>[];
  final _dirtyBlocks = <int>{};
  int _indexedPoints = 0;
  Map<String, StudyStroke>? _byId;

  StudyStroke? byId(String id) {
    final index = _byId ??= {for (final s in _items) s.id: s};
    return index[id];
  }

  void _invalidateFrom(int position) {
    final first = position ~/ _blockSize;
    while (_blocks.length > first) {
      _dirtyBlocks.remove(_blocks.length - 1);
      _indexedPoints -= _blocks.removeLast().points;
    }
  }

  void _index() {
    for (final i in _dirtyBlocks) {
      final start = i * _blockSize;
      final next = _StrokeBlock(
        _items,
        start,
        math.min(length, start + _blockSize),
      );
      _indexedPoints += next.points - _blocks[i].points;
      _blocks[i] = next;
    }
    _dirtyBlocks.clear();
    for (var i = _blocks.length * _blockSize; i < length; i += _blockSize) {
      final block = _StrokeBlock(_items, i, math.min(i + _blockSize, length));
      _blocks.add(block);
      _indexedPoints += block.points;
    }
  }

  List<StudyStroke> snapshot() => List.of(_items);

  int get pointCount {
    _index();
    return _indexedPoints;
  }

  Iterable<int> intersecting(Rect area) sync* {
    _index();
    for (var block = 0; block < _blocks.length; block++) {
      if (_blocks[block].bounds?.overlaps(area) != true) continue;
      final end = math.min((block + 1) * _blockSize, length);
      for (var i = block * _blockSize; i < end; i++) {
        if (_items[i].points.isNotEmpty && _items[i].bounds.overlaps(area)) {
          yield i;
        }
      }
    }
  }

  Iterable<StudyStroke> anchored(String id) sync* {
    _index();
    for (var block = 0; block < _blocks.length; block++) {
      if (!_blocks[block].anchors.contains(id) && id.isNotEmpty) continue;
      final end = math.min((block + 1) * _blockSize, length);
      for (var i = block * _blockSize; i < end; i++) {
        if (_items[i].anchor == id) yield _items[i];
      }
    }
  }

  @override
  int get length => _items.length;
  @override
  set length(int value) {
    final old = length;
    _items.length = value;
    _byId = null;
    _invalidateFrom(math.min(value, old));
  }

  @override
  StudyStroke operator [](int index) => _items[index];
  @override
  void operator []=(int index, StudyStroke value) {
    if (_items[index].id == value.id) {
      _byId?[value.id] = value;
    } else {
      _byId = null;
    }
    _items[index] = value;
    final block = index ~/ _blockSize;
    if (block < _blocks.length) _dirtyBlocks.add(block);
  }

  @override
  void add(StudyStroke value) {
    _invalidateFrom(length);
    _items.add(value);
    _byId?[value.id] = value;
  }

  @override
  void addAll(Iterable<StudyStroke> values) {
    _invalidateFrom(length);
    final start = length;
    _items.addAll(values);
    if (_byId != null) {
      for (var i = start; i < length; i++) {
        _byId![_items[i].id] = _items[i];
      }
    }
  }

  @override
  void insert(int index, StudyStroke value) =>
      replaceRange(index, index, [value]);
  @override
  void insertAll(int index, Iterable<StudyStroke> values) =>
      replaceRange(index, index, values);
  @override
  void removeRange(int start, int end) => replaceRange(start, end, const []);
  @override
  void replaceRange(int start, int end, Iterable<StudyStroke> values) {
    _items.replaceRange(start, end, values);
    _byId = null;
    _invalidateFrom(start);
  }
}
