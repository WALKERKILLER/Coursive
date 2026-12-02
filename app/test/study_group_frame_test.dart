import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/features/study_canvas/study_transform.dart';
import 'package:coursive/l10n/l10n.dart';
import 'study_canvas_ui_test.dart' as fixture;
import 'study_handwriting_test.dart' show sheet, close;

StudyCard frame() => StudyCard(
  id: 'group',
  type: 'text',
  generation: 'group-frame',
  title: 'Unit one',
  layer: 'main',
  rect: const Rect.fromLTWH(220, 150, 500, 400),
);
StudyCard member(String id, Rect rect) => StudyCard(
  id: id,
  type: 'text',
  title: id,
  text: id,
  layer: 'main',
  rect: rect,
);
StudyStroke stroke(String id, String anchor, Offset at) => StudyStroke(
  id: id,
  layer: 'main',
  anchor: anchor,
  points: [InkPoint(at, .3), InkPoint(at + const Offset(4, 3), .8)],
  width: 2,
  color: 0xff557799,
);

void main() {
  test('rotated geometry captures member corners and free ink once; history is one operation', () {
    final group = frame()..rotation = math.pi / 4;
    final middle = group.rect.center;
    final inside = member(
      'inside',
      Rect.fromCenter(center: middle, width: 84, height: 60),
    )..rotation = .3;
    final outside = member(
      'outside',
      Rect.fromCenter(
        center: group.visualBounds.topLeft + const Offset(50, 50),
        width: 70,
        height: 50,
      ),
    );
    final d = sheet()
      ..cards.addAll([inside, outside, group])
      ..strokes = [
        stroke('anchored', 'inside', middle),
        stroke('free', '', middle),
        stroke('far', '', outside.rect.center),
      ];
    expect(d.cardAt(middle), same(inside));
    expect(d.groupCards(group), [inside]);
    expect(
      d.cardAt(
        group.mapWorld(
          group.rect.centerLeft + const Offset(6, 0),
          group.rotation,
        ),
      ),
      isNull,
    );
    final before = d.strokes.map((s) => s.json()).toList();
    final session = StudyTransformSession(d, {'group'}, {}, pivot: middle);
    const delta = Offset(560, -100);
    session.preview(translation: delta);
    session.preview(translation: delta, angle: math.pi / 2);
    session.commit();
    expect(inside.rect.center, middle + delta);
    expect(d.strokes[0].points.first.p, middle + delta);
    expect(d.strokes[1].points.first.p, middle + delta);
    expect(d.strokes[2].points.first.p, outside.rect.center);
    expect(d.strokes[1].points.last.pressure, .8);
    d.undo();
    expect(d.strokes.map((s) => s.json()), before);
    expect(d.canUndo, isFalse);
    final reopened = StudyDocument.fromJson(d.json());
    final restored = reopened.cards.singleWhere((c) => c.groupFrame);
    expect(restored.type, 'text');
    expect(reopened.groupCards(restored).single.id, 'inside');
    reopened.cards.firstWhere((c) => c.id == 'inside').positionLocked = true;
    final guarded = StudyTransformSession(
      reopened,
      {restored.id},
      {},
      pivot: middle,
    );
    guarded.preview(translation: delta);
    expect(guarded.allowed, isFalse);
    expect(restored.rect.center, middle);
  });

  testWidgets(
    'focus a group, follow its real edge and return from the member',
    (t) async {
      final group = frame();
      final d = sheet()
        ..cards.addAll([
          group,
          member('left', const Rect.fromLTWH(245, 238, 170, 160)),
          member('right', const Rect.fromLTWH(484, 238, 180, 160)),
        ])
        ..connections.add(StudyConnection('edge', 'left', 'right', 'supports'));
      final state = (await fixture.open(
        t,
        fixture.FixtureApi(d.json()),
      )).currentState!;
      final doc = state.document!, camera = doc.camera;
      final frameButton = find.descendant(
        of: find.byKey(const ValueKey('study-card/group')),
        matching: find.byTooltip(l10n.studyOpenMaterial),
      );
      await t.tap(frameButton);
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(ListTile, 'supports'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(ListTile, 'right').last);
      await t.pumpAndSettle();
      expect(find.text('right'), findsWidgets);
      await t.tap(find.byType(BackButton).last);
      await t.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'supports'), findsOneWidget);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(frameButton, findsOneWidget);
      expect(doc.camera, camera);
      expect(doc.canUndo, isFalse);
      await t.tap(frameButton);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip(l10n.studyDuplicateCard));
      await t.pumpAndSettle();
      expect(doc.cards.where((c) => c.groupFrame), hasLength(2));
      expect(doc.connections, hasLength(2));
      final copy = doc.cards.lastWhere((c) => c.groupFrame);
      expect(doc.groupCards(copy).map((c) => c.id).toSet(), {
        doc.connections.last.from,
        doc.connections.last.to,
      });
      doc.undo();
      await t.pumpAndSettle();
      await t.tap(find.byTooltip(l10n.studyUngroup));
      await t.pumpAndSettle();
      expect(doc.cards.map((c) => c.id), ['left', 'right']);
      expect(doc.connections.single.id, 'edge');
      await t.tap(find.byTooltip(l10n.studyGroupFrame));
      await t.pumpAndSettle();
      expect(doc.cards.where((c) => c.groupFrame), hasLength(1));
      await close(t);
    },
  );
}
