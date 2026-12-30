import 'dart:async';

import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/desk_capture.dart';
import 'support/study_canvas.dart' as fixture;
import 'support/study_ink.dart' show sheet, stroke;

/// Undoes batches like `canvas.UndoDeskChanges`: a card that was changed since
/// is kept and named.
class _Desk extends fixture.DelayedCanvasSaveApi {
  _Desk(super.doc);
  final batches = <String, (List<Map<String, dynamic>>, List<Map<String, dynamic>>)>{};
  final requests = <String>[];
  Completer<void>? undoDelay;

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
  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    if (path.endsWith('/folder-undo')) return [];
    if (!path.endsWith('/drafts')) return super.get(path, query);
    return [
      for (final decision in rows('desk_decisions').reversed)
        if (batches[decision['id']] case (final set, final before))
          {
            'id': decision['id'],
            'decision': decision,
            'operations': [
              for (final card in set)
                {'id': card['id'], 'op': before.any((c) => c['id'] == card['id']) ? 'update' : 'add'},
            ],
          },
    ];
  }

  @override
  Future<dynamic> post(String path, [Object? body, Duration? timeout]) async {
    if (!path.endsWith('/undone')) return super.post(path, body, timeout);
    requests.add(path);
    await undoDelay?.future;
    final task = path.split('/').reversed.elementAt(1);
    final (set, before) = batches[task]!;
    final cards = rows('objects'), retained = <String>[];
    for (final next in set) {
      final at = cards.indexWhere((c) => c['id'] == next['id']);
      if (at < 0) continue;
      if (next.entries.any((e) => cards[at][e.key] != e.value) ||
          rows('strokes').any((s) => s['anchor'] == next['id'])) {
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
  testWidgets('the selected card retracts its batch and leaves later and in-flight pen contacts intact', (t) async {
    await loadDeskCaptureFonts(t);
    final capture = GlobalKey();
    Map<String, dynamic> card(String id, double x, String title, String text) => {
      ..._card(id, x: x, y: 310, text: text),
      'title': title,
      'paper_width': 300.0,
    };
    final note = card('note', 110, '课堂笔记', '能量如何在系统中转移？');
    final api = _Desk({
      ...sheet().json(),
      'base_hash': 'first',
      'objects': [note],
    });
    final key = await fixture.open(t, api, capture: capture);
    t.view.physicalSize = const Size(1280, 800);
    await t.pumpAndSettle();
    final open = key.currentState!.document!;
    api.apply(
      'summary',
      set: [
        card('energy', 490, '能量守恒', '**核心结论**\n\n在孤立系统中，能量可以转化，总量保持不变。'),
        card('quiz', 870, '思考题', '小球从高处落下时，重力势能和动能分别如何变化？'),
      ],
    );
    await t.pumpAndSettle();
    // A newer batch edits the learner's own card. It did not create it.
    api.apply(
      'edit',
      set: [
        {...note, 'text': '能量如何在系统中转移？\n\n观察小球下落的过程。'},
      ],
    );
    await t.pumpAndSettle();
    final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
    Future<TestGesture> draw(List<Offset> path) async {
      final pen = await t.startGesture(origin + path.first, kind: PointerDeviceKind.stylus);
      for (final point in path.skip(1)) {
        await pen.moveTo(origin + point);
        await t.pump(const Duration(milliseconds: 16));
      }
      return pen;
    }

    await t.tap(find.byKey(const ValueKey('study-tool-pen')));
    await t.pumpAndSettle();
    for (final path in const [
      [Offset(528, 524), Offset(556, 522), Offset(590, 522), Offset(624, 524), Offset(652, 523), Offset(695, 520)],
      [Offset(571, 541), Offset(595, 539), Offset(631, 540), Offset(664, 538)],
    ]) {
      await (await draw(path)).up();
      await t.pump();
    }
    final written = [for (final s in open.strokes) s.json()];
    expect(written, hasLength(2));
    await t.tap(find.byKey(const ValueKey('study-tool-select')));
    await t.pumpAndSettle();
    final bar = find.byKey(const ValueKey('study-card-selection-bar'));
    final pill = find.byKey(const ValueKey('study-undo-batch'));
    await t.tapAt(origin + const Offset(194, 328));
    await t.pumpAndSettle();
    expect(bar, findsOneWidget);
    expect(pill, findsNothing);
    await t.tapAt(origin + const Offset(574, 328));
    await t.pumpAndSettle();
    expect(find.descendant(of: bar, matching: pill).hitTestable(), findsOneWidget);
    await captureDeskWidget(t, capture, 'COURSIVE_BATCH_PILL_CAPTURE');

    final delay = api.undoDelay = Completer<void>();
    await t.tap(pill);
    await t.pumpAndSettle();
    expect(api.requests, ['/api/desk/lecture/fixture/drafts/summary/undone']);
    expect(api.doc['strokes'], written);
    await t.tap(find.byKey(const ValueKey('study-tool-pen')));
    await t.pump();
    final pen = await draw(const [Offset(850, 521), Offset(864, 534), Offset(872, 540)]);
    delay.complete();
    await t.pump(const Duration(milliseconds: 120));
    expect(open.cardById('energy'), isNotNull, reason: 'the merge waits for pen up');
    await pen.moveTo(origin + const Offset(900, 505));
    await pen.up();
    await t.pump();
    expect(open.strokes, hasLength(3));
    written.add(open.strokes.last.json());
    await t.pump(const Duration(milliseconds: 120));
    await t.pumpAndSettle();
    expect(key.currentState!.document, same(open));
    expect(open.cards.single.id, 'note');
    expect(open.decisions, {'summary': 'undone', 'edit': 'accepted'});
    expect(pill, findsNothing);
    expect(open.strokes.map((s) => s.json()), written);
    expect(await key.currentState!.flush(), isTrue);
    expect(api.doc['strokes'], written);
    for (var remaining = 2; remaining >= 0; remaining--) {
      await _tapUndo(t);
      expect(open.strokes.map((s) => s.json()), written.take(remaining));
      expect(open.cards.single.id, 'note');
    }
    for (var i = 0; i < 4; i++) {
      await _tapUndo(t, '重做');
    }
    expect(open.strokes.map((s) => s.json()), written);
    expect(open.cards.map((c) => c.id), ['note', 'energy', 'quiz']);
    await fixture.close(t);
  });

  testWidgets('ink begun on a batch card during undo keeps its writing surface through the next save', (t) async {
    final (api, key) = await _open(t, sheet());
    api.apply('one', set: [_card('paper', x: 240, y: 300), _card('other', x: 580, y: 300)]);
    await t.pumpAndSettle();
    final open = key.currentState!.document!;
    final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
    await t.tapAt(origin + const Offset(324, 318));
    await t.pumpAndSettle();
    final delay = api.undoDelay = Completer<void>();
    await t.tap(find.byKey(const ValueKey('study-undo-batch')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('study-tool-pen')));
    await t.pump();
    final pen = await t.startGesture(origin + const Offset(350, 410), kind: PointerDeviceKind.stylus);
    await pen.moveBy(const Offset(32, 6));
    delay.complete();
    await t.pump(const Duration(milliseconds: 120));
    await pen.up();
    await t.pump();
    final ink = open.strokes.single;
    expect(ink.anchor, 'paper');
    await t.pump(const Duration(milliseconds: 120));
    await t.pumpAndSettle();
    expect(open.decisions['one'], 'undone');
    expect(open.cards.single.id, 'paper');
    expect(await key.currentState!.flush(), isTrue);
    expect(api.rows('objects').single['id'], 'paper');
    expect(api.rows('strokes').single, ink.json());
    await fixture.close(t);
  });

  testWidgets('a reopened batch has a compact action until undone, even if its edited card stays', (t) async {
    final d = sheet()..zoom = .3;
    final api = _Desk({...d.json(), 'base_hash': 'first'});
    api.apply('one', set: [_card('a', x: 1200, y: 1200), _card('b', x: 1600, y: 1200)]);
    final key = await fixture.open(t, api);
    final open = key.currentState!.document!;
    expect(open.canUndo, isFalse);
    open.checkpoint();
    open.cardById('a')!.text = '我改过';
    open.changed();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('study-face/a')));
    await t.pump(const Duration(milliseconds: 350));
    await t.pumpAndSettle();
    final bar = find.byKey(const ValueKey('study-compact-actions'));
    final pill = find.byKey(const ValueKey('study-undo-batch'));
    expect(find.descendant(of: bar, matching: pill).hitTestable(), findsOneWidget);
    await t.tap(pill);
    await t.pumpAndSettle();
    expect(open.cards.single.text, '我改过');
    expect(open.decisions['one'], 'undone');
    expect(bar, findsOneWidget);
    expect(pill, findsNothing);
    expect(open.canUndo, isFalse, reason: 'a stale snapshot would resurrect the deleted sibling');
    await fixture.close(t);
  });

  testWidgets('an unrelated material and a mixed box selection have no batch shortcut', (t) async {
    final material = StudyCard.fromJson({..._card('paper', x: 200, y: 300), 'type': 'pdf'});
    final (api, _) = await _open(t, sheet()..cards.add(material));
    api.apply('one', set: [_card('note', x: 600, y: 300)]);
    await t.pumpAndSettle();
    final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
    final pill = find.byKey(const ValueKey('study-undo-batch'));
    await t.tapAt(origin + const Offset(284, 318));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('study-card-selection-bar')), findsOneWidget);
    expect(pill, findsNothing);
    final box = await t.startGesture(origin + const Offset(140, 230), kind: PointerDeviceKind.mouse);
    await box.moveTo(origin + const Offset(980, 510));
    await box.up();
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('canvas-arrange-grid')), findsOneWidget);
    expect(pill, findsNothing);
    await fixture.close(t);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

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
    api.apply('one', set: [_card('b', x: 420), _card('c', x: 780), _card('paper', x: 240, y: 240)]);
    await t.pumpAndSettle();
    final later = stroke('later');
    open.addStroke(later.withPoints(later.points, anchor: 'paper'));
    open.checkpoint();
    open.cardById('b')!.text = '我改过';
    open.changed();
    await key.currentState!.flush();
    // The history dialog and an external client can undo a batch that is not
    // the newest step.
    final receipt = await api.post('/api/desk/lecture/fixture/drafts/one/undone', {}) as Map;
    expect(receipt['retained'], ['b', 'paper']);
    api.announce('one', 'undone');
    await t.pumpAndSettle();
    expect(open.cards.map((c) => c.id), ['a', 'b', 'paper']);
    expect(open.cardById('b')!.text, '我改过');
    expect(open.strokes.single.id, 'later');
    expect(open.strokes.single.anchor, 'paper');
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
