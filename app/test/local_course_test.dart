import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/core/models.dart';
import 'package:coursive/features/materials/materials_page.dart';
import 'package:coursive/features/courses/course_page.dart';
import 'package:coursive/core/plugins.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:coursive/features/courses/local_course_dialog.dart';
import 'package:provider/provider.dart';
import 'package:coursive/l10n/l10n.dart';

class LocalApi extends Api {
  LocalApi() : super('http://localhost', 'test');
  @override
  Future<dynamic> listCanvases({
    String? packId,
    String? query,
    int? limit,
  }) async => [];
  int creates = 0;
  bool failSecond = true;
  final uploaded = <String>[];
  @override
  Future<dynamic> createLocalCourse(String title, {String teacher = ''}) async {
    creates++;
    return {'id': 'local-test'};
  }

  @override
  Future<dynamic> importLocalVideo(
    String course,
    String name,
    Stream<List<int>> data,
    int length,
  ) async {
    await data.drain<void>();
    if (name == '02.mp4' && failSecond) throw ApiError(400, '无法读取视频');
    uploaded.add(name);
    return {'id': 'lesson'};
  }
}

/// Holds course creation until [gate] completes.
class _SlowApi extends LocalApi {
  final gate = Completer<void>();
  @override
  Future<dynamic> createLocalCourse(String title, {String teacher = ''}) async {
    await gate.future;
    return super.createLocalCourse(title, teacher: teacher);
  }
}

/// A connected app with no source plugin and no course.
class _App extends AppState {
  _App(this._api) : super(DaemonService());
  final Api _api;
  @override
  Api get api => _api;
  @override
  bool get connected => true;
  @override
  Future<void> loadCourses({bool sync = false, bool quiet = false}) async {}
}

XFile video(String name) => XFile.fromData(Uint8List(1), path: name);

/// Reports a size past the import limit without holding the bytes.
class _Huge extends XFile {
  _Huge(String name) : super.fromData(Uint8List(1), path: name);
  @override
  Future<int> length() async => 5 << 30;
}

Future<void> pumpDialog(
  WidgetTester tester,
  LocalApi api,
  List<XFile> files,
) async {
  tester.view.physicalSize = const Size(900, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: LocalCourseDialog(api: api, pickFiles: () async => files),
      ),
    ),
  );
}

class _CourseApi extends LocalApi {
  int notes = 0, canvases = 0, homes = 0;
  var home = Completer<Map>();
  var destinations = <Map<String, String>>[];
  final resolutions = <String>[];
  final attachments = <(String, String, String)>[];
  final placement = Completer<Map>();

  @override
  Future<dynamic> createCanvas({
    String? title,
    List<String>? packIds,
    List<String>? initialFiles,
    String? lectureId,
  }) {
    resolutions.add(lectureId!);
    return placement.future;
  }

  @override
  Future<dynamic> attachCanvasLecture(String id, String pack, String lecture) {
    attachments.add((id, pack, lecture));
    return placement.future;
  }

  @override
  Future<Map> courseCanvasHome(String id) {
    expect(id, 'os');
    homes++;
    return home.future;
  }

  @override
  Future<dynamic> listCanvases({
    String? packId,
    String? query,
    int? limit,
  }) async {
    if (packId != null) canvases++;
    return destinations;
  }

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    if (path == '/api/courses/os/lectures') {
      return {
        'course': {'id': 'os', 'title': 'OS'},
        'lectures': [
          for (final (id, ready, local) in [
            ('downloaded', true, true),
            ('remote', true, false),
            ('unavailable', false, false),
          ])
            {
              'id': id,
              'title': id,
              'course_id': 'os',
              'has_playback': ready,
              'assets': [if (local) 'video'],
            },
        ],
      };
    }
    if (path == '/api/notes') {
      notes++;
      return [];
    }
    if (path == '/api/settings') return {};
    throw StateError(path);
  }

  @override
  Future<dynamic> call(String method, String path, [Object? body]) async =>
      path == '/api/lms' ? {'sources': []} : throw StateError(path);
}

class _DownloadApp extends AppState {
  _DownloadApp() : super(DaemonService());
  @override
  final _CourseApi api = _CourseApi();
  List<String> queued = [];
  @override
  Future<List<Job>> enqueue(List<String> lectureIds, List<String> kinds) async {
    queued = [...lectureIds];
    return [];
  }
}

Future<void> _pumpCourse(WidgetTester tester, _DownloadApp app) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await UiPrefs.load();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider(create: (_) => ScreenContext()),
        ChangeNotifierProvider<UiPrefs>.value(value: prefs),
        ChangeNotifierProvider(create: (_) => PluginStore(app)),
      ],
      child: const MaterialApp(home: CoursePage(courseId: 'os')),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final ownListed in [false, true]) {
    testWidgets(
      'lecture picker opens its own canvas once (listed: $ownListed)',
      (t) async {
        final app = _DownloadApp();
        app.api.destinations = [
          if (ownListed)
            {'id': 'lec:remote', 'title': 'Existing lecture board'},
          {'id': 'nb:other', 'title': 'Other board'},
        ];
        await _pumpCourse(t, app);
        final entry = find.descendant(
          of: find.widgetWithText(ListTile, 'remote'),
          matching: find.byTooltip(l10n.canvasOpenMaterial),
        );
        await t.ensureVisible(entry);
        await t.tap(entry);
        await t.pumpAndSettle();
        expect(find.text(l10n.courseLectureCanvas), findsOneWidget);
        expect(find.text('Existing lecture board'), findsNothing);
        expect(find.text(l10n.canvasStartNew), findsNothing);
        expect(find.text('Other board'), findsOneWidget);
        await t.tap(find.text(l10n.courseLectureCanvas));
        await t.pumpAndSettle();
        expect(app.api.resolutions, ['remote']);
        expect(app.api.attachments, isEmpty);
        await t.pumpWidget(const SizedBox.shrink());
        app.api.placement.complete({'id': 'lec:remote', 'title': 'Remote'});
        await t.pump();
      },
    );
  }

  testWidgets('lecture picker cancels or attaches to the chosen board', (
    t,
  ) async {
    final app = _DownloadApp();
    app.api.destinations = [
      {'id': 'nb:other', 'title': 'Other board'},
    ];
    await _pumpCourse(t, app);
    final entry = find.descendant(
      of: find.widgetWithText(ListTile, 'remote'),
      matching: find.byTooltip(l10n.canvasOpenMaterial),
    );
    await t.ensureVisible(entry);
    await t.tap(entry);
    await t.pumpAndSettle();
    await t.tapAt(const Offset(4, 4));
    await t.pumpAndSettle();
    expect(app.api.attachments, isEmpty);
    await t.tap(entry);
    await t.pumpAndSettle();
    await t.tap(find.text('Other board'));
    await t.pumpAndSettle();
    expect(app.api.resolutions, isEmpty);
    expect(app.api.attachments, [('nb:other', 'os', 'remote')]);
    await t.pumpWidget(const SizedBox.shrink());
    app.api.placement.complete({'id': 'nb:other', 'title': 'Other board'});
    await t.pump();
  });

  testWidgets(
    'course opens its canvas once on demand and retries after failure',
    (tester) async {
      final app = _DownloadApp();
      await _pumpCourse(tester, app);
      expect((app.api.notes, app.api.canvases, app.api.homes), (0, 0, 0));
      final open = find.text(l10n.folderOpenCanvas);
      expect(find.text(l10n.documentCreate), findsOneWidget);
      await tester.tap(open);
      await tester.tap(open);
      await tester.pump();
      expect(app.api.homes, 1);
      app.api.home.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.textContaining('offline'), findsOneWidget);
      app.api.home = Completer<Map>();
      await tester.tap(open);
      expect(app.api.homes, 2);
      await tester.pumpWidget(const SizedBox.shrink());
      app.api.home.complete({'id': 'nb:orphaned', 'title': 'Closed course'});
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'course folder batch download queues only missing playable recordings',
    (tester) async {
      final app = _DownloadApp();
      await _pumpCourse(tester, app);
      await tester.tap(find.text(l10n.courseBatchDownload));
      await tester.pumpAndSettle();
      expect(find.text(l10n.courseSelectedCount(1)), findsOneWidget);
      await tester.tap(find.text(l10n.courseDownloadSelected(1)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.downloadStart));
      await tester.pumpAndSettle();
      expect(app.queued, ['remote']);
    },
  );

  testWidgets(
    'local course creation validates name and resumes remaining uploads',
    (tester) async {
      final api = LocalApi();
      await pumpDialog(tester, api, [video('02.mp4'), video('01.mp4')]);
      expect(find.text('新建课程'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '创建课程'));
      await tester.pump();
      expect(find.text('请填写课程名称'), findsOneWidget);
      expect(api.creates, 0);
      await tester.enterText(find.byType(TextFormField).first, '操作系统期末速成');
      await tester.tap(find.text('选择视频'));
      await tester.pumpAndSettle();
      expect(find.text('2 个视频 · 共 2 B'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '创建并导入 2 个视频'));
      await tester.pumpAndSettle();
      expect(api.creates, 1);
      expect(api.uploaded, ['01.mp4']);
      expect(find.text('无法导入“02.mp4”：无法读取视频'), findsOneWidget);
      expect(find.widgetWithText(TextButton, '稍后添加'), findsOneWidget);
      api.failSecond = false;
      await tester.tap(find.widgetWithText(FilledButton, '继续导入'));
      await tester.pumpAndSettle();
      expect(api.creates, 1);
      expect(api.uploaded, ['01.mp4', '02.mp4']);
    },
  );

  testWidgets('an oversized video blocks import until it is removed', (
    tester,
  ) async {
    final api = LocalApi()..failSecond = false;
    await pumpDialog(tester, api, [_Huge('01.mp4'), video('02.mp4')]);
    await tester.enterText(find.byType(TextFormField).first, '线性代数');
    await tester.tap(find.text('选择视频'));
    await tester.pumpAndSettle();
    expect(find.text('超过 4 GiB，请移除后再导入'), findsOneWidget);
    final submit = find.widgetWithText(FilledButton, '创建并导入 2 个视频');
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.tap(find.byTooltip('移除').first);
    await tester.pump();
    expect(find.text('01.mp4'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, '创建并导入 1 个视频'));
    await tester.pumpAndSettle();
    expect(api.uploaded, ['02.mp4']);
  });

  testWidgets('an empty course list starts a local course', (tester) async {
    final app = _App(LocalApi());
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: app,
        child: ChangeNotifierProvider(
          create: (_) => ScreenContext(),
          child: const MaterialApp(home: Scaffold(body: MaterialsPage())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.folderSchoolSync), findsOneWidget);
    expect(find.byType(SearchBar), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '新建课程'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, '创建课程'), findsOneWidget);
    expect(find.text('课堂录像'), findsOneWidget);
  });

  testWidgets('the create window is a bottom sheet on compact windows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: _App(LocalApi()),
        child: ChangeNotifierProvider(
          create: (_) => ScreenContext(),
          child: const MaterialApp(home: Scaffold(body: MaterialsPage())),
        ),
      ),
    );
    await tester.tap(find.widgetWithText(FilledButton, '新建课程'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the create window closes from Esc and its barrier', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _SlowApi();
    String? result = 'unset';
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () async =>
                  result = await openLocalCourseDialog(c, api),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    Future<void> open() async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(LocalCourseDialog), findsOneWidget);
    }

    await open();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(LocalCourseDialog), findsNothing);
    expect(result, isNull);

    await open();
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(find.byType(LocalCourseDialog), findsNothing);

    // While the course is being created the window stays open; closing it
    // afterwards still reports the course.
    await open();
    await tester.enterText(find.byType(TextFormField).first, '线性代数');
    await tester.tap(find.widgetWithText(FilledButton, '创建课程'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.tapAt(const Offset(8, 8));
    await tester.pump();
    expect(find.byType(LocalCourseDialog), findsOneWidget);
    api.gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(LocalCourseDialog), findsNothing);
    expect(result, 'local-test');
  });

  test('local course has a distinct label', () {
    expect(Course({'id': 'local-test', 'term': 'local'}).termLabel, '本地课程');
    expect(Course({'id': '40309', 'term': '20261'}).isLocal, false);
  });
}
