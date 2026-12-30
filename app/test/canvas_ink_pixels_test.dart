import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:coursive/features/player/pdf_dock.dart';
import 'package:coursive/features/study_canvas/scope/canvas_ports.dart';
import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:coursive/features/study_canvas/selection/study_widget_card.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:coursive/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/pdf_dock.dart';
import 'support/study_canvas.dart' as fixture;
import 'support/study_ink.dart' show sheet;

// Like a bound PDF, only the pre-gesture strokes have committed IDs.
class _Page extends TestPDF {
  @override
  bool canEraseStroke(StudyStroke stroke) => strokes.contains(stroke);
}

Future<CanvasScope> _open(WidgetTester t, Brightness brightness) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await UiPrefs.load(), pdf = _Page();
  final tmp = Directory.systemTemp.createTempSync('canvas-ink-pixels-');
  addTearDown(() => tmp.deleteSync(recursive: true));
  final doc = sheet()
    ..camera = const Offset(260, 268)
    ..cards.addAll([
      StudyCard(
        id: 'notes',
        type: 'text',
        layer: 'main',
        format: 'markdown',
        rect: const Rect.fromLTWH(0, 0, 440, 420),
        contentScale: 1.175,
        text: List.filled(85, '## A\n\nB').join('\n\n'),
      ),
      StudyCard(
        id: 'slides',
        type: 'pdfdoc',
        layer: 'main',
        title: 'Lecture.pdf',
        source: 'spaces/personal/canvases/fixture/study-assets/slides.pdf',
        path: 'page.png',
        page: 1,
        pageCount: 4,
        pageAspect: 1.2,
        rect: const Rect.fromLTWH(476, 0, 446, 420),
        contentScale: 1.1,
      ),
    ]);
  addTearDown(doc.dispose);
  final opened = Completer<void>.sync();
  t.view.physicalSize = const Size(1600, 1100);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: buildTheme(buildScheme(prefs, brightness), prefs),
      home: Scaffold(
        body: StudyCanvas.notebook(
          api: fixture.FixtureApi(doc.json()),
          id: 'fixture',
          name: 'Lecture',
          pdfLibraryRoot: tmp.path,
          openCanvasPDF: (_, _) async {
            opened.complete();
            return pdf;
          },
          onBack: () {},
        ),
      ),
    ),
  );
  await t.runAsync(() async {
    await t.pump();
    await opened.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(Duration.zero);
  });
  await t.pumpAndSettle();
  expect(find.byType(PDFDock), findsOneWidget);
  return t.widget<WidgetWorkbench>(find.byType(WidgetWorkbench)).owner;
}

const _w = 244, _h = 100;

// The capture contains every composited paper and both live and committed
// drawing layers. Keep the crop fixed in screen space across pointer-up.
Future<ByteData> _pixels(WidgetTester t, CanvasScope owner, Offset at) async {
  final box = owner.scene.capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final topLeft = box.globalToLocal(at) - const Offset(_w / 2, _h / 2);
  final bounds = topLeft & const Size(_w * 1.0, _h * 1.0);
  return (await t.runAsync(() async {
    final image = await (box.debugLayer! as OffsetLayer).toImage(bounds);
    final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return rgba!;
  }))!;
}

int _sample(ByteData data, int x, int y) => data.getUint32(4 * ((y + _h ~/ 2) * _w + x + _w ~/ 2));

Rect _bounds(ByteData paper, ByteData ink) {
  Rect? box;
  for (var y = -_h ~/ 2; y < _h ~/ 2; y++) {
    for (var x = -_w ~/ 2; x < _w ~/ 2; x++) {
      if (_sample(ink, x, y) == _sample(paper, x, y)) continue;
      final pixel = Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1);
      box = box?.expandToInclude(pixel) ?? pixel;
    }
  }
  return box ?? Rect.zero;
}

const _pen = 0xff26354a;
const _marker = 0xffffd34f;
void _tool(CanvasScope owner, StudyTool tool, {String mode = 'partial'}) {
  final mark = tool == StudyTool.highlighter;
  owner.update(() {
    owner.tools
      ..activeTool = tool
      ..brush = StudyBrush(family: mark ? 'highlighter' : 'ballpoint', opacity: mark ? .35 : 1, smoothing: 0)
      ..penWidth = mark ? 18 : 8
      ..penColor = mark ? _marker : _pen
      ..eraserMode = mode
      ..eraserSize = 12;
  });
}

Future<TestGesture> _draw(WidgetTester t, Offset at) async {
  final g = await t.startGesture(at - const Offset(92, 0), kind: PointerDeviceKind.stylus);
  await g.moveTo(at + const Offset(92, 0));
  await t.pump();
  return g;
}

Offset _screen(CanvasScope owner, Offset world) {
  final box = owner.scene.capture.currentContext!.findRenderObject()! as RenderBox;
  return box.localToGlobal(owner.viewport.toScreen(world));
}

ScrollController _scroll(WidgetTester t) =>
    t.widget<SingleChildScrollView>(find.byKey(const PageStorageKey('study-reader/notes'))).controller!;

const _points = {
  'world': Offset(650, 506),
  'top': Offset(218, 152),
  'scroll': Offset(218, 282),
  'pdf': Offset(695, 249),
};

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('last live and first committed pixels agree after camera and paper moves ($brightness)', (
      t,
    ) async {
      final owner = await _open(t, brightness);
      final d = owner.document!;
      for (final zoom in [.75, 1.0, 1.5]) {
        final pad = await t.createGesture(kind: PointerDeviceKind.trackpad);
        const focus = Offset(720, 479);
        await pad.panZoomStart(focus);
        await pad.panZoomUpdate(focus, scale: zoom / d.zoom, pan: const Offset(7.5, -4.25));
        await pad.panZoomEnd();
        await t.pumpAndSettle();
        expect(d.zoom, closeTo(zoom, 1e-6));
        for (final site in _points.entries) {
          final scroll = _scroll(t);
          if (site.key == 'top') scroll.jumpTo(0);
          if (site.key == 'scroll') {
            scroll.jumpTo(scroll.position.viewportDimension / 2);
          }
          final at = _screen(owner, site.value);
          for (final tool in [StudyTool.pen, StudyTool.highlighter]) {
            _tool(owner, tool);
            await t.pumpAndSettle();
            final pixels = scroll.offset;
            final reason = '$zoom ${site.key} $tool';
            final paper = await _pixels(t, owner, at);
            final g = await _draw(t, at);
            final live = await _pixels(t, owner, at);
            // Reproduce a layout correction whose metrics notification has
            // not reached the document at the instant of the handoff.
            if (site.key == 'scroll' && tool == StudyTool.pen) {
              d.paperScroll['notes'] = pixels - 36;
            }
            await g.up();
            await t.pump();
            final saved = await _pixels(t, owner, at);
            final a = _bounds(paper, live), b = _bounds(paper, saved);
            expect(a.width, greaterThan(180), reason: reason);
            expect(a.height, greaterThan(4), reason: reason);
            expect(a.center.distance, lessThanOrEqualTo(1), reason: reason);
            for (final delta in [a.left - b.left, a.right - b.right, a.top - b.top, a.bottom - b.bottom]) {
              expect(delta.abs(), lessThanOrEqualTo(1), reason: '$reason $a -> $b');
            }
            expect(scroll.offset, closeTo(pixels, 1e-6), reason: reason);
            expect(d.paperScroll['notes'] ?? 0, closeTo(pixels, 1e-6), reason: reason);
            final color = _sample(live, 0, 0);
            expect(_sample(saved, 0, 0), color, reason: reason);
            final dark = brightness == Brightness.dark && site.key != 'pdf';
            if (tool == StudyTool.pen) {
              expect(color >> 8, (dark ? inkOnDark(_pen) : _pen) & 0xffffff, reason: reason);
            } else {
              expect(color, isNot(_sample(paper, 0, 0)), reason: reason);
            }
            if (site.key == 'pdf') {
              owner.update(t.widget<PDFDock>(find.byType(PDFDock)).pdf.strokes.clear);
            } else {
              await d.undo();
            }
            await t.pumpAndSettle();
          }
        }
      }
      await fixture.close(t);
    });
  }
  testWidgets('growing a short sheet leaves its origin fixed on contrasting canvas paper', (t) async {
    final owner = await _open(t, Brightness.light);
    owner.update(() {
      owner.tools.paperColor = 0xff191c20;
      owner.document!.cards.first.text = 'A';
    });
    _tool(owner, StudyTool.pen);
    await t.pumpAndSettle();
    final position = _scroll(t).position;
    expect(position.maxScrollExtent, 0);
    for (final local in [const Offset(218, 412), _points['world']!]) {
      final at = _screen(owner, local);
      final g = await _draw(t, at);
      final live = await _pixels(t, owner, at);
      await g.up();
      await t.pump();
      final committed = await _pixels(t, owner, at);
      final color = _sample(live, 0, 0);
      expect(_sample(committed, 0, 0), color);
      expect(color >> 8, (local.dy > 420 ? inkOnDark(_pen) : _pen) & 0xffffff);
      await t.pumpAndSettle();
      expect(position.maxScrollExtent, greaterThan(0));
      expect(position.pixels, 0);
      expect(_sample(await _pixels(t, owner, at), 0, 0), color);
    }
    await fixture.close(t);
  });

  testWidgets('committing a marker preserves dark pen ink on light paper', (t) async {
    final owner = await _open(t, Brightness.light);
    for (final name in ['world', 'top']) {
      final at = _screen(owner, _points[name]!);
      _tool(owner, StudyTool.pen);
      await t.pumpAndSettle();
      await (await _draw(t, at)).up();
      await t.pump();
      final ink = _sample(await _pixels(t, owner, at), 0, 0);
      _tool(owner, StudyTool.highlighter);
      await t.pumpAndSettle();
      final marker = await _draw(t, at);
      final preview = _sample(await _pixels(t, owner, at), 0, 0);
      expect(preview, isNot(ink), reason: name);
      await marker.up();
      await t.pump();
      expect(_sample(await _pixels(t, owner, at), 0, 0), ink, reason: name);
    }
    await fixture.close(t);
  });

  testWidgets('a marker over existing pen ink uses the actual backing color', (t) async {
    final owner = await _open(t, Brightness.dark);
    for (final name in ['top', 'world', 'pdf']) {
      final at = _screen(owner, _points[name]!);
      _tool(owner, StudyTool.pen);
      await t.pumpAndSettle();
      await (await _draw(t, at)).up();
      await t.pump();
      final base = _sample(await _pixels(t, owner, at), 0, 0);
      _tool(owner, StudyTool.highlighter);
      await t.pumpAndSettle();
      final marker = await _draw(t, at);
      final live = _sample(await _pixels(t, owner, at), 0, 0);
      await marker.up();
      await t.pump();
      final committed = _sample(await _pixels(t, owner, at), 0, 0);
      expect(live, committed, reason: name);
      // Yellow is brighter than the dark blue pen in all three channels.
      // It darkens white paper without fading the printed line underneath.
      if (name == 'pdf') {
        expect(committed, base, reason: name);
      } else {
        expect(committed >> 24, greaterThan(base >> 24), reason: name);
      }
    }
    await fixture.close(t);
  });

  testWidgets('cuts show on contact and on the next move, including provisional fragments', (t) async {
    final owner = await _open(t, Brightness.dark);
    final d = owner.document!;
    for (final site in _points.entries) {
      if (site.key == 'scroll') {
        final scroll = _scroll(t);
        scroll.jumpTo(scroll.position.viewportDimension / 2);
      }
      final pdf = site.key == 'pdf';
      final at = _screen(owner, site.value);
      for (final mode in ['partial', 'stroke', 'inverted']) {
        final reason = '${site.key} $mode';
        _tool(owner, StudyTool.pen);
        await t.pumpAndSettle();
        final paper = await _pixels(t, owner, at);
        await (await _draw(t, at)).up();
        await t.pump();
        final written = await _pixels(t, owner, at);
        final kind = mode == 'inverted' ? PointerDeviceKind.invertedStylus : PointerDeviceKind.stylus;
        if (mode != 'inverted') _tool(owner, StudyTool.eraser, mode: mode);
        await t.pumpAndSettle();
        final before = d.strokes.toList();
        if (site.key == 'scroll') d.paperScroll['notes'] = 0;
        final g = await t.startGesture(at - const Offset(32, 0), kind: kind);
        await t.pump();
        final down = await _pixels(t, owner, at);
        final whole = mode == 'stroke';
        expect(_sample(written, -32, 0), isNot(_sample(paper, -32, 0)), reason: reason);
        expect(_sample(down, -32, 0), _sample(paper, -32, 0), reason: reason);
        expect(_sample(down, 32, 0), _sample(whole ? paper : written, 32, 0), reason: reason);
        await g.moveTo(at + const Offset(32, 0));
        await t.pump();
        final drag = await _pixels(t, owner, at);
        for (final x in [-32, 0, 32]) {
          expect(_sample(drag, x, 0), _sample(paper, x, 0), reason: reason);
        }
        expect(_sample(drag, 74, 0), _sample(whole ? paper : written, 74, 0), reason: reason);
        expect(d.committedInk, before, reason: reason);
        if (mode == 'inverted') {
          await g.cancel();
          await t.pump();
          final restored = await _pixels(t, owner, at);
          expect(_sample(restored, 0, 0), _sample(written, 0, 0), reason: reason);
          expect(d.strokes, before, reason: reason);
        } else {
          await g.up();
          await t.pump();
          final lifted = await _pixels(t, owner, at);
          expect(_sample(lifted, 0, 0), _sample(paper, 0, 0), reason: reason);
          if (!pdf) {
            final after = d.strokes.toList();
            await d.undo();
            await t.pumpAndSettle();
            expect(d.strokes, before, reason: reason);
            expect(_sample(await _pixels(t, owner, at), 0, 0), _sample(written, 0, 0), reason: reason);
            d.redo();
            await t.pumpAndSettle();
            expect(d.strokes, after, reason: reason);
            expect(_sample(await _pixels(t, owner, at), 0, 0), _sample(paper, 0, 0), reason: reason);
          }
          if (mode == 'partial') {
            // Touch only the right fragment. The left must vanish with it
            // before lift, including on the canvas-bound page reader.
            _tool(owner, StudyTool.eraser, mode: 'stroke');
            await t.pumpAndSettle();
            final clear = await t.startGesture(at + const Offset(74, 0), kind: kind);
            await t.pump();
            expect(_sample(await _pixels(t, owner, at), -74, 0), _sample(paper, -74, 0), reason: reason);
            await clear.up();
            await t.pump();
          }
        }
        if (pdf) {
          owner.update(t.widget<PDFDock>(find.byType(PDFDock)).pdf.strokes.clear);
        } else {
          while (d.canUndo) {
            await d.undo();
          }
        }
      }
    }
    await fixture.close(t);
  });
}
