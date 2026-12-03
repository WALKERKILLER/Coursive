import 'dart:io';
import 'dart:convert';
import 'package:flutter/services.dart';

import 'package:flutter/material.dart';

import 'package:coursive/features/player/pdf_dock.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:coursive/core/api.dart' show ApiError;
import 'package:coursive/features/study_canvas/study_canvas_papers.dart';
import 'pdf_dock_test.dart' show TestPDF;

import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/features/study_canvas/study_canvas_surface.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:coursive/theme/theme.dart';
import 'study_canvas_ui_test.dart' show FixtureApi;

const bookId = '0123456789abcdef0123456789abcdef';
const canvasId = 'nb:$bookId';
const assetDir = 'notebooks/$bookId/study-assets/abc';

class _NotebookApi extends FixtureApi {
  _NotebookApi() : super(StudyDocument().json());
  @override
  Future<dynamic> readCanvasDocument(String id) async {
    expect(id, canvasId);
    return doc;
  }

  @override
  Future<dynamic> saveCanvasDocument(String id, Map body) async {
    expect(id, canvasId);
    return doc = {
      ...Map<String, dynamic>.from(body),
      'revision': (doc['revision'] as int) + 1,
      'base_hash': 'saved',
    };
  }
}

class _DeniedPageApi extends _NotebookApi {
  @override
  Future<dynamic> canvasPdfPage(String id, String source, int page) async {
    throw ApiError(403, 'denied');
  }
}

void main() {
  test('only a canonical notebook ID identifies a local asset directory', () {
    final api = _NotebookApi();
    expect(CanvasHostAdapter.notebook(api, canvasId).storageDirectory, 'notebooks/$bookId');
    for (final invalid in [bookId, 'nb:../escape', 'nb:$bookId/../other']) {
      final host = CanvasHostAdapter.notebook(api, invalid);
      expect(host.id, invalid);
      expect(host.storageDirectory, isNull);
    }
  });

  testWidgets('Android canvas recovery uses the document picker', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await UiPrefs.load();
    final canvasKey = GlobalKey<StudyCanvasState>();
    const channel = MethodChannel('coursive/android');
    final messenger = tester.binding.defaultBinaryMessenger;
    final exports = <File>[];
    var save = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'saveAs');
      expect(call.arguments['name'], '学习画布-$bookId.json');
      expect(call.arguments['mime'], 'application/json');
      final exported = File(call.arguments['path'] as String);
      expect(
        jsonDecode(exported.readAsStringSync()),
        canvasKey.currentState!.document!.json(),
      );
      exports.add(exported);
      return save;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudyCanvasSurface(
            prefs: prefs,
            child: StudyCanvas(
              key: canvasKey,
              host: CanvasHostAdapter.notebook(_NotebookApi(), canvasId),
              title: 'Canvas',
              onBack: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> export() async {
      await tester.runAsync(() => canvasKey.currentState!.exportRecovery());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(exports.last.existsSync(), isFalse);
    }

    await export();
    expect(find.byType(SnackBar), findsNothing);
    save = true;
    await export();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(exports, hasLength(2));
    expect(exports.first.path, isNot(exports.last.path));
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  test('a PDF and expanded page release one shared native copy after saving its last stroke', () async {
    final root = await Directory.systemTemp.createTemp('coursive-paper-');
    addTearDown(() => root.delete(recursive: true));
    final copies = <TestPDF>[];
    final papers = StudyCanvasPapers(
      host: () => CanvasHostAdapter.notebook(_NotebookApi(), canvasId),
      libraryRoot: () => root.path,
      openNative: (source, output) async {
        final pdf = TestPDF();
        copies.add(pdf);
        return pdf;
      },
    );
    final card = StudyCard(id: 'book', type: 'pdf', layer: 'main',
      rect: Rect.zero, source: '$assetDir/source.pdf', title: 'File');
    final detached = StudyCard.fromJson({
      ...card.json(), 'id': 'detached', 'page_only': true, 'page': 2, 'page_count': 2,
    });
    final first = papers.acquire(card), second = papers.acquire(detached);
    final pdf = await first.document;
    expect(await second.document, same(pdf));
    pdf.strokes.add(DockStroke(1, [Offset.zero, const Offset(.3, .6)]));
    await first.release();
    expect(pdf.cache.existsSync(), isTrue);
    await second.release();
    expect(pdf.savedCount, 1);
    expect(pdf.cache.existsSync(), isFalse);
    final reopened = papers.acquire(card);
    expect(await reopened.document, isNot(same(pdf)));
    expect(copies.length, 2);
    await reopened.release();
    await papers.close();
  });

  test('a rejected PDF page never opens the native renderer', () async {
    final host = CanvasHostAdapter.notebook(_DeniedPageApi(), canvasId);
    final papers = StudyCanvasPapers(
      host: () => host,
      libraryRoot: () => fail('read local library after denial'),
      openNative: (_, _) async => fail('opened native renderer after denial'),
    );
    final card = StudyCard(id: 'slides', type: 'pdf', layer: 'main',
        rect: const Rect.fromLTWH(0, 0, 300, 300), source: '$assetDir/source.pdf');
    await expectLater(papers.expandedPage(card, 1, native: true),
        throwsA(isA<ApiError>().having((e) => e.status, 'status', 403)));
    await papers.close();
  });

  testWidgets('PDF scroll and ink stay inside the canvas card', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await UiPrefs.load(), api = _NotebookApi();
    final tmp = await t.runAsync(
      () => Directory.systemTemp.createTemp('coursive-card-test-'),
    );
    final folder = Directory('${tmp!.path}/notebooks/$bookId');
    final obstructed = File('${folder.path}/courseware');
    await t.runAsync(() async {
      await folder.create(recursive: true);
      await obstructed.create();
    });
    final pdf = TestPDF(), replacement = TestPDF();
    final doc = StudyDocument()..zoom = 1;
    doc.cards.add(
      StudyCard(
        id: 'slides',
        type: 'pdf',
        layer: 'main',
        title: 'Lecture.pdf',
        source: '$assetDir/source.pdf',
        path: '$assetDir/page-1.png',
        pageAspect: 1.2,
        rect: const Rect.fromLTWH(220, 180, 580, 420),
        page: 1,
        pageCount: 4,
      ),
    );
    api.doc = doc.json();
    final canvasKey = GlobalKey<StudyCanvasState>();
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(buildScheme(prefs, Brightness.light), prefs),
        home: Scaffold(
          body: StudyCanvasSurface(
            prefs: prefs,
            child: StudyCanvas(
              key: canvasKey,
              host: CanvasHostAdapter.notebook(api, canvasId),
              title: 'Canvas',
              pdfLibraryRoot: tmp.path,
              openCanvasPDF: (src, out) async {
                if (src.endsWith('/replacement.pdf')) return replacement;
                expect(out, endsWith('courseware/Lecture · 批注版.pdf'));
                return pdf;
              },
              onBack: () {},
            ),
          ),
        ),
      ),
    );
    await t.pump();
    final retry = find.textContaining(l10n.commonRetry);
    // The fixture uses the real filesystem. Pump frames until the renderer
    // publishes its state, even when other suites are competing for disk I/O.
    Future<void> waitForReaderState(Finder state) async {
      final elapsed = Stopwatch()..start();
      while (state.evaluate().isEmpty && elapsed.elapsed < const Duration(seconds: 10)) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump();
      }
      expect(state, findsOneWidget);
    }
    await waitForReaderState(retry);
    await t.runAsync(obstructed.delete);
    await t.tap(retry);
    await t.pump();
    final reader = find.descendant(
      of: find.byKey(const ValueKey('study-card/slides')),
      matching: find.byType(PDFDock),
    );
    await waitForReaderState(reader);
    final list = find.descendant(of: reader, matching: find.byType(ListView));
    final before = canvasKey.currentState!.document!.camera;
    await t.drag(list, const Offset(0, -210), kind: PointerDeviceKind.touch);
    await t.pump(const Duration(seconds: 1));
    expect(canvasKey.currentState!.document!.camera, before);
    final pos = t
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)),
        )
        .position;
    expect(pos.pixels, greaterThan(100));
    expect(pdf.strokes, isEmpty);
    final marker = find.byKey(const ValueKey('study-pen-4'));
    final listener = t.renderObject(find.byKey(const ValueKey('study-input')));
    for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.stylus]) {
      final tool = kind == PointerDeviceKind.mouse
          ? find.byKey(const ValueKey('study-pen-1'))
          : marker;
      final hit = t.hitTestOnBinding(t.getCenter(tool)).path;
      expect(hit.any((entry) => identical(entry.target, listener)), isFalse);
      final pick = await t.startGesture(t.getCenter(tool), kind: kind);
      await pick.up();
      await t.pumpAndSettle();
    }
    expect(pdf.strokes, isEmpty);
    expect(canvasKey.currentState!.document!.strokes, isEmpty);
    final offset = pos.pixels;
    await t.dragFrom(
      t.getCenter(list),
      const Offset(30, 15),
      kind: PointerDeviceKind.stylus,
    );
    await t.pump();
    expect(pdf.strokes.length, 1);
    await t.pump(const Duration(milliseconds: 650));
    expect(pdf.savedCount, 1);
    final mark = pdf.strokes.single;
    expect(mark.marker && mark.square, isTrue);
    expect(
      mark.argb,
      const Color(0xffffd34f).withValues(alpha: .35).toARGB32(),
    );
    expect(mark.width, greaterThan(.003));
    expect(canvasKey.currentState!.document!.strokes, isEmpty);
    expect(pos.pixels, offset);
    await t.tap(find.byTooltip('PDF 视图'));
    await t.pumpAndSettle();
    await t.tap(find.text('左右翻页').last);
    await t.pumpAndSettle();
    expect(find.byType(PageView), findsOneWidget);
    expect(
      canvasKey.currentState!.document!.cards.single.json()['pdf_paged'],
      true,
    );
    await t.tap(find.byTooltip('PDF 视图'));
    await t.pumpAndSettle();
    await t.tap(find.text('上下滚动').last);
    await t.pumpAndSettle();
    expect(
      find.descendant(of: reader, matching: find.byType(ListView)),
      findsOneWidget,
    );
    await t.pump(const Duration(seconds: 2));
    final activeScroll = t
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)),
        )
        .position;
    final actual = canvasKey.currentState!.document!;
    final center = t.getCenter(list);
    final savedOffset = activeScroll.pixels;
    final a = await t.startGesture(center - const Offset(60, 0), pointer: 51);
    final b = await t.startGesture(center + const Offset(60, 0), pointer: 52);
    await t.pump();
    await a.moveBy(const Offset(-30, -20));
    await b.moveBy(const Offset(30, 20));
    await t.pump();
    expect(actual.zoom, greaterThan(1.45));
    expect(activeScroll.pixels, closeTo(savedOffset, 1));
    await a.up();
    await b.up();
    await t.pumpAndSettle();
    expect(await canvasKey.currentState!.flush(), isTrue);
    final remote = StudyDocument.fromJson(api.doc);
    remote.cards.single
      ..source = '$assetDir/replacement.pdf'
      ..title = 'Replacement.pdf';
    api.doc = {...remote.json(), 'revision': remote.revision + 1, 'base_hash': 'remote'};
    void sync() => api.syncEvents.add({
      'type': 'sync_done', 'data': {'downloaded': 1},
    });
    final stylus = await t.startGesture(t.getCenter(list), kind: PointerDeviceKind.stylus);
    await stylus.moveBy(const Offset(12, 6));
    sync();
    await t.pump();
    expect(canvasKey.currentState!.document!.cards.single.source, '$assetDir/source.pdf');
    await stylus.up();
    sync();
    await t.pump();
    await waitForReaderState(find.byWidgetPredicate(
      (widget) => widget is PDFDock && identical(widget.pdf, replacement),
    ));
    expect(replacement.strokes, isEmpty);
    expect(pdf.savedCount, 2);
    await t.pumpWidget(const SizedBox());
    await t.runAsync(() => tmp.delete(recursive: true));
  });
  testWidgets('draw, pan and reopen a notebook without a lecture player', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await UiPrefs.load(), api = _NotebookApi();
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Future<StudyCanvasState> open() async {
      final key = GlobalKey<StudyCanvasState>();
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(buildScheme(prefs, Brightness.light), prefs),
          home: Scaffold(
            body: StudyCanvasSurface(
              prefs: prefs,
              child: StudyCanvas(
                key: key,
                host: CanvasHostAdapter.notebook(api, canvasId),
                title: 'Test',
                onBack: () {},
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      return key.currentState!;
    }

    final state = await open();
    expect(state.document!.cards, isEmpty);
    final pen = await t.startGesture(
      const Offset(500, 360),
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveBy(const Offset(75, 64));
    await pen.up();
    await t.pump(const Duration(seconds: 1));
    expect(state.document!.strokes, isNotEmpty);
    await t.tap(find.byKey(const ValueKey('study-tool-select')));
    await t.pump();
    final before = state.document!.camera;
    await t.dragFrom(const Offset(800, 420), const Offset(90, -70));
    final camera = state.document!.camera;
    expect(camera, isNot(before));
    expect(await state.flush(), true);
    final n = state.document!.strokes.length;
    await t.pumpWidget(const SizedBox());
    final reopened = await open();
    expect(reopened.document!.strokes.length, n);
    expect(reopened.document!.camera, camera);
    await t.pumpWidget(const SizedBox());
  });
}
