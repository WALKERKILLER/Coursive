import 'package:coursive/features/study_canvas/ink/canvas_ink_pictures.dart';
import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:coursive/features/study_canvas/selection/widget_cover.dart';
import 'package:flutter/foundation.dart' show describeIdentity;
import 'package:flutter/rendering.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/study_canvas.dart' as fixture;
import 'support/study_ink.dart' show sheet;

StudyDocument _notes(int count) {
  final d = sheet();
  for (var i = 0; i < count; i++) {
    d.cards.add(
      StudyCard(
        id: 'md$i',
        type: 'text',
        layer: 'main',
        source: 'assets/source.md',
        rect: Rect.fromLTWH(180 + i % 2 * 690, 180 + i ~/ 2 * 700, 500, 400),
        text: List.filled(36, 'Reading a retained paragraph').join('\n\n'),
      ),
    );
  }
  return d;
}

void main() {
  testWidgets('offscreen readers return with their controls and first scroll intact', (t) async {
    final source = _notes(27)..zoom = .11;
    addTearDown(source.dispose);
    final key = await fixture.open(t, fixture.FixtureApi(source.json()));
    final doc = key.currentState!.document!;
    final last = doc.cards.last;
    final card = find.byKey(ValueKey('study-card/${last.id}'));
    final reader = find.byKey(PageStorageKey('study-reader/${last.id}'));
    final original = t.element(reader);
    final pad = await t.createGesture(kind: PointerDeviceKind.trackpad);
    const center = Offset(850, 640);
    await pad.panZoomStart(center);
    for (final dx in [-2800.0, 0.0]) {
      await pad.panZoomUpdate(center, pan: Offset(dx, 0));
      await t.pump();
      expect(t.element(reader), same(original));
      expect(find.descendant(of: card, matching: find.byType(SnapshotWidget)), findsNothing);
    }
    await pad.panZoomEnd();
    await t.pumpAndSettle();
    final neighbor = doc.cards[doc.cards.length - 2];
    final neighborCard = find.byKey(ValueKey('study-card/${neighbor.id}'));
    final drag = await t.startGesture(t.getCenter(neighborCard) + const Offset(0, 7));
    await drag.moveBy(const Offset(0, -21));
    await t.pump();
    await drag.moveBy(const Offset(0, -16));
    await drag.up();
    await t.pumpAndSettle();
    final body = find.byKey(PageStorageKey('study-reader/${neighbor.id}'));
    final readerScroll = t.widget<SingleChildScrollView>(body).controller!;
    expect(readerScroll.offset, isPositive);
    expect(doc.camera, Offset.zero);
    final pen = await t.startGesture(t.getCenter(card), kind: PointerDeviceKind.stylus);
    await t.pump();
    expect(t.element(reader), same(original));
    await pen.cancel();
    await fixture.close(t);
  });

  testWidgets('overlapping readers retain live text while a neighbor changes', (t) async {
    final source = _notes(30)..zoom = .11;
    addTearDown(source.dispose);
    for (final card in source.cards) {
      card.rect = source.cards.first.rect;
    }
    source.camera = const Offset(700, 550) - source.cards.first.rect.center * source.zoom;
    final key = await fixture.open(t, fixture.FixtureApi(source.json()));
    final d = key.currentState!.document!;
    final last = d.cards.last;
    final card = find.byKey(ValueKey('study-card/${last.id}'));
    final reader = find.byKey(PageStorageKey('study-reader/${last.id}'));
    final element = t.element(reader);
    d.inkChanges.invalidatePaper(d.cards[d.cards.length - 2].id);
    await t.pump();
    expect(t.element(reader), same(element));
    final at = t.getCenter(card);
    final pad = await t.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(at);
    await pad.panZoomUpdate(at, scale: 1 / source.zoom);
    await t.pump();
    await pad.panZoomEnd();
    await t.pumpAndSettle();
    expect(d.zoom, closeTo(1, .001));
    expect(t.element(reader), same(element));
    await t.dragFrom(t.getCenter(card), const Offset(0, -92));
    await t.pumpAndSettle();
    expect(d.paperScroll[last.id], greaterThan(0));
    await fixture.close(t);
  });

  testWidgets('screen readers can focus a distant card and access its live text', (t) async {
    final source = _notes(6)
      ..zoom = .11
      ..camera = const Offset(510, 425);
    addTearDown(source.dispose);
    for (final card in source.cards) {
      card.rect = const Rect.fromLTWH(0, 0, 1000, 850);
    }
    source.cards.last
      ..title = 'Process scheduling'
      ..text = 'Waiting for input is a blocked state.';
    final key = await fixture.open(t, fixture.FixtureApi(source.json()));
    final doc = key.currentState!.document!;
    final card = doc.cards.last;
    final center = find.descendant(
      of: find.byKey(ValueKey('study-card/${card.id}')),
      matching: find.byIcon(Icons.center_focus_strong_rounded),
    );
    final prose = find.semantics.byLabel(RegExp('Waiting for input'));
    expect(prose, findsAtLeast(1));
    final action = t.getSemantics(center);
    t.semantics.tap(find.semantics.byPredicate((node) => node.id == action.id));
    await t.pumpAndSettle();
    expect(doc.zoom, greaterThan(source.zoom));
    expect(prose, findsAtLeast(1));
    await fixture.close(t);
  });

  testWidgets('a lesson retains its readers, interactive covers and card controls through pinch and pan', (t) async {
    final doc = _notes(14);
    doc.cards.addAll([
      for (var i = 0; i < 9; i++)
        StudyCard(
          id: 'demo$i',
          type: 'widget',
          layer: 'main',
          format: 'html',
          title: 'Demo $i',
          text: '<p>Demo $i</p>',
          rect: Rect.fromLTWH(2800, 180 + i * 680.0, 600, 440),
        ),
      StudyCard(
        id: 'page',
        type: 'pdf',
        layer: 'main',
        rect: const Rect.fromLTWH(3700, 180, 580, 820),
      ),
    ]);
    addTearDown(doc.dispose);
    await fixture.open(t, fixture.FixtureApi(doc.json()));
    await t.tap(find.byKey(const ValueKey('study-tool-pan')));
    await t.pumpAndSettle();
    final faces = {
      for (final card in doc.cards)
        card.id: t.element(find.byKey(ValueKey('study-face/${card.id}'))),
    };
    final covers = find.byType(WidgetCover);
    expect(covers, findsNWidgets(9));
    final coverElements = covers.evaluate().toList();
    void retained() {
      expect(find.byType(SnapshotWidget), findsNothing);
      expect(covers.evaluate(), orderedEquals(coverElements));
      for (final entry in faces.entries) {
        expect(t.element(find.byKey(ValueKey('study-face/${entry.key}'))), same(entry.value));
      }
    }

    const readerKey = PageStorageKey('study-reader/md0');
    final reader = find.byKey(readerKey);
    final element = t.element(reader);
    final face = find.byKey(const ValueKey('study-face/md0'));
    final boundary = t.renderObject<RenderRepaintBoundary>(
      find.ancestor(of: face, matching: find.byType(RepaintBoundary)).first,
    );
    final paintHook = debugOnProfilePaint;
    var paints = 0;
    debugOnProfilePaint = (child) {
      if (child == boundary.child) paints++;
      paintHook?.call(child);
    };
    var builds = 0;
    final previous = debugOnRebuildDirtyWidget;
    try {
      // Verify the hook using a real child paint. Re-composition alone also
      // increments Flutter's asymmetric counter without repainting the card.
      boundary.markNeedsPaint();
      await t.pump();
      expect(paints, isPositive);
      paints = 0;
      debugOnRebuildDirtyWidget = (candidate, built) {
        if (candidate.widget.key == readerKey) builds++;
        previous?.call(candidate, built);
      };
      final pad = await t.createGesture(kind: PointerDeviceKind.trackpad);
      const at = Offset(400, 400);
      await pad.panZoomStart(at);
      for (final scale in [.8, .37, .28, .11, .32, .11, .36, .66, 1.0]) {
        await pad.panZoomUpdate(at, scale: scale, pan: Offset(230 * scale, 18));
        await t.pump(const Duration(milliseconds: 8));
        expect(t.element(reader), same(element));
      }
      retained();
      await t.pump(const Duration(milliseconds: 410));
      await pad.panZoomEnd();
      await t.pumpAndSettle();
      const center = Offset(580, 420);
      final left = await t.startGesture(center - const Offset(180, 0));
      final right = await t.startGesture(center + const Offset(180, 0));
      for (final scale in [.36, .29, .11, .29, .31, 1.0]) {
        final delta = Offset(180 * scale, 0);
        await left.moveTo(center - delta);
        await right.moveTo(center + delta);
        await t.pump(const Duration(milliseconds: 8));
        expect(t.element(reader), same(element));
      }
      retained();
      await left.up();
      await right.up();
      await t.pumpAndSettle();
      retained();
    } finally {
      debugOnProfilePaint = paintHook;
      debugOnRebuildDirtyWidget = previous;
    }
    expect(t.element(reader), same(element));
    expect(builds, 0);
    expect(paints, 0);
    await fixture.close(t);
  });

  testWidgets('pan, pen and guide movement preserve mounted Markdown readers', (
    t,
  ) async {
    var readers = 0, worlds = 0, siblings = 0, recordings = 0;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, built) {
      final w = element.widget;
      if (w is SingleChildScrollView &&
          w.key is PageStorageKey<String> &&
          (w.key! as PageStorageKey<String>).value.startsWith(
            'study-reader/md',
          )) {
        readers++;
      }
      if (w.key == const ValueKey('study-world')) worlds++;
      if (w is KeyedSubtree && w.key == const ValueKey('study-card/md1')) {
        siblings++;
      }
      previous?.call(element, built);
    };
    CanvasInkPictures.debugOnRecord = (_, _) => recordings++;
    addTearDown(() {
      debugOnRebuildDirtyWidget = previous;
      CanvasInkPictures.debugOnRecord = null;
    });
    final source = _notes(2);
    addTearDown(source.dispose);
    final key = await fixture.open(t, fixture.FixtureApi(source.json()));
    final d = key.currentState!.document!;
    final reader = find.byKey(const PageStorageKey('study-reader/md1'));
    expect(reader, findsOneWidget);
    expect(d.cards.every((c) => c.markdownReader), isTrue);
    expect(readers, greaterThanOrEqualTo(2));
    expect(siblings, isPositive);
    expect(worlds, isPositive);
    void reset() => readers = worlds = siblings = recordings = 0;
    void unchanged() => expect((worlds, siblings, readers), (0, 0, 0));
    Future<void> tool(String name) async {
      await t.tap(find.byKey(ValueKey('study-tool-$name')));
      await t.pumpAndSettle();
      reset();
    }

    await tool('pan');
    const center = Offset(790, 700);
    final pad = await t.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(center);
    for (var i = 1; i <= 12; i++) {
      await pad.panZoomUpdate(center, pan: Offset(2.0 * i, 0));
      await t.pump();
    }
    await pad.panZoomEnd();
    await t.pumpAndSettle();
    expect(d.camera.dx, 24);
    unchanged();

    await tool('pen');
    // The inline reader is a scroll view, distinct from the full-screen
    // MarkdownReader. Observe actual paragraph layouts, with a positive
    // control so an absent reader or a changed debug hook fails the test.
    final paragraphs = t
        .renderObjectList<RenderParagraph>(
          find.descendant(of: reader, matching: find.byType(RichText)),
        )
        .toList();
    expect(paragraphs, isNotEmpty);
    final ids = paragraphs.map((p) => describeIdentity(p)).toSet();
    final printBefore = debugPrint;
    var layouts = 0;
    try {
      debugPrint = (message, {wrapWidth}) {
        if (message != null && message.startsWith('Laying out')) {
          if (ids.any(message.contains)) layouts++;
        } else {
          printBefore(message, wrapWidth: wrapWidth);
        }
      };
      debugPrintLayouts = true;
      paragraphs.first.markNeedsLayout();
      await t.pump();
      expect(layouts, isPositive);
      layouts = 0;
      final pen = await t.startGesture(center, kind: PointerDeviceKind.stylus);
      await pen.moveBy(const Offset(30, 16));
      await t.pump();
      await pen.up();
      await t.pump();
      expect(layouts, 0);
    } finally {
      debugPrintLayouts = false;
      debugPrint = printBefore;
    }
    expect(d.strokes, hasLength(1));
    expect(recordings, isPositive);
    unchanged();

    await tool('select');
    final a = find.byKey(const ValueKey('study-card/md0'));
    final drag = await t.startGesture(
      t.getTopLeft(a) + const Offset(96, 15),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(12, 0));
    await t.pump();
    reset();
    for (var i = 1; i <= 12; i++) {
      await drag.moveBy(Offset(2, i.isOdd ? 3 : -3));
      await t.pump(const Duration(milliseconds: 16));
    }
    unchanged();
    expect(recordings, 0);
    await drag.up();
    await t.pumpAndSettle();
    expect(d.cards.first.rect.left, greaterThan(180));
    await fixture.close(t);
  });
}
