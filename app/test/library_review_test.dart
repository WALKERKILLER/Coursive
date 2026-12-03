import 'package:coursive/core/models.dart';
import 'package:coursive/features/library/canvas_folders.dart';
import 'package:coursive/l10n/l10n.dart';

import 'canvas_folder_browser_test.dart' show FolderApi;

import 'package:coursive/features/courseware/course_files.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _CatalogApi extends FolderApi {
  final requests = <String?>[];

  @override
  Future<dynamic> libraryCatalog({String? courseId}) async {
    requests.add(courseId);
    return [
      {'name': 'Lab 4.pdf', 'path': '$courseId/Lab 4.pdf'},
    ];
  }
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
    'changing course changes the original file used for opening and dragging',
    (tester) async {
      final api = _CatalogApi();
      String? opened;
      Widget files(String course) => MaterialApp(
        home: Scaffold(
          body: CourseFiles(
            api: api,
            courseId: course,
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
      }
      expect(api.requests, ['math', 'os']);
    },
  );
}
