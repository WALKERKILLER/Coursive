import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/study_canvas.dart';

const board = '0123456789abcdef0123456789abcdef';

class CourseApi extends FixtureApi {
  CourseApi(super.doc, this.linked);
  List<String> linked;
  final queries = <String>[];

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    queries.add('$path ${query ?? ''}');
    if (path == '/api/canvases/$board') return {'id': board, 'pack_ids': linked};
    if (path == '/api/courses') {
      return [
        {'id': 'os', 'title': '操作系统'},
        {'id': 'old', 'title': '旧课', 'hidden': true},
      ];
    }
    if (path.startsWith('/api/library/catalog?course_id=')) {
      final id = path.split('=').last;
      return [
        {'name': '$id.pdf', 'path': 'spaces/$id/$id.pdf', 'file_type': 'pdf', 'category': '$id 课件', 'course_id': id},
      ];
    }
    if (path == '/api/notes') {
      return [
        {
          'id': 'n-${query!['course_id']}',
          'title': '${query['course_id']} 笔记',
          'body': '',
          'course_id': query['course_id'],
        },
      ];
    }
    return super.get(path, query);
  }

  @override
  Future<dynamic> patchCanvas(String id, Map<String, dynamic> changes) async {
    linked = (changes['pack_ids'] as List).cast<String>();
    return {'id': id, 'pack_ids': linked};
  }
}

Map<String, dynamic> emptyBoard() => {
  'version': 3,
  'revision': 0,
  'layers': [
    {'id': 'main', 'name': '主图层', 'visible': true, 'locked': false},
  ],
  'objects': <dynamic>[],
  'strokes': <dynamic>[],
  'connections': <dynamic>[],
};

final shelfButton = find.byKey(const ValueKey('study-open-shelf'));

void main() {
  testWidgets('a linked canvas opens the shelf with every linked course', (t) async {
    final api = CourseApi(emptyBoard(), ['os', 'math']);
    await open(t, api, notebookId: board);
    await t.tap(shelfButton);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('study-shelf-transcript')), findsNothing);
    expect(find.byKey(const ValueKey('study-fan-os 课件')), findsOneWidget);
    expect(find.byKey(const ValueKey('study-fan-math 课件')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('study-shelf-notes')));
    await t.pumpAndSettle();
    expect(find.text('os 笔记'), findsOneWidget);
    expect(find.text('math 笔记'), findsOneWidget);
    await close(t);
  });

  testWidgets('a canvas without a course explains why and can link one', (t) async {
    final api = CourseApi(emptyBoard(), []);
    await open(t, api, notebookId: board);
    expect(shelfButton, findsNothing);
    await t.tap(find.byTooltip('页面与材料'));
    await t.pumpAndSettle();
    expect(find.text('这个画布还没有关联课程'), findsOneWidget);
    await t.tap(find.text('关联课程'));
    await t.pumpAndSettle();
    expect(find.text('旧课'), findsNothing);
    await t.tap(find.text('操作系统'));
    await t.pumpAndSettle();
    expect(api.linked, ['os']);
    expect(shelfButton, findsOneWidget);
    await close(t);
  });

  testWidgets('a course linked elsewhere appears without reopening the canvas', (t) async {
    final api = CourseApi(emptyBoard(), []);
    await open(t, api, notebookId: board);
    api.linked = ['os'];
    api.syncEvents.add({
      'type': 'canvas_changed',
      'data': {'canvas_id': board},
    });
    await t.pumpAndSettle();
    expect(shelfButton, findsOneWidget);
    await close(t);
  });
}
