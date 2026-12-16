import 'dart:async';

import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/core/models.dart';
import 'package:coursive/features/library/markdown_material.dart';
import 'package:coursive/features/library/markdown_focus_reader.dart';
import 'package:coursive/features/materials/materials_page.dart';

import 'support/shell_fixture.dart' as shell;
import 'support/desk_capture.dart';

import 'package:coursive/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _Api extends Api {
  _Api() : super('http://localhost', 'synthetic');
  final writes = <Map>[];
  final replies = <Completer<Map>>[];
  final reads = <Completer<Map>>[];

  @override
  Future<dynamic> put(String path, Object body) {
    expect(path, '/api/notes');
    writes.add(body as Map);
    final reply = Completer<Map>();
    replies.add(reply);
    return reply.future;
  }

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) {
    expect(path, '/api/notes/n1');
    final reply = Completer<Map>();
    reads.add(reply);
    return reply.future;
  }
}

class _App extends AppState {
  _App() : super(DaemonService());
  @override
  final _Api api = _Api();
  final changes = StreamController<Map<String, dynamic>>.broadcast();
  @override
  Stream<Map<String, dynamic>> get events => changes.stream;
}

void main() {
  late _App app;
  late List<Note> saved;
  setUp(() {
    app = _App();
    saved = [];
  });
  tearDown(() async {
    await app.changes.close();
    app.dispose();
  });
  Future<void> open(
    WidgetTester tester, {
    bool existing = true,
    String lectureId = '',
  }) => tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        home: Scaffold(
          body: MarkdownNoteForm(
            note: existing
                ? Note({'id': 'n1', 'title': '算法', 'body': '初稿'})
                : null,
            lectureId: lectureId,
            onSaved: saved.add,
          ),
        ),
      ),
    ),
  );
  testWidgets(
    'materials opens the course workspace, places selected files, and reads search hits',
    (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final capture = GlobalKey();
      await loadDeskCaptureFonts(t);
      final (api, _) = await shell.pump(
        t,
        const MaterialsPage(),
        capture: capture,
        searchHits: [
          {'kind': 'note', 'title': 'Search result', 'note_id': 'n1'},
          {
            'kind': 'transcript',
            'title': 'A transcript match',
            'lecture_id': 'lecture',
            'start_ms': 5000,
          },
        ],
      );
      api.responses['/api/library'] = {
        'stats': {'local_lectures': 3, 'bytes': 1024},
      };
      await t.tap(find.byKey(const ValueKey('materials-more')));
      await t.pumpAndSettle();
      await t.tap(find.text(l10n.spaceStorageIndex));
      await t.pumpAndSettle();
      expect(find.textContaining('3 ${l10n.libraryStatLocal}'), findsOneWidget);
      await t.tap(find.text(l10n.libraryReindex));
      await t.pumpAndSettle();
      expect(api.reindexes, 1);
      expect(find.text(l10n.libraryReindexed(3)), findsOneWidget);
      await t.tap(find.text(l10n.commonClose));
      await t.pumpAndSettle();
      api.responses['/api/notes/n1'] = {
        'id': 'n1',
        'title': 'Saved note',
        'body': 'Original body',
      };
      api.responses['${api.canvasPath('course:new')}/folder'] = {
        'library_dir': 'courses/new',
        'items': [
          {'path': 'handout.pdf', 'directory': false},
          {'path': 'summary.md', 'directory': false},
        ],
      };
      api.responses['/api/courses/new/lectures'] = {
        'course': {'id': 'new', 'title': 'Current Pack'},
        'lectures': [
          {
            'id': 'intro',
            'course_id': 'new',
            'title': 'Introduction',
            'has_playback': true,
          },
        ],
      };
      api.responses['/api/notes'] = [];
      api.canvases = [
        {
          'id': 'nb:${shell.fixtureNotebook}',
          'title': 'Reading notes',
          'kind': 'notebook',
          'pack_ids': ['new'],
        },
      ];
      await t.tap(find.text('Current Pack'));
      await t.pumpAndSettle();
      expect(find.text(l10n.courseCanvases), findsOneWidget);
      expect(find.text('Reading notes'), findsOneWidget);
      api.canvases = [
        {...api.canvases.single, 'title': 'Seminar notes'},
      ];
      api.syncEvents.add({'type': 'canvas_changed', 'data': {}});
      await t.pumpAndSettle();
      expect(find.text('Seminar notes'), findsOneWidget);
      await captureDeskWidget(t, capture, 'COURSIVE_COURSE_CAPTURE');
      await t.ensureVisible(find.text(l10n.courseMaterialsFolder));
      await t.tap(find.text(l10n.courseMaterialsFolder));
      await t.pumpAndSettle();
      expect(find.text('handout.pdf'), findsOneWidget);
      for (final name in ['handout.pdf', 'summary.md']) {
        await t.tap(
          find.descendant(
            of: find.byKey(ValueKey('material-entry-$name')),
            matching: find.byType(Checkbox),
          ),
        );
        await t.pump();
      }
      await t.tap(find.byTooltip(l10n.coursePlaceItems));
      await t.pumpAndSettle();
      await t.tap(find.text(l10n.coursePlaceInNew));
      await t.pumpAndSettle();
      expect(api.placements.single['files'], ['handout.pdf', 'summary.md']);
      expect(api.placements.single['course_id'], 'new');
      await t.tap(find.byTooltip(l10n.commonBack).first);
      await t.pumpAndSettle();
      await t.pageBack();
      await t.pumpAndSettle();
      await t.pageBack();
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'query');
      await t.pump();
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      expect(find.text('A transcript match'), findsOneWidget);
      await t.tap(find.text('Search result'));
      await t.pumpAndSettle();
      expect(find.byType(MarkdownFocusReader), findsOneWidget);
      expect(find.text('Original body', findRichText: true), findsOneWidget);
      await t.tap(find.byTooltip(l10n.commonEdit));
      await t.pumpAndSettle();
      expect(find.byType(MarkdownNoteForm), findsOneWidget);
      expect(
        t.widget<TextField>(find.byKey(const ValueKey('e'))).controller!.text,
        'Original body',
      );
    },
  );

  final title = find.byType(TextField).first;
  final body = find.byKey(const ValueKey('e'));
  final save = find.text(l10n.commonSave);
  testWidgets(
    'typing during a save remains a draft based on the acknowledged body',
    (tester) async {
      await open(tester, existing: false, lectureId: 'lecture');
      await tester.enterText(body, '第一版');
      await tester.pump();
      await tester.tap(save);
      expect(app.api.writes.single['lecture_id'], 'lecture');
      await tester.enterText(body, '第二版');
      await tester.enterText(title, '新标题');
      app.api.replies.single.complete({
        'id': 'n1',
        'title': '未命名笔记',
        'body': '第一版',
      });
      await tester.pump();
      expect(saved.single.body, '第一版');
      expect(tester.widget<TextField>(body).controller!.text, '第二版');
      await tester.pump();
      await tester.tap(save);
      expect(app.api.writes.last, containsPair('id', 'n1'));
      expect(app.api.writes.last, containsPair('base_body', '第一版'));
      expect(app.api.writes.last, containsPair('base_title', '未命名笔记'));
      expect(app.api.writes.last, containsPair('title', '新标题'));
      expect(app.api.writes.last, containsPair('body', '第二版'));
      app.api.replies.last.complete({
        'id': 'n1',
        'title': '新标题',
        'body': '第二版',
      });
      await tester.pump();
    },
  );
  testWidgets('a refresh started before a save cannot replace the saved note', (
    tester,
  ) async {
    await open(tester);
    app.changes.add({'type': 'notes_changed'});
    await tester.pump();
    await tester.enterText(body, '已保存');
    await tester.pump();
    await tester.tap(save);
    app.api.replies.single.complete({'id': 'n1', 'title': '算法', 'body': '已保存'});
    await tester.pump();
    app.api.reads.single.complete({'id': 'n1', 'title': '算法', 'body': '初稿'});
    await tester.pump();
    expect(tester.widget<TextField>(body).controller!.text, '已保存');
  });
  testWidgets(
    'a failed conflict copy keeps the original guard for a later save',
    (tester) async {
      await open(tester);
      await tester.enterText(body, '本地修改');
      await tester.pump();
      await tester.tap(save);
      app.api.replies.single.completeError(ApiError(409, 'conflict'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('另存为新笔记'));
      await tester.pump();
      expect(app.api.writes.length, 2);
      expect(app.api.writes.last.containsKey('id'), isFalse);
      app.api.replies.last.completeError(ApiError(503, 'unavailable'));
      await tester.pump();
      await tester.pumpAndSettle();
      tester
          .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
          .removeCurrentSnackBar();
      await tester.pumpAndSettle();
      await tester.tap(save);
      expect(app.api.writes.last['id'], 'n1');
      expect(app.api.writes.last['base_body'], '初稿');
      expect(app.api.writes.last['body'], '本地修改');
      app.api.replies.last.complete({
        'id': 'n1',
        'title': '算法',
        'body': '本地修改',
      });
      await tester.pump();
    },
  );

  testWidgets('closing the editor during a save does not notify the old host', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(body, '修改');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpWidget(const SizedBox());
    app.api.replies.single.complete({'id': 'n1', 'title': '算法', 'body': '修改'});
    await tester.pump();
    expect(saved, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
