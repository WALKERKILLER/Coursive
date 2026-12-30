import 'package:flutter/foundation.dart';

import 'study_card.dart';
import 'study_content.dart';
import 'study_document_format.dart' show cardRow;
import 'study_history.dart' show HistorySnapshot, PatchUndo;
import 'study_history_target.dart';
import 'study_ink.dart';
import 'study_plugin_objects.dart';

bool sameJson(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final MapEntry(:key, :value) in a.entries) {
      if (!b.containsKey(key) || !sameJson(value, b[key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!sameJson(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

bool sameCard(StudyCard a, StudyCard b) => identical(a, b) || sameJson(cardRow(a), cardRow(b));
bool sameLink(StudyConnection a, StudyConnection b) => identical(a, b) || sameJson(a.json(), b.json());
bool samePlugin(StudyPluginObject a, StudyPluginObject b) => identical(a, b) || sameJson(a.json(), b.json());

/// Strokes hold most of a document, so compare samples without encoding them.
bool sameStroke(StudyStroke a, StudyStroke b) {
  if (identical(a, b)) return true;
  if (a.id != b.id ||
      a.layer != b.layer ||
      a.tool != b.tool ||
      a.anchor != b.anchor ||
      a.gesture != b.gesture ||
      a.page != b.page ||
      a.space != b.space ||
      a.color != b.color ||
      a.width != b.width ||
      a.points.length != b.points.length ||
      !sameJson(a.brush?.json(), b.brush?.json())) {
    return false;
  }
  if (identical(a.points, b.points)) return true;
  for (var i = 0; i < a.points.length; i++) {
    if (a.points[i].p != b.points[i].p || a.points[i].pressure != b.points[i].pressure) return false;
  }
  return true;
}

/// Both sides changed the same thing, so a person has to choose.
class MergeOverlap implements Exception {
  const MergeOverlap();
}

/// One ordered collection of a document, merged by ID. A row equal on both
/// sides keeps its local instance and everything on screen that hangs off it.
class MergedRows<T> {
  MergedRows._(this.rows, this.changed);
  final List<T> rows;

  /// IDs whose row was added, replaced or removed in the local document.
  final Set<String> changed;

  /// [base] is the state both sides started from. Without local edits it is
  /// null and the incoming rows win.
  factory MergedRows(
    List<T> local,
    List<T>? base,
    List<T> incoming, {
    required String Function(T) id,
    required bool Function(T, T) same,
    T Function(T local, T base, T incoming)? combine,
  }) {
    final mine = {for (final row in local) id(row): row};
    final theirs = {for (final row in incoming) id(row): row};
    final before = base == null ? mine : {for (final row in base) id(row): row};
    final merged = <String, T>{};
    final changed = <String>{};

    T? resolve(String key) {
      final l = mine[key], r = theirs[key], b = before[key];
      if (l != null && r != null && same(l, r)) return l;
      if (base == null) return r;
      final unchangedHere = l == null ? b == null : b != null && same(l, b);
      if (unchangedHere) return r;
      final unchangedThere = r == null ? b == null : b != null && same(r, b);
      if (unchangedThere) return l;
      if (l == null || r == null || b == null || combine == null) throw const MergeOverlap();
      return combine(l, b, r);
    }

    for (final key in {...mine.keys, ...theirs.keys}) {
      final row = resolve(key);
      if (row != null) merged[key] = row;
      if (!identical(row, mine[key])) changed.add(key);
    }
    // Paint order follows whichever side rearranged it. New rows of the other
    // side go on top.
    final shared = {
      for (final key in before.keys)
        if (mine.containsKey(key) && theirs.containsKey(key)) key,
    };
    final reordered =
        base != null &&
        !listEquals(mine.keys.where(shared.contains).toList(), before.keys.where(shared.contains).toList());
    final first = reordered ? mine.keys : theirs.keys, second = reordered ? theirs.keys : mine.keys;
    final order = {...first.where(merged.containsKey), ...second.where(merged.containsKey)};
    return MergedRows._([for (final key in order) merged[key] as T], changed);
  }
}

/// Combines edits to different fields of one card, such as a move here and a
/// new text there.
StudyCard combineCard(StudyCard local, StudyCard base, StudyCard incoming) {
  final l = cardRow(local), b = cardRow(base), r = cardRow(incoming);
  // Left and width describe one frame. Mixing them would draw a third one.
  const frame = {'x', 'y', 'w', 'h', 'expanded_h', 'collapsed'};
  bool moved(Map<String, dynamic> row) => frame.any((key) => !sameJson(row[key], b[key]));
  if (moved(l) && moved(r) && frame.any((key) => !sameJson(l[key], r[key]))) throw const MergeOverlap();
  for (final key in {...l.keys, ...b.keys, ...r.keys}) {
    if (sameJson(r[key], b[key]) || sameJson(l[key], r[key])) continue;
    if (!sameJson(l[key], b[key])) throw const MergeOverlap();
    if (r.containsKey(key)) {
      l[key] = r[key];
    } else {
      l.remove(key);
    }
  }
  return StudyCard.fromJson(l);
}

/// Replaces only the rows that differ, so an index keeps its other entries.
void applyRows<T>(List<T> target, List<T> next, String Function(T) id) {
  final ids = {for (final row in next) id(row)};
  if (target.any((row) => !ids.contains(id(row)))) target.removeWhere((row) => !ids.contains(id(row)));
  var kept = 0;
  while (kept < target.length && id(target[kept]) == id(next[kept])) {
    if (!identical(target[kept], next[kept])) target[kept] = next[kept];
    kept++;
  }
  if (kept < target.length || kept < next.length) {
    target.replaceRange(kept, target.length, next.sublist(kept));
  }
}

/// Whether two states hold the same content, ignoring the strokes in [without].
bool sameContent(HistorySnapshot a, HistorySnapshot b, {Set<String> without = const {}}) {
  bool same<T>(Iterable<T> x, Iterable<T> y, bool Function(T, T) equal) {
    final i = x.iterator, j = y.iterator;
    while (i.moveNext()) {
      if (!j.moveNext() || !equal(i.current, j.current)) return false;
    }
    return !j.moveNext();
  }

  Iterable<StudyStroke> ink(HistorySnapshot s) => s.strokes.where((stroke) => !without.contains(stroke.id));
  return same(a.layers, b.layers, (x, y) => sameJson(x.json(), y.json())) &&
      same(a.cards, b.cards, sameCard) &&
      same(a.connections, b.connections, sameLink) &&
      same(a.pluginObjects, b.pluginObjects, samePlugin) &&
      same(ink(a), ink(b), sameStroke);
}

/// The incoming document worked into the open one, before anything changes.
class DocumentMerge {
  /// Throws [MergeOverlap] when both sides changed the same thing. Pass
  /// [base], the last state both sides had, only if the open document has
  /// edits that are not saved yet.
  factory DocumentMerge(StudyHistoryTarget open, StudyHistoryTarget incoming, HistorySnapshot? base) {
    final layers = MergedRows(
      open.layers,
      base?.layers,
      incoming.layers,
      id: (l) => l.id,
      same: (a, b) => sameJson(a.json(), b.json()),
    );
    final cards = MergedRows(
      open.cards,
      base?.cards,
      incoming.cards,
      id: (c) => c.id,
      same: sameCard,
      combine: combineCard,
    );
    final ink = MergedRows(open.committedInk, base?.strokes, incoming.strokes, id: (s) => s.id, same: sameStroke);
    final plugins = MergedRows(
      open.pluginObjects,
      base?.pluginObjects,
      incoming.pluginObjects,
      id: (o) => o.id,
      same: samePlugin,
    );
    final links = MergedRows(
      open.connections,
      base?.connections,
      incoming.connections,
      id: (e) => e.id,
      same: sameLink,
    );
    final layerIds = {for (final layer in layers.rows) layer.id};
    final cardIds = {for (final card in cards.rows) card.id};
    final ends = {...cardIds, for (final s in ink.rows) s.id, for (final o in plugins.rows) o.id};
    // One side removed what the other side built on.
    if (cards.rows.any((c) => !layerIds.contains(c.layer)) ||
        ink.rows.any(
          (s) => !layerIds.contains(s.layer) || s.anchor.isNotEmpty && _lost(s.anchor, cardIds, open, incoming),
        ) ||
        links.rows.any((e) => _lost(e.from, ends, open, incoming) || _lost(e.to, ends, open, incoming))) {
      throw const MergeOverlap();
    }
    return DocumentMerge._(open, incoming, layers, cards, ink, plugins, links);
  }
  DocumentMerge._(this._open, this._incoming, this._layers, this._cards, this._ink, this._plugins, this._links);

  static bool _lost(String id, Set<String> kept, StudyHistoryTarget a, StudyHistoryTarget b) =>
      !kept.contains(id) &&
      (a.cardById(id) != null || b.cardById(id) != null || a.strokeById(id) != null || b.strokeById(id) != null);

  final StudyHistoryTarget _open, _incoming;
  final MergedRows<StudyLayer> _layers;
  final MergedRows<StudyCard> _cards;
  final MergedRows<StudyStroke> _ink;
  final MergedRows<StudyPluginObject> _plugins;
  final MergedRows<StudyConnection> _links;

  Set<String> get cards => _cards.changed;
  Set<String> get ink => _ink.changed;
  int get objects => _cards.rows.length + _plugins.rows.length;

  /// Undoes the merge itself, by ID.
  PatchUndo inverse() => PatchUndo.capture(_open, cards: _cards.changed, ink: _ink.changed, links: _links.changed);

  void apply() {
    if (_layers.changed.isNotEmpty) {
      _open.layers = [for (final layer in _layers.rows) layer.copy()];
      if (!_open.layers.any((l) => l.id == _open.activeLayer)) _open.activeLayer = _open.layers.first.id;
    }
    for (final card in _cards.rows) {
      final previous = _open.cardById(card.id);
      // A linked note is saved without its text. Keep showing it until the
      // note is read again.
      if (previous != null && !identical(previous, card) && card.linkedNote && card.documentId == previous.documentId) {
        card.text = previous.text;
      }
    }
    applyRows(_open.cards, _cards.rows, (c) => c.id);
    if (_plugins.changed.isNotEmpty) {
      applyRows(_open.pluginObjects, _plugins.rows, (o) => o.id);
      _open.pluginRevision++;
    }
    applyRows(_open.strokes, _ink.rows, (s) => s.id);
    applyRows(_open.connections, _links.rows, (e) => e.id);
    if (_incoming.review.saved.isNotEmpty || _open.review.saved.isNotEmpty) {
      final groups = {for (final g in _incoming.review.saved) g.id: g};
      _open.review.saved = [...groups.values, ..._open.review.saved.where((g) => !groups.containsKey(g.id))];
    }
  }
}
