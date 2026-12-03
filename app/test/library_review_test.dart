import 'package:coursive/core/models.dart';
import 'package:coursive/features/library/canvas_folders.dart';
import 'package:coursive/l10n/l10n.dart';

import 'canvas_folder_browser_test.dart' show FolderApi;
import 'canvas_start_test.dart' as fixture show pump;

import 'package:coursive/features/study_canvas/canvas_page.dart';
import 'package:coursive/features/library/markdown_material.dart';

import 'package:coursive/features/courseware/course_files.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _canvasId = 'nb:0123456789abcdef0123456789abcdef';

class _CatalogApi extends FolderApi {
  final requests = <String?>[];

  @override
  Future<dynamic> libraryCatalog({String? courseId}) async {
    requests.add(courseId);
    return _rows(courseId);
  }

  @override
  Future<dynamic> listCanvasMaterials(String id) async {
    requests.add(id);
    return _rows(id.substring(4))
        .where((file) => file['canvas_id'] == null)
        .toList();
  }

  List<Map<String, String>> _rows(String? courseId) => [
    {
      'name': 'Lab 4.pdf',
      'path': '$courseId/Lab 4.pdf',
      'lecture_id': 'lecture-4',
      'lecture': 'Laboratory',
    },
    {
      'name': 'Board',
      'canvas_id': _canvasId,
      'path': 'notebooks/0123456789abcdef0123456789abcdef/study-canvas.json',
    },
    {
      'name': 'Note',
      'note_id': 'registered-note',
      'path': '$courseId/notes/fixture.md',
    },
  ];
}

class _CourseHomeApi extends _CatalogApi {
  @override
  Future<dynamic> listCanvases({
    String? packId,
    String? query,
    int? limit,
  }) async => [];

  @override
  Future<Map> courseCanvasHome(String id) async => {
    'id': 'nb:home',
    'title': 'Course folder',
  };
}

void main() {
  testWidgets(
    'course folder retains the source course when opening its original files',
    (tester) async {
      final api = _CourseHomeApi();
      addTearDown(api.changes.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CanvasFolders(
              api: api,
              courses: [
                Course({'id': 'os', 'title': 'OS'}),
              ],
              libraryRoot: null,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('OS'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.folderCourseSources));
      await tester.pumpAndSettle();
      expect(find.text('os/Lab 4.pdf'), findsOneWidget);
      expect(api.requests, ['os']);
    },
  );

  testWidgets(
    'filtering course originals retains lecture grouping and resets between courses',
    (t) async {
      final api = _CatalogApi();
      addTearDown(api.changes.close);
      Widget files(String course) => MaterialApp(
        home: Scaffold(
          body: CourseFiles.forCanvas(
            api: api,
            canvasId: 'lec:$course',
            currentLecture: 'lecture-4',
            onOpen: (_) {},
          ),
        ),
      );
      await t.pumpWidget(files('os'));
      await t.pumpAndSettle();
      expect(find.text(l10n.courseCurrentFiles('Laboratory')), findsOneWidget);
      expect(find.text(l10n.courseSharedFiles), findsOneWidget);
      await t.enterText(find.byType(TextField), 'LAB');
      await t.pump();
      expect(find.text('Lab 4.pdf'), findsOneWidget);
      expect(find.text(l10n.courseSharedFiles), findsNothing);
      await t.enterText(find.byType(TextField), 'missing');
      await t.pump();
      expect(find.text(l10n.folderNoResults), findsOneWidget);
      await t.pumpWidget(files('math'));
      await t.pumpAndSettle();
      expect(find.text('math/Lab 4.pdf'), findsOneWidget);
      expect(find.text('missing'), findsNothing);
      expect(api.requests, ['lec:os', 'lec:math']);
    },
  );

  for (final title in ['Board', 'Note']) {
    testWidgets('course catalog opens $title in its owning reader', (t) async {
      final api = _CatalogApi();
      addTearDown(api.changes.close);
      await fixture.pump(t, CourseFiles(api: api, courseId: 'os'));
      await t.pumpAndSettle();
      await t.tap(find.text(title));
      await t.pumpAndSettle();
      if (title == 'Board') {
        expect(t.widget<CanvasPage>(find.byType(CanvasPage)).id, _canvasId);
      } else {
        expect(
          t
              .widget<MarkdownMaterialPage>(find.byType(MarkdownMaterialPage))
              .noteId,
          'registered-note',
        );
      }
    });
  }

  testWidgets(
    'changing course changes the original file used for opening and dragging',
    (tester) async {
      final api = _CatalogApi();
      addTearDown(api.changes.close);
      String? opened;
      Widget files(String course) => MaterialApp(
        home: Scaffold(
          body: CourseFiles.forCanvas(
            api: api,
            canvasId: 'lec:$course',
            onOpen: (path) => opened = path,
            dragFile: (path, tile) =>
                KeyedSubtree(key: ValueKey(path), child: tile),
          ),
        ),
      );
      for (final course in ['math', 'os']) {
        await tester.pumpWidget(files(course));
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('$course/Lab 4.pdf')), findsOneWidget);
        await tester.tap(find.text('Lab 4.pdf'));
        expect(opened, '$course/Lab 4.pdf');
        expect(find.text('Board'), findsNothing);
        await tester.tap(find.text('Note'));
        expect(opened, '$course/notes/fixture.md');
      }
      expect(api.requests, ['lec:math', 'lec:os']);
    },
  );
}
