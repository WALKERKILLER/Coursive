import 'dart:async';

import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/study_canvas.dart' as fixture;
import 'support/study_ink.dart' show sheet, stroke;

/// Undoes batches like `canvas.UndoDeskChanges`: a card that was changed since
/// is kept and named.
class _Desk extends fixture.DelayedCanvasSaveApi {
  _Desk(super.doc);
  final batches = <String, (List<Map<String, dynamic>>, List<Map<String, dynamic>>)>{};

  void apply(String task, {List<Map<String, dynamic>> set = const []}) {
    final cards = rows('objects');
    final before = [
      for (final next in set)
        if (cards.where((c) => c['id'] == next['id']).firstOrNull case final old?) {...old},
    ];
    for (final next in set) {
      final at = cards.indexWhere((c) => c['id'] == next['id']);
      if (at < 0) {
        cards.add(StudyCard.fromJson(next).json());
      } else {
        cards[at].addAll(next);
      }
    }
    batches[task] = (set, before);
    decide(task, 'accepted', {'objects': cards});
    announce(task, 'accepted');
  }

  void announce(String task, String state) => syncEvents.add({
    'type': 'desk_changed',
    'data': {'kind': 'lecture', 'id': 'fixture', 'task': task, 'state': state},
  });

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async =>
      path.endsWith('/drafts') || path.endsWith('/folder-undo') ? <dynamic>[] : super.get(path, query);

  @override
  Future<dynamic> post(String path, [Object? body, Duration? timeout]) async {
    if (!path.endsWith('/undone')) return super.post(path, body, timeout);
    final task = path.split('/').reversed.elementAt(1);
    final (set, before) = batches[task]!;
    final cards = rows('objects'), retained = <String>[];
    for (final next in set) {
      final at = cards.indexWhere((c) => c['id'] == next['id']);
      if (at < 0) continue;
      if (next.entries.any((e) => cards[at][e.key] != e.value)) {
        retained.add(next['id'] as String);
        continue;
      }
      final old = before.where((c) => c['id'] == next['id']).firstOrNull;
      if (old == null) {
        cards.removeAt(at);
      } else {
        cards[at] = old;
      }
    }
    decide(task, 'undone', {'objects': cards});
    return {'state': 'undone', 'retained': retained};
  }
}

Map<String, dynamic> _card(String id, {double x = 60, double y = 500, String text = '正文'}) => {
  'id': id,
  'type': 'text',
  'layer': 'main',
  'x': x,
  'y': y,
  'w': 300.0,
  'h': 180.0,
  'title': id,
  'text': text,
  'format': 'markdown',
};

Future<(_Desk, GlobalKey<StudyCanvasState>)> _open(WidgetTester t, StudyDocument d) async {
  final api = _Desk({...d.json(), 'base_hash': 'first'});
  return (api, await fixture.open(t, api));
}

Future<void> _tapUndo(WidgetTester t, [String label = '撤销']) async {
  await t.tap(find.byTooltip(label).first);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('a batch keeps the document, camera, selection and untouched cards', (t) async {
    final d = sheet()..cards.addAll([StudyCard.fromJson(_card('a')), StudyCard.fromJson(_card('b', x: 420))]);
    final (api, key) = await _open(t, d);
    final open = key.currentState!.document!;
    final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
    await t.tapAt(origin + const Offset(120, 518));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('study-resize-handle-2')), findsOneWidget);
    final camera = open.camera = const Offset(-12, 8);
    final a = open.cardById('a'), b = open.cardById('b');
    api.apply(
      'one',
      set: [
        _card('b', x: 420, text: '助手改过'),
        _card('c', x: 780),
      ],
    );
    await t.pumpAndSettle();
    expect(key.currentState!.document, same(open));
    expect(open.camera, camera);
    expect(open.cardById('a'), same(a));
    expect(open.cardById('b'), isNot(same(b)));
    expect(open.cardById('b')!.text, '助手改过');
    expect(open.cards.map((c) => c.id), ['a', 'b', 'c']);
    expect(find.byKey(const ValueKey('study-resize-handle-2')), findsOneWidget);
    expect(api.saveAttempts, 0, reason: 'showing a batch is not an edit');
    await _tapUndo(t);
    expect(open.cards.map((c) => c.id), ['a', 'b']);
    expect(open.cardById('b')!.text, '正文');
    expect(open.cardById('a'), same(a));
    expect(open.canUndo, false);
    await _tapUndo(t, '重做');
    expect(open.cards.map((c) => c.id), ['a', 'b', 'c']);
    expect(open.cardById('b')!.text, '助手改过');
    await _tapUndo(t);
    expect(open.cards.map((c) => c.id), ['a', 'b']);
    await key.currentState!.flush();
    expect((api.doc['objects'] as List).map((c) => c['id']), ['a', 'b']);
    await fixture.close(t);
  });

  testWidgets('ink that is not saved yet joins the batch without a version choice', (t) async {
    final (api, key) = await _open(t, sheet()..cards.add(StudyCard.fromJson(_card('a'))));
    final open = key.currentState!.document!;
    open.addStroke(stroke('fresh'));
    api.apply('one', set: [_card('b', x: 420)]);
    await t.pumpAndSettle();
    expect(find.text('保留本机'), findsNothing);
    expect(open.strokes.single.id, 'fresh');
    expect(open.cardById('b'), isNotNull);
    await key.currentState!.flush();
    expect((api.doc['strokes'] as List).single['id'], 'fresh');
    expect((api.doc['objects'] as List).map((c) => c['id']), ['a', 'b']);
    await fixture.close(t);
  });

  testWidgets('a save that crosses a batch is sent again on top of it', (t) async {
    final (api, key) = await _open(t, sheet()..cards.add(StudyCard.fromJson(_card('a'))));
    final open = key.currentState!.document!;
    final write = api.nextWrite = Completer<void>();
    open.addStroke(stroke('crossing'));
    await t.pump(const Duration(milliseconds: 300));
    expect(api.saveAttempts, 1);
    api.apply('one', set: [_card('b', x: 420)]);
    // The next stroke starts before the rejected save returns.
    final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
    await t.tap(find.byKey(const ValueKey('study-tool-pen')));
    await t.pump();
    final pen = await t.startGesture(origin + const Offset(700, 200), kind: PointerDeviceKind.stylus);
    write.complete();
    for (var i = 0; i < 12; i++) {
      await pen.moveBy(const Offset(6, 1));
      await t.pump(const Duration(milliseconds: 30));
    }
    expect(open.cardById('b'), isNull, reason: 'the canvas changed under a stroke in progress');
    await pen.up();
    await t.pumpAndSettle();
    await key.currentState!.flush();
    expect(find.text('保留本机'), findsNothing);
    expect(open.cardById('b'), isNotNull);
    expect((api.doc['strokes'] as List).length, open.strokes.length);
    expect(open.strokes.map((s) => s.gesture).toSet(), hasLength(2));
    await fixture.close(t);
  });

  testWidgets('undoing a batch keeps later ink and an edited card', (t) async {
    final (api, key) = await _open(t, sheet()..cards.add(StudyCard.fromJson(_card('a'))));
    final open = key.currentState!.document!;
    api.apply('one', set: [_card('b', x: 420), _card('c', x: 780)]);
    await t.pumpAndSettle();
    open.addStroke(stroke('later'));
    open.checkpoint();
    open.cardById('b')!.text = '我改过';
    open.changed();
    await key.currentState!.flush();
    // The history dialog and an external client can undo a batch that is not
    // the newest step.
    final receipt = await api.post('/api/desk/lecture/fixture/drafts/one/undone', {}) as Map;
    expect(receipt['retained'], ['b']);
    api.announce('one', 'undone');
    await t.pumpAndSettle();
    expect(open.cards.map((c) => c.id), ['a', 'b']);
    expect(open.cardById('b')!.text, '我改过');
    expect(open.strokes.single.id, 'later');
    await fixture.close(t);
  });

  /// Writes one stroke with the pen, as the learner does.
  Future<void> write(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('study-tool-pen')));
    await t.pump();
    final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
    final pen = await t.startGesture(origin + const Offset(700, 200), kind: PointerDeviceKind.stylus);
    for (var i = 0; i < 8; i++) {
      await pen.moveBy(const Offset(6, 1));
      await t.pump(const Duration(milliseconds: 16));
    }
    await pen.up();
    await t.pump();
  }

  testWidgets('undo takes a stroke written just before a batch arrived first, then the batch', (t) async {
    final (api, key) = await _open(t, sheet()..cards.add(StudyCard.fromJson(_card('a'))));
    final open = key.currentState!.document!..addStroke(stroke('old'));
    await write(t);
    final fresh = open.strokes.last;
    api.apply(
      'one',
      set: [
        _card('a', text: '助手改过'),
        _card('b', x: 420),
      ],
    );
    await t.pumpAndSettle();
    expect(open.cards.map((c) => c.id), ['a', 'b']);
    await _tapUndo(t);
    expect(open.strokes.map((s) => s.id), ['old']);
    expect(open.cards.map((c) => c.id), ['a', 'b'], reason: 'the batch stays');
    await _tapUndo(t);
    expect(open.cards.map((c) => c.id), ['a']);
    expect(open.cardById('a')!.text, '正文');
    expect(open.strokes.map((s) => s.id), ['old']);
    await _tapUndo(t, '重做');
    expect(open.cards.map((c) => c.id), ['a', 'b']);
    expect(open.strokes.map((s) => s.id), ['old']);
    await _tapUndo(t, '重做');
    expect(open.strokes.map((s) => s.id), ['old', fresh.id]);
    expect(open.canRedo, false);
    await _tapUndo(t);
    expect(open.strokes.map((s) => s.id), ['old']);
    await _tapUndo(t);
    expect(open.cards.map((c) => c.id), ['a']);
    await _tapUndo(t);
    expect(open.strokes, isEmpty);
    expect(open.canUndo, false);
    await key.currentState!.flush();
    expect(api.doc['strokes'], isEmpty);
    await fixture.close(t);
  });

  testWidgets('typing stays when the assistant changes the same card', (t) async {
    final (api, key) = await _open(t, sheet()..cards.add(StudyCard.fromJson(_card('a', y: 200))));
    final open = key.currentState!.document!;
    final frame = find.byKey(const ValueKey('study-card/a'));
    await t.tap(find.descendant(of: frame, matching: find.byTooltip(l10n.studyCardMore)));
    await t.pumpAndSettle();
    await t.tap(find.text(l10n.studyEditMarkdown).hitTestable());
    await t.pumpAndSettle();
    final field = find.byKey(const ValueKey('study-inline-text'));
    await t.enterText(field, '我正在写');
    api.apply('one', set: [_card('a', y: 200, text: '助手写的')]);
    await t.pumpAndSettle();
    expect(t.widget<TextField>(field).controller!.text, '我正在写');
    expect(open.cardById('a')!.text, '助手写的');
    expect(find.text('这张卡片已在别处更改，你输入的内容已保留。'), findsOneWidget);
    await t.tap(find.text('用我的内容'));
    await t.pumpAndSettle();
    expect(field, findsNothing);
    expect(open.cardById('a')!.text, '我正在写');
    await _tapUndo(t);
    expect(open.cardById('a')!.text, '助手写的');
    await fixture.close(t);
  });

  testWidgets('an unsaved edit of the text a batch rewrites still asks', (t) async {
    final (api, key) = await _open(t, sheet()..cards.add(StudyCard.fromJson(_card('a'))));
    final open = key.currentState!.document!;
    open.cardById('a')!.text = '我改的';
    open.changed();
    api.apply('one', set: [_card('a', text: '助手改的')]);
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    expect(find.text('保留本机'), findsOneWidget);
    expect(open.cardById('a')!.text, '我改的');
    await fixture.close(t);
  });

  testWidgets('20 of 500 cards change: only their text is laid out again, and a stroke goes on', (t) async {
    final d = sheet()
      ..zoom = .25
      ..cards.addAll([
        for (var i = 0; i < 500; i++)
          StudyCard.fromJson(_card('c$i', x: 40 + (i % 25) * 340, y: 40 + (i ~/ 25) * 220, text: '第 $i 张')),
      ]);
    final (api, key) = await _open(t, d);
    final open = key.currentState!.document!;
    final cards = {for (final c in open.cards) c.id: c};
    await t.tap(find.byKey(const ValueKey('study-tool-pen')));
    await t.pumpAndSettle();
    final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
    final pen = await t.startGesture(origin + const Offset(900, 700), kind: PointerDeviceKind.stylus);
    api.apply(
      'one',
      set: [for (var i = 0; i < 20; i++) _card('c$i', x: 40 + i * 340, y: 40, text: '改过 $i')],
    );
    for (var i = 0; i < 10; i++) {
      await pen.moveBy(const Offset(8, 2));
      await t.pump(const Duration(milliseconds: 40));
    }
    expect(open.cardById('c0'), same(cards['c0']));
    final painted = <String>{};
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    debugOnRebuildDirtyWidget = (element, _) {
      // What Text.rich builds inside a selection area: rebuilt only when its text is.
      if ('${element.widget.runtimeType}' != '_RichText') return;
      element.visitAncestorElements((parent) {
        if (parent.widget.key case ValueKey<String>(:final value) when value.startsWith('study-card/')) {
          painted.add(value.substring('study-card/'.length));
          return false;
        }
        return true;
      });
    };
    await pen.up();
    await t.pumpAndSettle();
    debugOnRebuildDirtyWidget = null;
    expect(open.strokes, hasLength(1));
    expect(open.strokes.single.points.length, greaterThan(5));
    final replaced = {
      for (final c in open.cards)
        if (!identical(c, cards[c.id])) c.id,
    };
    expect(replaced, {for (var i = 0; i < 20; i++) 'c$i'});
    expect(painted, replaced);
    await fixture.close(t);
  });
}
