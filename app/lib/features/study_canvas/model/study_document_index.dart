import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/locator.dart';
import 'study_card.dart';
import 'study_content.dart';
import 'study_geometry.dart' show rotatedFrameBounds;
import 'study_ink.dart';

export '../../../core/locator.dart';

class IndexedStrokes extends SpatialList<StudyStroke> {
  IndexedStrokes(Iterable<StudyStroke> values)
    : super((s) => s.id, (s) => s.points.isEmpty || s.space != InkSpace.world ? null : s.bounds, cellSize: 128) {
    addAll(values);
  }
  final anchors = <String, Set<String>>{};
  // The main index already covers strokes whose ID is their gesture ID.
  // Keep only additional members, including chunks and eraser fragments.
  final _fragments = <String, Set<String>>{};
  final pictures = StrokePictures();
  void Function(StudyStroke)? retired;
  int pointCount = 0;
  int _paperStrokes = 0;
  bool get hasPaperInk => _paperStrokes != 0;
  Iterable<StudyStroke> anchored(String id) => ordered(anchors[id] ?? const []);
  Iterable<StudyStroke> gestures(Set<String> ids) => ordered([
    for (final id in ids) ...[if (byId(id)?.gesture == id) id, ...?_fragments[id]],
  ]);

  @override
  void attached(StudyStroke value) {
    value.attachCache(pictures);
    pointCount += value.points.length;
    if (value.space != InkSpace.world) _paperStrokes++;
    (anchors[value.anchor] ??= {}).add(value.id);
    if (value.gesture != value.id) {
      (_fragments[value.gesture] ??= {}).add(value.id);
    }
  }

  @override
  void detached(StudyStroke value) {
    value.detachCache(pictures);
    retired?.call(value);
    pointCount -= value.points.length;
    if (value.space != InkSpace.world) _paperStrokes--;
    anchors[value.anchor]?.remove(value.id);
    if (anchors[value.anchor]?.isEmpty == true) anchors.remove(value.anchor);
    if (value.gesture == value.id) return;
    final parts = _fragments[value.gesture];
    parts?.remove(value.id);
    if (parts?.isEmpty == true) _fragments.remove(value.gesture);
  }
}

class CardIndex extends SpatialList<StudyCard> {
  CardIndex() : super((c) => c.id, (c) => rotatedFrameBounds(c.rect, c.rotation));
  final derived = <String>{};
  final sections = <String>{};
  final _hidden = <String>{};

  // Membership is an explicit, single-level relation. Geometry follows the
  // visible bounds even after a member is resized or a proposal is accepted.
  void syncSections() {
    if (sections.isEmpty && _hidden.isEmpty) return;
    for (final id in _hidden) {
      byId(id)?.hiddenBySection = false;
    }
    _hidden.clear();
    if (sections.isEmpty) return;
    final bounds = <String, Rect>{};
    for (final c in this) {
      if (c.sectionId.isEmpty || c.isSection || !sections.contains(c.sectionId)) continue;
      if (byId(c.sectionId)!.collapsed) {
        c.hiddenBySection = true;
        _hidden.add(c.id);
      }
      final r = c.visualBounds;
      bounds[c.sectionId] = bounds[c.sectionId]?.expandToInclude(r) ?? r;
    }
    for (final id in sections) {
      final frame = byId(id)!;
      final r = bounds[id];
      if (r == null) continue;
      final box = Rect.fromLTRB(r.left - 28, r.top - 68, r.right + 28, r.bottom + 28);
      if (box.width > 100000 || box.height > 100000) continue;
      frame.rect = frame.collapsed ? box.topLeft & const Size(280, 48) : box;
    }
  }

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
    if (value.isSection) sections.add(value.id);
    _track(value);
    value.observeGeometry(moved);
  }

  @override
  void detached(StudyCard value) {
    derived.remove(value.id);
    sections.remove(value.id);
    value.stopObservingGeometry(moved);
  }

  void release() {
    for (final c in this) {
      detached(c);
    }
    boundsChanged = null;
  }
}

class ConnectionIndex extends SpatialList<StudyConnection> {
  ConnectionIndex(Rect? Function(String) resolve)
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

  void ownerMoved(String id, Set<String>? strokes) {
    moved(id);
    if (strokes == null || isEmpty) return;
    for (final stroke in strokes) {
      moved(stroke);
    }
  }

  void moved(String id) {
    for (final edge in adjacent[id] ?? const <String>{}) {
      refresh(edge);
    }
  }
}

/// Keep the paint order in the document. The grid stores handles, so splitting
/// a stroke only moves the subsequent page offsets, never their grid entries.
final class _Page {
  _Page(this.start);
  int start, count = 0;
}

final class _Slot<T> {
  _Slot(this.value, this.page, this.offset);
  final T value;
  _Page page;
  int offset;
  int get index => page.start + offset;
  Rect? bounds;
}

/// An ordered, mutable document collection with unique IDs. There is one slot
/// per object, in at most 128 cells or one overflow set. Structural edits
/// update both indexes. Call refresh when an existing object's bounds change.
class SpatialList<T> extends ListBase<T> {
  SpatialList(this.idOf, this.boundsOf, {this.cellSize = 512});
  final String Function(T) idOf;
  final Rect? Function(T) boundsOf;
  final int cellSize;
  static const _capacity = 64;
  final _items = <_Slot<T>>[];
  final _byId = <String, _Slot<T>>{};
  final _cells = <(int, int), Set<_Slot<T>>>{};
  final _large = <_Slot<T>>{};
  void Function(String)? boundsChanged;
  T? byId(String id) => _byId[id]?.value;
  int indexOfId(String id) => _byId[id]?.index ?? -1;

  void attached(T value) {}
  void detached(T value) {}

  // Oversized objects are indexed once. Huge viewports inspect occupied
  // buckets instead of enumerating millions of empty coordinates.
  void _visit(Rect area, int limit, void Function((int, int)) visit, VoidCallback overflow) {
    if (!area.isFinite) {
      overflow();
      return;
    }
    final l = (area.left / cellSize).floor(), r = (area.right / cellSize).floor();
    final t = (area.top / cellSize).floor(), b = (area.bottom / cellSize).floor();
    if (r - l > limit || b - t > limit || (r - l + 1) * (b - t + 1) > limit) {
      overflow();
      return;
    }
    for (var x = l; x <= r; x++) {
      for (var y = t; y <= b; y++) {
        visit((x, y));
      }
    }
  }

  void _update(_Slot<T> slot, Rect? next) {
    final old = slot.bounds;
    if (old == next) return;
    // Small drags often stay in the same set of cells. The precise hit
    // bounds and dependent edges must still see every movement.
    if (old != null &&
        next != null &&
        old.isFinite &&
        next.isFinite &&
        (old.left / cellSize).floor() == (next.left / cellSize).floor() &&
        (old.right / cellSize).floor() == (next.right / cellSize).floor() &&
        (old.top / cellSize).floor() == (next.top / cellSize).floor() &&
        (old.bottom / cellSize).floor() == (next.bottom / cellSize).floor()) {
      slot.bounds = next;
      boundsChanged?.call(idOf(slot.value));
      return;
    }
    if (old != null) {
      _visit(old, 128, (cell) {
        final bucket = _cells[cell]!..remove(slot);
        if (bucket.isEmpty) _cells.remove(cell);
      }, () => _large.remove(slot));
    }
    slot.bounds = next;
    if (next != null) {
      _visit(next, 128, (cell) {
        (_cells[cell] ??= {}).add(slot);
      }, () => _large.add(slot));
    }
    boundsChanged?.call(idOf(slot.value));
  }

  void refresh(String id) {
    final slot = _byId[id];
    if (slot != null) _update(slot, boundsOf(slot.value));
  }

  List<int> intersecting(Rect area, {Iterable<String> include = const []}) {
    // A slot may occur in many cells. Group by 32 consecutive document
    // positions so a dense view sorts groups, not every visible stroke.
    // These masks belong only to this query, even across insertion or undo.
    final masks = <int, int>{};
    void add(_Slot<T> entry) {
      final index = entry.index, group = index >> 5;
      masks[group] = (masks[group] ?? 0) | (1 << (index & 31));
    }

    void collect(Iterable<_Slot<T>> entries) {
      for (final entry in entries) {
        if (entry.bounds!.overlaps(area)) add(entry);
      }
    }

    collect(_large);
    _visit(
      area,
      math.max(16, _cells.length * 2),
      (cell) {
        final bucket = _cells[cell];
        if (bucket != null) collect(bucket);
      },
      () {
        // A sparse, zoomed-out view spans many empty cells. Reject remote
        // buckets before looking at the objects they contain.
        _cells.forEach((cell, bucket) {
          final (x, y) = cell;
          if (x * cellSize >= area.right ||
              (x + 1) * cellSize <= area.left ||
              y * cellSize >= area.bottom ||
              (y + 1) * cellSize <= area.top) {
            return;
          }
          collect(bucket);
        });
      },
    );
    for (final id in include) {
      final entry = _byId[id];
      if (entry != null) add(entry);
    }
    final indices = <int>[];
    final groups = masks.keys.toList()..sort();
    for (final group in groups) {
      var bits = masks[group]!;
      while (bits != 0) {
        // Extract and clear the lowest set bit, preserving paint order.
        final offset = (bits & -bits).bitLength - 1;
        indices.add((group << 5) + offset);
        bits &= bits - 1;
      }
    }
    return indices;
  }

  Iterable<T> within(Rect area, {Iterable<String> include = const []}) =>
      intersecting(area, include: include).map((i) => this[i]);

  Iterable<T> ordered(Iterable<String> ids) {
    final indices = ids.map(indexOfId).where((i) => i >= 0).toList()..sort();
    return indices.map((i) => this[i]);
  }

  void _attach(_Slot<T> slot) {
    final item = slot.value;
    _byId[idOf(item)] = slot;
    attached(item);
    _update(slot, boundsOf(item));
  }

  void _detach(_Slot<T> slot) {
    final item = slot.value;
    if (identical(_byId[idOf(item)], slot)) _byId.remove(idOf(item));
    detached(item);
    _update(slot, null);
  }

  @override
  int get length => _items.length;
  @override
  set length(int value) {
    RangeError.checkValueInInterval(value, 0, length);
    removeRange(value, length);
  }

  @override
  T operator [](int index) => _items[index].value;
  @override
  void operator []=(int index, T value) {
    final old = _items[index];
    if (identical(old.value, value)) return;
    _detach(old);
    _attach(_items[index] = _Slot(value, old.page, old.offset));
  }

  @override
  void add(T element) {
    final page = isEmpty || _items.last.page.count >= _capacity ? _Page(length) : _items.last.page;
    final slot = _Slot(element, page, page.count++);
    _items.add(slot);
    _attach(slot);
  }

  @override
  void addAll(Iterable<T> iterable) {
    for (final v in identical(iterable, this) ? toList() : iterable) {
      add(v);
    }
  }

  @override
  void insert(int index, T element) => replaceRange(index, index, [element]);
  @override
  void insertAll(int index, Iterable<T> iterable) => replaceRange(index, index, iterable);
  @override
  T removeAt(int index) {
    final old = this[index];
    removeRange(index, index + 1);
    return old;
  }

  @override
  void removeWhere(bool Function(T) test) => _filter(test);
  @override
  void retainWhere(bool Function(T) test) => _filter((item) => !test(item));
  void _filter(bool Function(T) drop) {
    final keep = <_Slot<T>>[];
    for (final entry in _items) {
      if (drop(entry.value)) {
        _detach(entry);
      } else {
        keep.add(entry);
      }
    }
    if (keep.length == length) return;
    _items
      ..clear()
      ..addAll(keep);
    _repage(0, length);
  }

  void _repage(int start, int end) {
    for (var i = start; i < end;) {
      final page = _Page(i);
      while (i < end && page.count < _capacity) {
        _items[i++]
          ..page = page
          ..offset = page.count++;
      }
    }
    for (var i = end; i < length;) {
      final page = _items[i].page;
      page.start = i;
      i += page.count;
    }
  }

  @override
  void removeRange(int start, int end) => replaceRange(start, end, <T>[]);
  @override
  void replaceRange(int start, int end, Iterable<T> newContents) {
    RangeError.checkValidRange(start, end, length);
    if (start == length) return addAll(newContents);
    final first = _items[start].page.start;
    final last = _items[math.max(start, end - 1)].page;
    final after = last.start + last.count;
    final entries = [for (final value in newContents) _Slot(value, last, 0)];
    for (var i = start; i < end; i++) {
      _detach(_items[i]);
    }
    _items.replaceRange(start, end, entries);
    _repage(first, after + entries.length - (end - start));
    for (final slot in entries) {
      _attach(slot);
    }
  }

  // ListBase writes through []= one slot at a time. During a permutation
  // that temporarily duplicates IDs and detaches still-live secondary keys.
  @override
  void setRange(int start, int end, Iterable<T> iterable, [int skipCount = 0]) {
    RangeError.checkValidRange(start, end, length);
    RangeError.checkNotNegative(skipCount);
    final count = end - start;
    final replacement = iterable.skip(skipCount).take(count).toList();
    if (replacement.length != count) throw StateError('Too few elements');
    replaceRange(start, end, replacement);
  }

  @override
  void setAll(int index, Iterable<T> iterable) {
    final replacement = iterable.toList();
    replaceRange(index, index + replacement.length, replacement);
  }

  @override
  void sort([int Function(T, T)? compare]) {
    final sorted = toList()..sort(compare);
    replaceRange(0, length, sorted);
  }

  @override
  void shuffle([math.Random? random]) {
    final shuffled = toList()..shuffle(random);
    replaceRange(0, length, shuffled);
  }
}

abstract interface class PassageView {
  Locator? passageAt(Offset world);
  Rect? passageRect(Locator point);
}

class AnchorGraph {
  final _out = <String, List<AnchorLink>>{}, _in = <String, List<AnchorLink>>{};
  Iterable<AnchorLink> outgoing(String id) => _out[id] ?? const [];
  Iterable<AnchorLink> backlinks(String id) => _in[id] ?? const [];

  AnchorGraph(Iterable<StudyCard> cards, {String canvasId = '', Iterable<StudyConnection> connections = const []}) {
    final ids = cards.map((c) => c.id).toSet();
    bool local(Locator l) => l.canvasId.isEmpty || l.canvasId == canvasId;
    void add(AnchorLink edge) {
      if (local(edge.source) && ids.contains(edge.source.card)) {
        (_out[edge.source.card] ??= []).add(edge);
      }
      if (local(edge.target) && ids.contains(edge.target.card)) {
        (_in[edge.target.card] ??= []).add(edge);
      }
    }

    for (final link in connections) {
      if (link.anchorLink case final edge?) add(edge);
    }
    for (final card in cards) {
      for (final raw in card.anchorLinks) {
        final edge = AnchorLink.read(raw);
        if (edge != null && edge.source.card == card.id && local(edge.source)) {
          add(edge);
        }
      }
    }
    for (final card in cards.where((c) => c.derivedAsideCard)) {
      for (final a in card.sources) {
        if (a.objectId.isEmpty || a.objectId == card.id) continue;
        final from = Locator.legacy(a);
        if (backlinks(card.id)
            .any((e) => e.source.card == from.card && e.source.start == from.start && e.source.page == from.page)) {
          continue;
        }
        final title = card.title.isEmpty ? card.text : card.title;
        add(
          AnchorLink(
            'legacy:${jsonEncode([card.id, a.id])}',
            from,
            Locator.read({'kind': 'card', 'card': card.id})!,
            AnchorRelation.expand,
            title.split('\n').first,
            legacy: true,
          ),
        );
      }
    }
  }
}

/// A synchronous delta. Keep ownership of historical strokes in the document,
/// not in the most recent update dispatched to each reader.
class InkBatch extends ChangeNotifier {
  InkBatch._([this._subscription]);

  final void Function(InkBatch, bool)? _subscription;
  List<StudyStroke> _added = const [];

  /// Empty during a replacement, which requires a fresh local projection.
  List<StudyStroke> get added => _added;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _subscription?.call(this, true);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) _subscription?.call(this, false);
  }

  void _publish(List<StudyStroke> rows) {
    final previous = _added;
    _added = rows;
    try {
      notifyListeners();
    } finally {
      _added = previous;
      // ChangeNotifier defers removals made by its own listeners.
      if (!hasListeners) _subscription?.call(this, false);
    }
  }
}

/// An append cannot change existing ink or card geometry. Source edits,
/// undo, visibility and erasure still invalidate the structural projection.
class InkChanges {
  final world = InkBatch._();
  final _papers = <String, Set<InkBatch>>{};
  VoidCallback? onCommit;

  @visibleForTesting
  int get activePapers => _papers.length;

  // A card can have a reader on the canvas and another in focus mode.
  // A dormant widget may reattach its old handle after another has mounted.
  InkBatch paper(String id) =>
      _papers[id]?.first ??
      InkBatch._((batch, active) {
        if (active) {
          (_papers[id] ??= {}).add(batch);
        } else {
          final listeners = _papers[id];
          if (listeners != null && listeners.remove(batch) && listeners.isEmpty) _papers.remove(id);
        }
      });

  void _publish(String id, List<StudyStroke> rows) {
    final papers = _papers[id];
    if (papers == null) return;
    for (final paper in papers.toList()) {
      paper._publish(rows);
    }
  }

  void invalidatePaper(String id) => _publish(id, const []);

  // Several cuts can arrive before one frame. A deleted last stroke no
  // longer has a spatial entry, so remember its owner before detaching it.
  final _erasedPapers = <String>{};
  bool _erasedWorld = false;

  void noteErase(StudyStroke stroke) {
    if (stroke.space != InkSpace.world) _erasedPapers.add(stroke.anchor);
    if (stroke.space != InkSpace.markdown) _erasedWorld = true;
  }

  bool flushErase() {
    final world = _erasedWorld;
    _erasedWorld = false;
    for (final id in _erasedPapers) {
      invalidatePaper(id);
    }
    _erasedPapers.clear();
    return world;
  }

  void append(List<StudyStroke> rows) {
    onCommit?.call();
    final stroke = rows.first;
    if (stroke.space != InkSpace.world) _publish(stroke.anchor, rows);
    // PDF pages without an embedded reader are projected into the world.
    if (stroke.space != InkSpace.markdown) world._publish(rows);
  }

  void dispose() {
    onCommit = null;
    world.dispose();
    for (final paper in _papers.values.expand((set) => set)) {
      paper.dispose();
    }
    _papers.clear();
  }
}
