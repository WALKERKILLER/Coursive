part of 'study_document.dart';

sealed class _UndoStep {
  _UndoStep([int? at]) : time = at ?? DateTime.now().microsecondsSinceEpoch;
  final int time;
}

class _ReceiptUndo extends _UndoStep {
  _ReceiptUndo(this.key, this.apply, int at) : super(at);
  final String key;
  final Future<void> Function() apply;
}

sealed class _DocumentUndo extends _UndoStep {
  _DocumentUndo inverse(StudyDocument d);
  void restore(StudyDocument d);
}

/// A link edit preserves both endpoint adjacency and the original paint slot.
class _ConnectionUndo extends _DocumentUndo {
  _ConnectionUndo.capture(StudyDocument d, this.id)
    : slot = d.connectionSlot(id),
      old = d.connectionById(id)?.copy();
  final String id;
  final int slot;
  final StudyConnection? old;
  @override
  _ConnectionUndo inverse(StudyDocument d) => _ConnectionUndo.capture(d, id);
  @override
  void restore(StudyDocument d) {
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
class _AppendUndo extends _DocumentUndo {
  _AppendUndo(this.start, this.tail, {this.cardStart, this.cards = const []});
  final int? cardStart;
  final List<StudyCard> cards;
  final int start;
  final List<StudyStroke> tail;
  @override
  _AppendUndo inverse(StudyDocument d) => _AppendUndo(
    start,
    d.strokes.sublist(start),
    cardStart: cardStart,
    cards: cardStart == null
        ? const []
        : d.cards.skip(cardStart!).map((c) => c.copy()).toList(),
  );
  @override
  void restore(StudyDocument d) {
    if (cardStart != null) {
      d.cards.replaceRange(
        cardStart!,
        d.cards.length,
        cards.map((c) => c.copy()),
      );
    }
    d.strokes.replaceRange(start, d.strokes.length, tail);
    d.changed();
  }
}

class _StudySnapshot extends _DocumentUndo {
  @override
  _StudySnapshot inverse(StudyDocument d) => _StudySnapshot(d);
  @override
  void restore(StudyDocument d) {
    d.layers = layers.map((a) => a.copy()).toList();
    d.cards = cards.map((a) => a.copy()).toList();
    d.strokes = strokes;
    d.connections = [for (final link in connections) link.copy()];
    if (!listEquals(pluginObjects, d.pluginObjects)) d.pluginRevision++;
    d.pluginObjects = List.of(pluginObjects);
    if (!d.layers.any((a) => a.id == d.activeLayer)) {
      d.activeLayer = d.layers.first.id;
    }
    d.changed();
  }

  _StudySnapshot(StudyDocument d)
    : layers = d.layers.map((a) => a.copy()).toList(),
      cards = d.cards.map((a) => a.copy()).toList(),
      connections = [for (final link in d.connections) link.copy()],
      strokes = d._committedInk.toList(),
      pluginObjects = List.of(d.pluginObjects);
  final List<StudyLayer> layers;
  final List<StudyCard> cards;
  final List<StudyStroke> strokes;
  final List<StudyConnection> connections;
  final List<StudyPluginObject> pluginObjects;
}

/// Selection geometry and immutable ink are the entire write set of a drag.
/// Keep unrelated card state and external receipt history out of this step.
class _TransformUndo extends _DocumentUndo {
  _TransformUndo(this.cards, this.ink);
  final List<StudyCard> cards;
  final List<StudyStroke> ink;

  @override
  _TransformUndo inverse(StudyDocument d) => _TransformUndo(
    [for (final source in cards) ?d.cardById(source.id)?.copy()],
    [for (final source in ink) ?d.strokeById(source.id)],
  );

  @override
  void restore(StudyDocument d) {
    for (final old in cards) {
      final c = d.cardById(old.id);
      if (c == null) continue;
      c.rect = old.rect;
      c.quarterTurns = old.quarterTurns;
      c.rotation = old.rotation;
      c.contentScale = old.contentScale;
      c.expandedH = old.expandedH;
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
class _EraseUndo extends _DocumentUndo {
  _EraseUndo(this._changes, [this._reverse = true]);
  final List<(int, List<StudyStroke>, List<StudyStroke>)> _changes;
  final bool _reverse;

  void apply(List<StudyStroke> ink) {
    final order = _reverse ? _changes.reversed : _changes;
    for (final (slot, before, after) in order) {
      final remove = _reverse ? after : before;
      ink.replaceRange(slot, slot + remove.length, _reverse ? before : after);
    }
  }

  @override
  _EraseUndo inverse(StudyDocument d) => _EraseUndo(_changes, !_reverse);

  @override
  void restore(StudyDocument d) {
    apply(d.strokes);
    d.changed();
  }
}
