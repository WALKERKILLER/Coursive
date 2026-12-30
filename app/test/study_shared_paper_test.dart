import 'dart:async';
import 'dart:io';

import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:coursive/features/study_canvas/study_canvas_surface.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:coursive/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/pdf_dock.dart' show TestPDF;
import 'support/study_canvas.dart';

const board = '0123456789abcdef0123456789abcdef';

class _FolderApi extends FixtureApi {
  _FolderApi(super.doc);
  @override
  Future<Map> listCanvasFolder(String id, [String path = '', String query = '']) async => {
    'library_dir': 'spaces/os/materials',
    'canvas_dir': 'spaces/os/canvases/topic',
    'items': <dynamic>[],
  };
}

void main() {
  for (final (name, source, original) in [
    ('a shared PDF', 'materials/files/book.pdf', 'spaces/os/materials/files/book.pdf'),
    (
      'an imported PDF',
      'spaces/os/canvases/topic/study-assets/a/source.pdf',
      'spaces/os/canvases/topic/study-assets/a/source.pdf',
    ),
  ]) {
    testWidgets('$name opens from its workspace and adopts the earlier annotated copy', (t) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await UiPrefs.load();
      final root = (await t.runAsync(() => Directory.systemTemp.createTemp('coursive-paper-')))!;
      addTearDown(() => root.deleteSync(recursive: true));
      final earlier = File('${root.path}/notebooks/$board/courseware/Book · 批注版.pdf')
        ..createSync(recursive: true)
        ..writeAsStringSync('annotated');
      final doc = StudyDocument()..zoom = 1;
      doc.cards.add(
        StudyCard(
          id: 'book',
          type: 'pdfdoc',
          layer: 'main',
          title: 'Book.pdf',
          source: source,
          pageAspect: 1.2,
          rect: const Rect.fromLTWH(220, 180, 580, 420),
          page: 1,
          pageCount: 2,
        ),
      );
      final opened = Completer<(String, String)>();
      t.view.physicalSize = const Size(1400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(buildScheme(prefs, Brightness.light), prefs),
          home: Scaffold(
            body: StudyCanvasSurface(
              prefs: prefs,
              child: StudyCanvas.notebook(
                api: _FolderApi(doc.json()),
                id: board,
                name: 'Topic',
                pdfLibraryRoot: root.path,
                openCanvasPDF: (from, to) async {
                  opened.complete((from, to));
                  return TestPDF();
                },
                onBack: () {},
              ),
            ),
          ),
        ),
      );
      await t.runAsync(() async {
        // File work finishes on the real event loop, its callbacks in a frame.
        for (var i = 0; i < 100 && !opened.isCompleted; i++) {
          await t.pump();
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      expect(opened.isCompleted, isTrue);
      final (from, to) = await opened.future;
      expect(from, '${root.path}/$original');
      expect(to, '${root.path}/spaces/os/canvases/topic/courseware/Book · 批注版.pdf');
      expect(File(to).readAsStringSync(), 'annotated');
      expect(earlier.existsSync(), isFalse);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  }
}
