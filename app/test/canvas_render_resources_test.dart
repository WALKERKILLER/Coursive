import 'dart:ui';

import 'package:coursive/features/study_canvas/canvas_ink_pictures.dart';
import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/features/study_canvas/study_viewport_culling.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/study_canvas.dart' as fixture;
import 'support/study_ink.dart';

class _Trace extends StudyStroke {
  _Trace(String id, int n)
    : super(
        id: id,
        layer: 'main',
        width: 2,
        color: 0xff000000,
        points: [
          for (int i = 0; i < n; i++) InkPoint(Offset(i.toDouble(), 5), .7),
        ],
      );
  int paints = 0;
  @override
  void paint(Canvas canvas, {bool dark = false}) {
    paints++;
    super.paint(canvas, dark: dark);
  }
}

void main() {
  test('vector cache is bounded by sample count and objects, with identity and tone invalidation', () {
    final resources = CanvasInkPictures(maxPictures: 2, maxPoints: 100);
    final recorder = PictureRecorder(),
        old = _Trace('same', 45),
        next = _Trace('same', 45);
    final c = Canvas(recorder);
    for (int i = 0; i < 100; i++) {
      c.translate(1, 2);
      resources.paint(c, old, false);
    }
    expect(old.paints, 1);
    resources.paint(c, next, false);
    resources.paint(c, old, true);
    expect(old.paints, 2);
    expect(next.paints, 1);
    expect(resources.length, 2);
    expect(resources.points, 90);
    resources.paint(c, _Trace('third', 75), false);
    expect(resources.points, 75);
    final long = _Trace('long', 101);
    resources.paint(c, long, true);
    expect(long.paints, 1);
    expect(resources.points, 75);
    resources.clear();
    expect(resources.length, 0);
    expect(resources.points, 0);
    recorder.endRecording().dispose();
  });

  test('oversize cards retain detail with hysteresis and a new document starts fresh', () {
    final view = StudyViewportCulling();
    final card = StudyCard(
      id: 'wide',
      type: 'text',
      layer: 'main',
      rect: const Rect.fromLTWH(100, 200, 1400, 1000),
    );
    bool rich(double z) {
      view.layout(const Rect.fromLTWH(0, 0, 2000, 2000), z);
      return view.showCard(card);
    }

    expect(rich(.19), false);
    expect(rich(.225), false);
    expect(rich(.245), true);
    expect(rich(.21), true);
    expect(rich(.19), false);
    expect(rich(.32), true);
    view.reset();
    expect(rich(.22), false);
    view.capture = card.rect;
    expect(rich(.08), true);
    view.reset();
  });

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
  ]) {
    test('display resolution and bounded raster allocation on $platform', () {
      final budget = CanvasRasterBudget(platform, 2);
      expect(budget.reserveCard(const Size(1024, 1024), 2), true);
      expect(budget.reserveCard(const Size(1024, 1024), 2), false);
      expect(budget.reserveCard(const Size(16, 4100), 1), false);
      expect(
        budget.fullResolutionInk(const Size(1024, 1024), 1, preview: false),
        true,
      );
      expect(
        budget.fullResolutionInk(const Size(1024, 1024), 1.01, preview: false),
        false,
      );
      expect(
        budget.fullResolutionInk(const Size(1024, 1024), 1, preview: true),
        false,
      );
      expect(
        budget.previewRatio(const Size(5000, 5000), 3) * 5000,
        lessThan(1200),
      );
    });
  }

  testWidgets(
    'media bodies survive a navigation snapshot and release on route change',
    (t) async {
      final seed = sheet();
      for (int i = 0; i < 35; i++) {
        seed.cards.add(
          StudyCard(
            id: 'c$i',
            type: 'text',
            text: 'Body $i',
            layer: 'main',
            rect: Rect.fromLTWH(300.0 + 800 * i, 180, 400, 280),
          ),
        );
      }
      await fixture.open(t, fixture.FixtureApi(seed.json()));
      final finder = find.text('Body 0', findRichText: true).first;
      final body = t.widget(finder);
      final p =
          t.getTopLeft(find.byKey(const ValueKey('study-input'))) +
          const Offset(900, 500);
      final a = await t.startGesture(p, pointer: 201);
      final b = await t.startGesture(p + const Offset(180, 0), pointer: 202);
      await t.pump();
      expect(find.byType(SnapshotWidget), findsWidgets);
      for (int i = 0; i < 16; i++) {
        await b.moveBy(const Offset(1, 1));
        await t.pump();
        expect(t.widget(finder), same(body));
      }
      await a.up();
      await b.up();
      await t.pumpAndSettle();
      for (final snapshot in t.widgetList<SnapshotWidget>(
        find.byType(SnapshotWidget),
      )) {
        expect(snapshot.controller.allowSnapshotting, false);
      }
      await fixture.close(t);
      expect(t.binding.transientCallbackCount, 0);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    }),
  );
}
