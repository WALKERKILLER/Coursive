import 'dart:async';

import 'package:coursive/features/study_canvas/card_raster_boundary.dart';
import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:coursive/features/study_canvas/ink/study_viewport_culling.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/study_canvas.dart' as fixture;
import 'support/study_ink.dart' show sheet;

void main() {
  testWidgets(
    'a lesson mounts one nearby reader per idle frame and freezes on touch',
    (t) async {
      final doc = sheet();
      addTearDown(doc.dispose);
      for (final i in [0, 3, 2, 1]) {
        doc.cards.add(
          StudyCard(
            id: 'note$i',
            type: 'text',
            layer: 'main',
            text: 'Note $i',
            rect: Rect.fromLTWH(100 + 1900.0 * i, 100, 320, 320),
          ),
        );
      }
      await fixture.open(t, fixture.FixtureApi(doc.json()), settle: false);
      final readers = find.byType(CardRasterBoundary);
      for (int i = 0; i < 25 && readers.evaluate().isEmpty; i++) {
        await t.pump();
      }
      expect(readers, findsOneWidget);
      final pool = t.widget<CardRasterBoundary>(readers).pool;
      final stage = pool.scope.viewport.visibility.stage;
      expect(stage.contains(doc.cards[1].rect.center), isTrue);
      final left = await t.startGesture(const Offset(650, 510));
      final right = await t.startGesture(const Offset(1050, 510));
      await left.moveBy(const Offset(165, 0));
      await right.moveBy(const Offset(-165, 0));
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      expect(readers, findsOneWidget);
      expect(pool.scope.viewport.visibility.stage, stage);
      await left.up();
      await right.up();
      await t.pump(const Duration(milliseconds: 239));
      expect(readers, findsOneWidget);
      await t.pump(const Duration(milliseconds: 2));
      expect(readers, findsNWidgets(2));
      final view = pool.scope.viewport.visibleWorld;
      final nearest = doc.cards.skip(1).toList()
        ..sort(
          (a, b) => (a.rect.center - view.center).distanceSquared.compareTo(
            (b.rect.center - view.center).distanceSquared,
          ),
        );
      expect(
        t.widgetList<CardRasterBoundary>(readers).map((w) => w.card.id),
        contains(nearest.first.id),
      );
      await t.pump();
      expect(readers, findsNWidgets(3));
      await t.pump();
      expect(readers, findsNWidgets(4));
      expect(pool.scope.viewport.visibility.stage, stage);
      await fixture.close(t);
    },
  );

  test(
    'retaining a lesson preserves the stage through distant camera moves',
    () {
      final document = sheet();
      final visibility = StudyViewportCulling();
      addTearDown(document.dispose);
      addTearDown(visibility.dispose);
      const view = Rect.fromLTWH(0, 0, 1280, 720);
      document.cards.add(
        StudyCard(
          id: 'far',
          type: 'text',
          layer: 'main',
          rect: const Rect.fromLTWH(4000, -1700, 500, 800),
        ),
      );
      visibility.layout(view, document, retain: {'far'});
      final origin = visibility.stage.topLeft;
      final next = view.shift(const Offset(4000, -1700));
      visibility.cameraMoved(next, .31);
      expect(visibility.revision.value, 0);
      expect(visibility.stage.topLeft, origin);
      expect(
        visibility.stage.contains(document.cards.single.rect.center),
        isTrue,
      );
      expect(visibility.inkArea.contains(next.bottomRight), isTrue);
      expect(visibility.inkRevision.value, 1);
      final empty = view.shift(const Offset(-3000, 0));
      visibility.cameraMoved(empty, 1);
      expect(visibility.inkArea.contains(empty.center), isTrue);
      expect(visibility.inkRevision.value, 2);
      expect(visibility.revision.value, 0);
      expect(visibility.stage.topLeft, origin);
    },
  );

  testWidgets(
    'pinch paints the idle image without rebuilding the reader, then sharpens in place',
    (t) async {
      final document = sheet()
        ..cards.add(
          StudyCard(
            id: 'page',
            type: 'text',
            layer: 'main',
            format: 'markdown',
            rect: const Rect.fromLTWH(200, 120, 450, 440),
            text: List.filled(40, '## Lecture\n\nA paragraph').join('\n\n'),
          ),
        );
      addTearDown(document.dispose);
      await fixture.open(t, fixture.FixtureApi(document.json()));
      final raster = find.byType(CardRasterBoundary);
      final pool = t.widget<CardRasterBoundary>(raster).pool;
      final reader = find.byKey(const PageStorageKey('study-reader/page'));
      final element = t.element(reader);
      for (var i = 0; i < 60 && pool.bytes == 0; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await t.pump(const Duration(milliseconds: 20));
      }
      expect(pool.bytes, inInclusiveRange(1, CardRasterPool.maxBytes));
      final bytes = pool.bytes;
      final children = <Element>{};
      void collect(Element child) {
        children.add(child);
        child.visitChildren(collect);
      }

      collect(t.element(raster));
      final previous = debugOnRebuildDirtyWidget;
      final rebuilt = <String>{};
      try {
        debugOnRebuildDirtyWidget = (child, built) {
          if (children.contains(child)) {
            rebuilt.add(child.widget.runtimeType.toString());
          }
          previous?.call(child, built);
        };
        final left = await t.startGesture(const Offset(740, 400));
        final right = await t.startGesture(const Offset(940, 400));
        for (final span in [96.0, 64.0, 38.0, 84.0]) {
          await left.moveTo(Offset(840 - span, 400));
          await right.moveTo(Offset(840 + span, 400));
          await t.pump(const Duration(milliseconds: 12));
          expect(pool.paintedImages, 1);
          expect(pool.bytes, bytes);
          expect(rebuilt, isEmpty);
        }
        await left.up();
        await right.up();
      } finally {
        debugOnRebuildDirtyWidget = previous;
      }
      await t.pump(const Duration(milliseconds: 239));
      expect(pool.paintedImages, 1);
      await t.pump(const Duration(milliseconds: 2));
      expect(pool.paintedImages, 0);
      expect(t.element(reader), same(element));
      await fixture.close(t);
      expect(pool.bytes, 0);
    },
  );

  testWidgets('a second gesture keeps the previous capture during refresh', (
    t,
  ) async {
    final doc = sheet()
      ..cards.add(
        StudyCard(
          id: 'page',
          type: 'text',
          layer: 'main',
          rect: const Rect.fromLTWH(100, 100, 450, 450),
          text: 'Page',
        ),
      );
    addTearDown(doc.dispose);
    await fixture.open(t, fixture.FixtureApi(doc.json()));
    final pool = t
        .widget<CardRasterBoundary>(find.byType(CardRasterBoundary))
        .pool;
    for (var i = 0; i < 60 && pool.bytes == 0; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump(const Duration(milliseconds: 20));
    }
    final bytes = pool.bytes;
    expect(bytes, greaterThan(0));
    final release = Completer<void>();
    var captures = 0;
    pool.debugCapture = (boundary, ratio) async {
      captures++;
      final image = await boundary.toImage(pixelRatio: ratio);
      await release.future;
      return image;
    };
    pool.pixelRatio = bytes > 6 * 1024 * 1024 ? .25 : 8;
    pool.cameraChanged();
    await t.pump();
    expect(pool.paintedImages, 1);
    await t.pump(const Duration(milliseconds: 241));
    expect(pool.paintedImages, 0);
    expect(captures, 1);
    expect(pool.bytes, bytes);

    final finger = await t.startGesture(const Offset(740, 400));
    final other = await t.startGesture(const Offset(940, 400));
    await other.moveBy(const Offset(-30, 0));
    await t.pump();
    release.complete();
    await t.pump();
    expect(pool.bytes, bytes);
    expect(pool.paintedImages, 1);
    await other.up();
    await finger.up();
    await t.pump(const Duration(milliseconds: 150));
    final hold = await t.startGesture(const Offset(740, 400));
    await t.pump(const Duration(milliseconds: 360));
    expect(pool.paintedImages, 1);
    expect(pool.bytes, bytes);
    expect(captures, 1);
    await hold.up();
    await t.pump(const Duration(milliseconds: 241));
    expect(pool.paintedImages, 0);
    await fixture.close(t);
  });

  testWidgets('a paper edit during motion drops only its own image', (t) async {
    final sheetData = sheet();
    addTearDown(sheetData.dispose);
    for (var i = 0; i < 2; i++) {
      sheetData.cards.add(
        StudyCard(
          id: 'paper$i',
          type: 'text',
          layer: 'main',
          text: 'Paper $i',
          rect: Rect.fromLTWH(100 + 300.0 * i, 100, 255, 255),
        ),
      );
    }
    final key = await fixture.open(t, fixture.FixtureApi(sheetData.json()));
    final raster = find.byType(CardRasterBoundary);
    final pool = t.widget<CardRasterBoundary>(raster.first).pool;
    final actual = key.currentState!.document!;
    for (var i = 0; i < 80 && pool.bytes < 2 * 1024 * 1024 * 4; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump(const Duration(milliseconds: 20));
    }
    final bytes = pool.bytes;
    final a = await t.startGesture(const Offset(740, 400));
    final b = await t.startGesture(const Offset(940, 400));
    await b.moveBy(const Offset(-30, 0));
    await t.pump();
    expect(pool.paintedImages, 2);
    actual.inkChanges.invalidatePaper('paper0');
    await t.pump(const Duration(milliseconds: 180));
    expect(pool.paintedImages, 1);
    expect(pool.bytes, inExclusiveRange(0, bytes));
    await b.up();
    await a.up();
    await fixture.close(t);
    expect(pool.bytes, 0);
  });
}
