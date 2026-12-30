import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:coursive/features/study_canvas/model/study_history.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/study_ink.dart' show sheet, stroke;

/// A batch that arrives [after] the last step on the canvas.
({List<String> undone}) _arrive(StudyDocument d, Duration after, {bool arrived = true}) {
  final undone = <String>[];
  final at = DateTime.now().add(after).microsecondsSinceEpoch;
  d.addReceiptUndo(
    'draft/one',
    at,
    () async {
      undone.add('one');
      d.receiptUndone('draft/one', null);
    },
    before: HistorySnapshot(d),
    arrived: arrived,
  );
  return (undone: undone);
}

void main() {
  test('the stroke goes first within 3 seconds, the batch first after that', () async {
    for (final (wait, strokeFirst) in [(const Duration(seconds: 2), true), (const Duration(seconds: 4), false)]) {
      final d = sheet()..addStroke(stroke('a'));
      final batch = _arrive(d, wait);
      await d.undo();
      expect(d.strokes.isEmpty, strokeFirst, reason: '$wait');
      expect(batch.undone, strokeFirst ? isEmpty : ['one'], reason: '$wait');
      await d.undo();
      expect(d.strokes, isEmpty);
      expect(batch.undone, ['one']);
      expect(d.canUndo, false);
    }
  });

  test('only one stroke goes first', () async {
    final d = sheet()
      ..addStroke(stroke('a'))
      ..addStroke(stroke('b'));
    final batch = _arrive(d, const Duration(seconds: 1));
    await d.undo();
    expect(d.strokes.map((s) => s.id), ['a']);
    await d.undo();
    expect(batch.undone, ['one']);
    expect(d.strokes.map((s) => s.id), ['a']);
    await d.undo();
    expect(d.strokes, isEmpty);
  });

  test('retracting an older batch never lets a positional undo remove another writer’s ink', () async {
    final d = sheet();
    _arrive(d, Duration.zero);
    d.addStroke(stroke('mine'));
    d.strokes.add(stroke('other'));
    d.receiptUndone('draft/one', null);
    await d.undo();
    expect(d.strokes.map((s) => s.id), ['mine', 'other']);
  });

  test('a fitted shape goes whole and comes back fitted', () async {
    final d = sheet(), raw = stroke('raw');
    d.addStroke(raw, fitted: raw.withPoints([raw.points.first, raw.points.last]));
    final batch = _arrive(d, const Duration(seconds: 1));
    await d.undo();
    expect(d.strokes, isEmpty);
    d.redo();
    expect(d.strokes.single.points, hasLength(2));
    await d.undo();
    expect(d.strokes, isEmpty);
    await d.undo();
    expect(batch.undone, ['one']);
    expect(d.canUndo, false);
  });

  test('other changes and changes the learner accepted keep the order by time', () async {
    final accepted = sheet()..addStroke(stroke('a'));
    final one = _arrive(accepted, const Duration(seconds: 1), arrived: false);
    await accepted.undo();
    expect(one.undone, ['one']);
    expect(accepted.strokes, hasLength(1));

    final edited = sheet()..addStroke(stroke('a'));
    edited.checkpoint();
    edited.changed();
    final two = _arrive(edited, const Duration(seconds: 1));
    await edited.undo();
    expect(two.undone, ['one']);
    expect(edited.strokes, hasLength(1));
  });
}
