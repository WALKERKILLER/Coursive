import 'dart:async';

import 'package:flutter/foundation.dart';

import 'study_card.dart';
import 'study_content.dart';
import 'study_history_target.dart';
import 'study_ink.dart';
import 'ink_beautify.dart';
import 'study_plugin_objects.dart';

sealed class UndoStep {
  UndoStep([int? at]) : time = at ?? DateTime.now().microsecondsSinceEpoch;
  final int time;
}

class ReceiptUndo extends UndoStep {
  ReceiptUndo(this.key, this.apply, int at, {this.before, this.arrived = false}) : super(at);
  final String key;

  /// The change came by itself, not from the learner's own press.
  final bool arrived;
  final Future<void> Function() apply;

  /// The canvas as it was before the change. Earlier steps stay usable only
  /// if undoing the change brings this back.
  final HistorySnapshot? before;

  /// Strokes finished just before the change and undone ahead of it.
  final undoneInk = <String>{};
}

sealed class DocumentUndo extends UndoStep {
  DocumentUndo inverse(StudyHistoryTarget d);
  void restore(StudyHistoryTarget d);
}

/// A link edit preserves both endpoint adjacency and the original paint slot.
class ConnectionUndo extends DocumentUndo {
  ConnectionUndo.capture(StudyHistoryTarget d, this.id)
    : slot = d.connectionSlot(id),
      old = d.connectionById(id)?.copy();
  final String id;
  final int slot;
  final StudyConnection? old;
  @override
  ConnectionUndo inverse(StudyHistoryTarget d) => ConnectionUndo.capture(d, id);
  @override
  void restore(StudyHistoryTarget d) {
    final current = d.connectionSlot(id);
    if (old == null) {
      if (current >= 0) d.connections.removeAt(current);
    } else if (current < 0) {
      d.connections.insert(slot.clamp(0, d.connections.length), old!.copy());
    } else {
      d.connections[current] = old!.copy();
    }
    d.changed();
  }
}

/// Ink, fitted shapes and duplicated groups only replace the corresponding tails.
class AppendUndo extends DocumentUndo {
  AppendUndo(this.start, this.tail, {this.cardStart, this.cards = const [], this.gesture});

  /// The pen contact this step added, if it was one.
  final String? gesture;
  final int? cardStart;
  final List<StudyCard> cards;
  final int start;
  final List<StudyStroke> tail;
  @override
  AppendUndo inverse(StudyHistoryTarget d) => AppendUndo(
    start,
    d.strokes.sublist(start),
    cardStart: cardStart,
    cards: cardStart == null ? const [] : d.cards.skip(cardStart!).map((c) => c.copy()).toList(),
  );
  @override
  void restore(StudyHistoryTarget d) {
    if (cardStart != null) {
      d.cards.replaceRange(cardStart!, d.cards.length, cards.map((c) => c.copy()));
    }
    d.strokes.replaceRange(start, d.strokes.length, tail);
    d.changed();
  }
}

class HistorySnapshot extends DocumentUndo {
  @override
  HistorySnapshot inverse(StudyHistoryTarget d) => HistorySnapshot(d);
  @override
  void restore(StudyHistoryTarget d) {
    d.layers = layers.map((a) => a.copy()).toList();
    d.cards = cards.map((a) => a.copy()).toList();
    d.strokes = strokes;
    d.review.saved = groups;
    d.connections = [for (final link in connections) link.copy()];
    if (!listEquals(pluginObjects, d.pluginObjects)) d.pluginRevision++;
    d.pluginObjects = List.of(pluginObjects);
    if (!d.layers.any((a) => a.id == d.activeLayer)) {
      d.activeLayer = d.layers.first.id;
    }
    d.changed();
  }

  final List<InkBeautifyGroup> groups;
  HistorySnapshot(StudyHistoryTarget d)
    : groups = d.review.saved,
      layers = d.layers.map((a) => a.copy()).toList(),
      cards = d.cards.map((a) => a.copy()).toList(),
      connections = [for (final link in d.connections) link.copy()],
      strokes = d.committedInk.toList(),
      pluginObjects = List.of(d.pluginObjects);
  final List<StudyLayer> layers;
  final List<StudyCard> cards;
  final List<StudyStroke> strokes;
  final List<StudyConnection> connections;
  final List<StudyPluginObject> pluginObjects;
}

/// The former state of named cards, strokes and connections. It names them by
/// ID, so ink and cards added since stay where they are.
class PatchUndo extends DocumentUndo {
  PatchUndo.capture(
    StudyHistoryTarget d, {
    Iterable<String> cards = const [],
    Iterable<String> ink = const [],
    Iterable<String> links = const [],
  }) : _groups = d.review.saved,
       _cards = {for (final id in cards) id: (d.cards.indexWhere((c) => c.id == id), d.cardById(id)?.copy())},
       _ink = {for (final id in ink) id: (d.strokeSlot(id), d.strokeById(id))},
       _links = {for (final id in links) id: (d.connectionSlot(id), d.connectionById(id)?.copy())};

  final List<InkBeautifyGroup> _groups;
  final Map<String, (int, StudyCard?)> _cards;
  final Map<String, (int, StudyStroke?)> _ink;
  final Map<String, (int, StudyConnection?)> _links;
  bool get isEmpty => _cards.isEmpty && _ink.isEmpty && _links.isEmpty;

  @override
  PatchUndo inverse(StudyHistoryTarget d) =>
      PatchUndo.capture(d, cards: _cards.keys, ink: _ink.keys, links: _links.keys);

  static void _put<T>(List<T> rows, Map<String, (int, T?)> old, String Function(T) id) {
    if (old.isEmpty) return;
    rows.removeWhere((row) => old.containsKey(id(row)));
    final back = [
      for (final (slot, row) in old.values)
        if (row != null) (slot, row),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    for (final (slot, row) in back) {
      rows.insert(slot.clamp(0, rows.length), row);
    }
  }

  @override
  void restore(StudyHistoryTarget d) {
    _put(d.cards, {for (final e in _cards.entries) e.key: (e.value.$1, e.value.$2?.copy())}, (c) => c.id);
    _put(d.strokes, _ink, (s) => s.id);
    _put(d.connections, {for (final e in _links.entries) e.key: (e.value.$1, e.value.$2?.copy())}, (e) => e.id);
    d.review.saved = _groups;
    d.changed();
  }
}

/// The preview needs the same geometry and aside rules as the real card.
/// Never retain reader payloads, PDF glyph maps or answers in a transform.
StudyCard captureTransform(StudyCard card) =>
    StudyCard(
        id: card.id,
        type: card.type,
        layer: card.layer,
        rect: card.rect,
        generation: card.generation,
        rotation: card.rotation,
        quarterTurns: card.quarterTurns,
        contentScale: card.contentScale,
        expandedH: card.expandedH,
        collapsed: card.collapsed,
        positionLocked: card.positionLocked,
      )
      ..unfoldedLayoutWidth = card.unfoldedLayoutWidth
      ..settledPlacement = card.settledPlacement;

/// Selection geometry and immutable ink are the entire write set of a drag.
/// Keep unrelated card state and external receipt history out of this step.
class TransformUndo extends DocumentUndo {
  TransformUndo(this.cards, this.ink);
  final List<StudyCard> cards;
  final List<StudyStroke> ink;

  bool sameTargets(List<StudyCard> nextCards, List<StudyStroke> nextInk) {
    if (cards.length != nextCards.length || ink.length != nextInk.length) return false;
    for (int i = 0; i < cards.length; i++) {
      if (cards[i].id != nextCards[i].id) return false;
    }
    for (int i = 0; i < ink.length; i++) {
      if (ink[i].id != nextInk[i].id) return false;
    }
    return true;
  }

  @override
  TransformUndo inverse(StudyHistoryTarget d) => TransformUndo(
    [
      for (final source in cards)
        if (d.cardById(source.id) case final card?) captureTransform(card),
    ],
    [for (final source in ink) ?d.strokeById(source.id)],
  );

  @override
  void restore(StudyHistoryTarget d) {
    for (final old in cards) {
      final c = d.cardById(old.id);
      if (c == null) continue;
      c.rect = old.rect;
      c.quarterTurns = old.quarterTurns;
      c.rotation = old.rotation;
      c.contentScale = old.contentScale;
      c.expandedH = old.expandedH;
      c.settledPlacement = old.settledPlacement;
    }
    for (final old in ink) {
      final slot = d.strokeSlot(old.id);
      if (slot >= 0) d.strokes[slot] = old;
    }
    d.changed();
  }
}

/// One ordered journal per contact. Each cut affects only the slots it hits.
/// Replay in reverse slot/time order, including cuts through earlier fragments.
class EraseUndo extends DocumentUndo {
  EraseUndo(this.changes, [this._reverse = true, this.groups = const []]);
  final List<InkBeautifyGroup> groups;
  final List<(int, List<StudyStroke>, List<StudyStroke>)> changes;
  final bool _reverse;

  void apply(List<StudyStroke> ink) {
    final order = _reverse ? changes.reversed : changes;
    for (final (slot, before, after) in order) {
      final remove = _reverse ? after : before;
      ink.replaceRange(slot, slot + remove.length, _reverse ? before : after);
    }
  }

  @override
  EraseUndo inverse(StudyHistoryTarget d) => EraseUndo(changes, !_reverse, d.review.saved);

  @override
  void restore(StudyHistoryTarget d) {
    apply(d.strokes);
    d.review.saved = groups;
    d.changed();
  }
}
