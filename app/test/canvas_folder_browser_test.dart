import 'dart:async';
import 'dart:typed_data';

import 'package:coursive/core/api.dart';
import 'package:coursive/features/library/canvas_folder_browser.dart';
import 'package:coursive/features/study_canvas/study_page_tabs.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FolderApi extends Api {
  FolderApi() : super('', '');
  final changes = StreamController<Map<String, dynamic>>.broadcast();
  final originals = <String, List<int>>{};

  @override
  Stream<Map<String, dynamic>> sse(
    String path, {
    String method = 'GET',
    Object? body,
  }) => changes.stream;

  @override
  Future<Map> listCanvasFolder(
    String id, [
    String path = '',
    String query = '',
  ]) async => {
    'library_dir': 'notebooks/example/materials',
    'items': [
      for (final rel in originals.keys)
        if (rel.contains(query)) {'path': rel, 'directory': false},
    ],
  };

  @override
  Future<dynamic> uploadCanvasFile(
    String id,
    String path,
    Stream<List<int>> bytes,
    int length,
  ) async {
    originals[path] = await bytes.expand((s) => s).toList();
    changes.add({'type': 'canvas_folder_changed'});
  }

  @override
  Future<Map> moveCanvasFile(String id, String path, String to) async {
    originals[to] = originals.remove(path)!;
    changes.add({'type': 'canvas_folder_changed'});
    return {'path': to};
  }

  @override
  Future<Map> canvasTabs(String id) async => {
    'tabs': [
      {'id': 'main', 'title': 'Overview'},
      {'id': 'mid', 'title': 'Midterm'},
    ],
  };
}

void main() {
  testWidgets(
    'batch drop, rename in the library, and place from the live drawer',
    (t) async {
      final api = FolderApi();
      addTearDown(api.changes.close);
      final placed = <String>[];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                Expanded(
                  child: CanvasFolderBrowser(
                    api: api,
                    canvas: 'main',
                    libraryRoot: null,
                  ),
                ),
                Expanded(
                  child: CanvasFolderBrowser(
                    api: api,
                    canvas: 'mid',
                    libraryRoot: null,
                    onPlace: placed.add,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final drop = t.widget<DropTarget>(find.byType(DropTarget).first);
      drop.onDragDone!(
        DropDoneDetails(
          files: [
            for (final name in [
              'draft.md',
              'worker.py',
              'lecture.mp4',
              'handout.pdf',
            ])
              DropItemFile.fromData(Uint8List.fromList([1, 2, 3]), path: name),
          ],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      expect(placed, isEmpty);
      final row = find.byKey(const ValueKey('material-entry-draft.md'));
      expect(row, findsNWidgets(2));
      await t.tap(
        find.descendant(
          of: row.first,
          matching: find.byType(PopupMenuButton<String>),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byType(PopupMenuItem<String>));
      await t.pumpAndSettle();
      await t.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'revised.md',
      );
      await t.tap(find.byType(FilledButton));
      await t.pumpAndSettle();
      await t.pump(const Duration(milliseconds: 250));
      final revised = find.byKey(const ValueKey('material-entry-revised.md'));
      expect(row, findsNothing);
      expect(revised, findsNWidgets(2));
      expect(api.originals['revised.md'], [1, 2, 3]);
      await t.tap(
        find.descendant(
          of: revised.last,
          matching: find.byType(PopupMenuButton<String>),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(
        find.byWidgetPredicate(
          (w) => w is PopupMenuItem<String> && w.value == 'place',
        ),
      );
      await t.pumpAndSettle();
      expect(placed, ['revised.md']);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('wide toolbar selects a named page directly', (t) async {
    final api = FolderApi(), selected = <Map>[];
    addTearDown(api.changes.close);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CanvasPageTabs(
            api: api,
            id: 'main',
            select: selected.add,
            expanded: true,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Midterm'));
    expect(selected.single['id'], 'mid');
  });
}
