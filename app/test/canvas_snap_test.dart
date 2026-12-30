import 'package:coursive/features/study_canvas/camera/canvas_snap.dart';
import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/study_canvas.dart' as fixture;
import 'support/study_ink.dart' show sheet;

StudyDocument scene() => sheet()
  ..cards.addAll([
    for (final (id, x) in [('a', 180.0), ('b', 840.0)])
      StudyCard(
        id: id,
        type: 'text',
        layer: 'main',
        rect: Rect.fromLTWH(x, 180, 360, 260),
        text: id,
      ),
  ])
  ..connections.add(StudyConnection('ab', 'a', 'b', ''))
  ..strokes.add(
    StudyStroke(
      id: 'ink',
      anchor: 'a',
      layer: 'main',
      color: 0xff101010,
      width: 3,
      points: const [InkPoint(Offset(235, 245), .7)],
    ),
  );

void main() {
  for (final z in [.2, .5, 1.0, 2.5]) {
    test(
      'raw edge acquisition, jitter, release and disappearing target at $z',
      () {
        const origin = Rect.fromLTWH(0, 0, 160, 120);
        final snap = CanvasSnap(origin);
        final target = origin.shift(const Offset(600, 0));
        double move(double px) => snap
            .update(Offset(440 + px / z, 0), z, (_) => [target], shift: false)
            .dx;
        expect(move(-6.1), lessThan(440));
        expect(move(-5.9), closeTo(440, 1e-8));
        for (var i = 0; i < 100; i++) {
          expect(move(i.isEven ? 9.95 : -9.8), closeTo(440, 1e-8));
        }
        expect(move(10.1), greaterThan(440));
        expect(snap.guides, isEmpty);
        expect(move(3), closeTo(440, 1e-8));
        expect(
          snap.update(const Offset(441, 0), z, (_) => [], shift: false).dx,
          441,
        );
      },
    );
    test(
      'ports release at a larger radius and link routes invalidate twice at $z',
      () {
        final d = scene()..zoom = z;
        addTearDown(d.dispose);
        final g = ConnectionGesture();
        addTearDown(g.dispose);
        var invalidations = 0;
        g.addListener(() => invalidations++);
        g.begin(
          LinkPress(
            2,
            Offset.zero,
            d,
            d.cards.first,
            StudyCardEdge.right,
            reconnect: (link: d.connections.single, fromEnd: false),
          ),
        );
        final p = d.cards.last.rect.centerLeft * z;
        g.move(p - const Offset(21, 0));
        expect(g.tip.value!.$2?.edge, StudyCardEdge.left);
        for (var i = 0; i < 60; i++) {
          g.move(p - Offset(23 + i / 10, 0));
          expect(g.tip.value!.$2?.card.id, 'b');
        }
        g.move(p - const Offset(31, 0));
        expect(g.tip.value!.$2, isNull);
        g.move(p - const Offset(29, 0));
        expect(g.tip.value!.$2, isNull);
        g.clear();
        expect(invalidations, 2);
        expect(g.tip.value, isNull);
        expect(g.press, isNull);
      },
    );
  }
  test('equal gaps and center alignment, Shift locks query and motion to the first axis', () {
    final snap = CanvasSnap(const Rect.fromLTWH(0, 0, 80, 80));
    const a = Rect.fromLTWH(20, 0, 100, 140),
        b = Rect.fromLTWH(280, 0, 100, 140);
    expect(
      snap.update(const Offset(155, 26), 1, (_) => [a, b], shift: false),
      const Offset(160, 30),
    );
    expect(
      snap.update(const Offset(158, 46), 1, (_) => [a, b], shift: true),
      const Offset(160, 0),
    );
    expect(
      snap.update(const Offset(168, 950), 1, (rect) {
        expect(rect.center.dy, 40);
        return [a, b];
      }, shift: true),
      const Offset(160, 0),
    );
    expect(
      snap.update(const Offset(168, 950), 1, (_) => [], shift: false),
      const Offset(168, 950),
    );
  });
  test('link undo tolerates a shorter connection list', () async {
    final d = scene();
    addTearDown(d.dispose);
    d.connections.add(StudyConnection('ba', 'b', 'a', 'restore'));
    d.checkpointConnection('ba');
    d.connections.clear();
    d.changed();
    await d.undo();
    expect(d.connectionsFor(['b']).single.label, 'restore');
    expect(d.connectionSlot('ba'), 0);
    d.redo();
    expect(d.connectionsFor(['a', 'b']), isEmpty);
  });
  test(
    'edge edit, removal and insertion restore paint order and adjacency',
    () async {
      final d = scene();
      addTearDown(d.dispose);
      d.checkpointConnection('ba');
      d.connections.add(StudyConnection('ba', 'b', 'a', ''));
      d.changed();
      d.checkpointConnection('ab');
      d.connections.first.color = 34;
      d.changed();
      d.checkpointConnection('ab');
      d.connections.removeAt(0);
      d.changed();
      await d.undo();
      expect(d.connectionsFor(['b']).map((e) => e.id), ['ab', 'ba']);
      expect(d.connections.first.color, 34);
      await d.undo();
      await d.undo();
      expect(d.connectionsFor(['b']).single.color, 0);
      d.redo();
      d.redo();
      d.redo();
      expect(d.connectionsFor(['b']).single.id, 'ba');
    },
  );
  testWidgets(
    'Option drag duplicates anchored ink once, Esc cancels the next copy',
    (t) async {
      final key = await fixture.open(t, fixture.FixtureApi(scene().json()));
      final d = key.currentState!.document!;
      final start =
          t.getTopLeft(find.byKey(const ValueKey('study-card/a'))) +
          const Offset(78, 15);
      final original = d.cards.first.rect;
      await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      for (final cancel in [true, false]) {
        final g = await t.startGesture(start, kind: PointerDeviceKind.mouse);
        await t.pump();
        await g.moveBy(const Offset(87, 53));
        await t.pump();
        expect(d.cards.length, 2);
        expect(d.canUndo, isFalse);
        if (cancel) await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await g.up();
        await t.pump();
        expect(d.cards.first.rect, original);
        expect(d.cards.length, cancel ? 2 : 3);
      }
      await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      final id = d.cards.last.id;
      expect(d.cards.last.rect, original.shift(const Offset(87, 53)));
      expect(d.inkOnCard(id).single.points.single.p, const Offset(322, 298));
      expect(d.connections.length, 1);
      await d.undo();
      await t.pump();
      expect(d.canUndo, isFalse);
      expect(d.inkOnCard(id), isEmpty);
      expect(d.cards.length, 2);
      d.redo();
      await t.pump();
      expect(d.inkOnCard(id).single.points.single.p, const Offset(322, 298));
      await fixture.close(t);
    },
  );
  testWidgets(
    'Shift extends card selection, arrows move a group by screen pixels',
    (t) async {
      final key = await fixture.open(t, fixture.FixtureApi(scene().json()));
      final d = key.currentState!.document!;
      for (final id in ['a', 'b']) {
        if (id == 'b') await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        final start =
            t.getTopLeft(find.byKey(ValueKey('study-card/$id'))) +
            const Offset(78, 15);
        await t.tapAt(start, kind: PointerDeviceKind.mouse);
        await t.pump();
      }
      bool press(LogicalKeyboardKey k) => key.currentState!.handleKey(
        KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.arrowDown,
          logicalKey: k,
          timeStamp: Duration.zero,
        ),
      );
      expect(press(LogicalKeyboardKey.arrowDown), true);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pump();
      expect(d.cards.map((c) => c.rect.top), [190, 190]);
      expect(press(LogicalKeyboardKey.arrowRight), true);
      expect(d.strokes.single.points.single.p, const Offset(236, 255));
      await d.undo();
      await d.undo();
      await t.pump();
      expect(d.cards.map((c) => c.rect.top), [180, 180]);
      expect(d.canUndo, false);
      expect(press(LogicalKeyboardKey.equal), true);
      await t.pump();
      expect(d.zoom, 1.2);
      await fixture.close(t);
    },
  );
}
