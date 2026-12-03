// Protocol fixtures verify widgets, not real model inference.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coursive/core/api.dart';
import 'package:coursive/core/models.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:coursive/features/player/lecture_player.dart';
import 'package:coursive/features/player/player_view.dart';
import 'package:coursive/features/schedule/schedule_store.dart';
import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/features/study_canvas/study_canvas_surface.dart';
import 'package:coursive/features/study_canvas/study_transform.dart';
import 'package:coursive/widgets/md_reader.dart';
import 'package:coursive/widgets/timestamp_links.dart';
import 'package:coursive/theme/glass.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:coursive/theme/theme.dart';

class _EmptySchedule extends Fake with ChangeNotifier implements ScheduleStore {
  @override
  List<ScheduleItem> forLecture(String lectureId) => [];
}

class FixtureApi extends Api {
  FixtureApi(this.doc) : super('http://127.0.0.1:9', 'fixture');
  Map<String, dynamic> doc;
  final responses = <String, dynamic>{};
  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async =>
      responses.containsKey(path) ? responses[path] : super.get(path, query);

  @override
  Future<dynamic> canvasSidebarThreads(String id) async =>
      conversations.keys.where((key) => key.startsWith('sidebar-')).toList();
  @override
  Future<dynamic> listCanvasDrafts(String id) async => [];
  @override
  Future<dynamic> canvasCommits(String id) async => [];
  final syncEvents = StreamController<Map<String, dynamic>>.broadcast();
  Map? viewport;
  @override
  Future<dynamic> readCanvasViewport(String id) async => viewport ?? {};
  @override
  Future<dynamic> saveCanvasViewport(String id, Map next) async => viewport = next;
  Map? savedDraft;
  int saveConflicts = 0;
  Completer<Map<String, dynamic>>? nextRead;
  @override
  Stream<Map<String, dynamic>> sse(
    String path, {
    String method = 'GET',
    Object? body,
  }) => syncEvents.stream;
  @override
  Future<dynamic> post(String path, [Object? body, Duration? timeout]) async {
    if (path.endsWith('/recovery-copy')) {
      savedDraft = body as Map;
      return {'ok': true};
    }
    return super.post(path, body, timeout);
  }

  Uint8List? uploadedSnapshot;
  @override
  Future<dynamic> uploadCanvasAttachment(
    String lecture,
    Uint8List bytes,
    Map selection,
  ) async {
    uploadedSnapshot = bytes;
    return {
      'id': 'snapshot',
      'sha256': 'fixture',
      'resource': 'saved.png',
      'mime_type': 'image/png',
      'width': 100,
      'height': 100,
      'selection': selection,
    };
  }

  Map? selection;
  Map? request;
  final conversations = <String, Map>{};
  @override
  Future<dynamic> canvasConversation(String lecture, String id) async =>
      conversations[id] ??
      {
        'version': 1,
        'revision': 0,
        'id': id,
        'draft': '',
        'query': {'objects': [], 'selection': {}},
        'turns': [],
      };
  @override
  Future<dynamic> saveCanvasConversation(
    String lecture,
    String id,
    Map data,
  ) async {
    conversations[id] = jsonDecode(
      jsonEncode({...data, 'revision': (data['revision'] as int) + 1}),
    ) as Map;
    return conversations[id];
  }

  @override
  Future<dynamic> readCanvasDocument(String id) async {
    final read = nextRead;
    nextRead = null;
    return read == null ? doc : read.future;
  }

  @override
  Future<dynamic> saveCanvasDocument(
    String id,
    Map document,
  ) async {
    if (saveConflicts > 0) {
      saveConflicts--;
      throw ApiError(409, 'another save arrived');
    }
    if (document['revision'] != doc['revision'] ||
        (document['base_hash'] ?? '') != (doc['base_hash'] ?? '')) {
      throw ApiError(409, 'stale canvas');
    }
    final revision = (doc['revision'] as int) + 1;
    doc = {...document, 'revision': revision, 'base_hash': 'saved-$revision'};
    return doc;
  }

  @override
  Future<dynamic> canvasContext(String id, Map query) async {
    selection = query;
    final selected = query['selection'] as Map? ?? {};
    if ((selected['stroke_ids'] as List? ?? []).isNotEmpty) {
      return {
        'sources': [
          {
            'id': 'selected-ink',
            'kind': 'ink',
            'label': '所选笔迹',
            'availability': 'vision_required',
            'text': '',
            'anchor': {...selected, 'kind':'ink', 'id':'selected-ink', 'fingerprint': 'fixture-ink'},
          },
        ],
      };
    }
    return {
      'sources': [
        {
          'id': 'object-text',
          'label': '所选原文',
          'text': '真实选择',
          'availability': 'text',
          'anchor': {...selected, 'kind':'text', 'id':'object-text', 'object_id': 'text'},
        },
      ],
    };
  }

  @override
  Future<dynamic> startCanvasRun(String canvasId, Map<String, dynamic> value) async {
    request = {...value, 'canvas_id': canvasId};
    return {'id': 'run'};
  }

  @override
  Future<dynamic> canvasRun(String id) async => {
    'state': 'error',
    'error': '尚未配置模型，请到设置添加',
    'trace': [],
  };
}

class FixturePlayer implements LecturePlayer {
  @override
  final List<Chapter> chapters = [];
  bool pausedAfterCitation = false;
  @override
  Future<void> showFrameAt(int ms, {int? ticket}) async {
    seekTo(ms);
    await pause();
  }
  @override
  bool playing = false;
  int? requestedPlayback, seekedMs;
  @override
  void seekTo(int ms) { seekedMs = ms; position.value = Duration(milliseconds: ms); }
  @override
  Future<void> playFrom(int ms, {int? ticket}) async { requestedPlayback = ms; }
  @override
  Future<void> pause() async { pausedAfterCitation = true; }
  @override
  final lectureId = 'fixture';
  @override
  Lecture? get lecture => null;
  @override
  List<Segment> get segments => [];
  @override
  final position = ValueNotifier(const Duration(seconds: 530));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Opens history through the visible shelf. Continuing explicitly places or
/// reveals the movable aside backed by that historical conversation.
Future<void> selectMarkdownText(WidgetTester t, String text, int from, int to, {int occurrence = 0}) async {
  final paragraph = t.renderObject<RenderParagraph>(
    find
        .byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == text)
        .at(occurrence),
  );
  final rect = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: from, extentOffset: to),
  );
  final start = paragraph.localToGlobal(
    rect.first.toRect().centerLeft + const Offset(.2, 0),
  );
  final end = paragraph.localToGlobal(
    rect.last.toRect().centerRight - const Offset(.2, 0),
  );
  final pointer = await t.startGesture(start, kind: ui.PointerDeviceKind.mouse);
  await pointer.moveTo(Offset.lerp(start, end, .5)!);
  await t.pump();
  await pointer.moveTo(end);
  await pointer.up();
  await t.pumpAndSettle();
}

Future<void> openHistory(WidgetTester t, {String? id, bool resume = false}) async {
  await t.tap(find.byKey(const ValueKey('study-open-shelf')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('study-shelf-threads')));
  await t.pumpAndSettle();
  final tile = id == null
      ? find.byWidgetPredicate((w) => w is ListTile && w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('study-history/'))
      : find.byKey(ValueKey('study-history/$id'));
  await t.tap(tile);
  await t.pumpAndSettle();
  if (resume) {
    await t.tap(find.byKey(const ValueKey('study-archive-resume')));
    await t.pumpAndSettle();
  }
}

Future<GlobalKey<StudyCanvasState>> open(
  WidgetTester t,
  FixtureApi api, {
  GlobalKey? capture,
  Brightness brightness = Brightness.light,
  bool resetPreferences = true,
  bool openRecording = false,
  LecturePlayer? player,
  String? notebook,
  Widget? video,
  Future<List<String>> Function()? clipboard,
  Future<Uint8List?> Function()? clipboardImage,
  Widget Function(Widget app)? wrap,
  VoidCallback? onBack,
  bool settle = true,
}) async {
  if (resetPreferences) SharedPreferences.setMockInitialValues({});
  final prefs = await UiPrefs.load();
  t.view.physicalSize = const Size(1600, 1100);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final key = GlobalKey<StudyCanvasState>();
  final app = RepaintBoundary(
    key: capture,
    child: MaterialApp(
      theme: buildTheme(buildScheme(prefs, brightness), prefs),
      home: Scaffold(
        body: StudyCanvasSurface(
          prefs: prefs,
          child: StudyCanvas(
            key: key,
            openRecording: openRecording,
            host: notebook == null
                ? CanvasHostAdapter.lecture(api, player ?? FixturePlayer())
                : CanvasHostAdapter.notebook(api, notebook),
            video: video ?? const Text('视频占位'),
            readClipboardImage: clipboardImage ?? () async => null,
            readClipboardFiles: clipboard ?? () async => [],
            onBack: onBack ?? () {},
          ),
        ),
      ),
    ),
  );
  await t.pumpWidget(wrap == null ? app : wrap(app));
  if (settle) await t.pumpAndSettle();
  return key;
}

class CountingStroke extends StudyStroke {
  CountingStroke(String id)
    : super(
        id: id,
        layer: 'main',
        points: const [
          InkPoint(Offset(100, 100), .5),
          InkPoint(Offset(110, 110), .5),
        ],
        color: 0xff000000,
        width: 3,
      );
  int paints = 0;
  @override
  void paint(Canvas canvas, {bool dark = false}) {
    paints++;
    super.paint(canvas, dark: dark);
  }
}

void main() {
  testWidgets('Expanded Markdown keeps the reader and returns to the canvas', (t) async {
    final doc = StudyDocument()
      ..cards.clear()
      ..cards.add(StudyCard(
        id: 'handout', type: 'markdown', layer: 'main',
        rect: const Rect.fromLTWH(100, 100, 620, 520),
        title: '复习讲义.md', source: 'study-assets/fixture/source.md',
        text: '# 概述\n\n${List.generate(80, (index) => '第 $index 段正文').join('\n\n')}\n\n## 练习\n问题',
      ));

    final key = await open(t, FixtureApi(doc.json()));
    final initialCamera = key.currentState!.document!.camera;
    final reader = find.byKey(const PageStorageKey('study-reader/handout'));
    final scroll = find.descendant(of: reader, matching: find.byType(Scrollable)).first;
    final scrollState = t.state<ScrollableState>(scroll);

    await t.drag(reader, const Offset(0, -280));
    await t.pumpAndSettle();
    final offset = scrollState.position.pixels;
    expect(offset, greaterThan(0));
    await t.tap(find.byTooltip('展开阅读或播放'));
    await t.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '复习讲义.md'), findsOneWidget);
    expect(find.byType(ReaderToc), findsOneWidget);
    expect(find.byType(MarkdownReader), findsOneWidget);
    await t.tap(find.byIcon(Icons.search_rounded));
    await t.pumpAndSettle();
    expect(find.byType(ReaderSearchBar), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(find.byType(AppBar), findsNothing);
    expect(t.state<ScrollableState>(scroll), same(scrollState));
    expect(scrollState.position.pixels, closeTo(offset, 1));
    expect(key.currentState!.document!.camera, initialCamera);
    expect(t.takeException(), isNull);
  });


  for (final expand in [false, true]) {
    testWidgets('Linked recording keeps its scoped video and course controls via ${expand ? 'header' : 'poster'}', (t) async {
      final player = FixturePlayer();
      final doc = StudyDocument()
        ..cards.clear()
        ..cards.addAll([
          StudyCard(id: 'lecture', type: 'video', sourceLectureId: 'fixture', layer: 'main',
              rect: const Rect.fromLTWH(40, 120, 450, 280), title: '主课堂'),
          StudyCard(id: 'copy', type: 'video', layer: 'main',
              rect: const Rect.fromLTWH(580, 120, 500, 320), title: '同节录像',
              sourceLectureId: 'fixture', originalPath: 'lesson/recording.mp4'),
        ]);
      final api = FixtureApi(doc.json())..responses['/api/lectures/fixture'] = {
        'lecture': {'duration_s': 200, 'segments': 1},
        'assets': [
          {'kind': 'video', 'path': 'lesson/recording.mp4'},
        ],
      };
      api.responses['/api/lectures/fixture/transcript'] = [
        {'idx': 0, 'start_ms': 1000, 'end_ms': 2000, 'text': 'Caption'}
      ];
      api.responses['/api/lectures/fixture/timeline'] = [];
      SharedPreferences.setMockInitialValues({});
      final prefs = await UiPrefs.load();
      final canvas = await open(t, api, player: player, wrap: (app) =>
          MultiProvider(providers: [
            ChangeNotifierProvider.value(value: prefs),
            ChangeNotifierProvider<ScheduleStore>(create: (_) => _EmptySchedule()),
          ], child: app));
      final camera = canvas.currentState!.document!.camera;
      final card = find.byKey(const ValueKey('study-card/copy'));
      final poster = find.descendant(of: card, matching: find.byType(EmbeddedVideoPreview));
      expect(poster, findsOneWidget);
      for (final tip in [l10n.playerSpeedTooltip, l10n.playerSubtitlesTooltip, l10n.playerBookmarkTooltip, l10n.playerFullscreen]) {
        expect(find.descendant(of: poster, matching: find.byTooltip(tip)), findsOneWidget);
      }
      await t.tap(find.descendant(of: card, matching: expand
          ? find.byTooltip(l10n.studyOpenMaterial)
          : find.byTooltip(l10n.playerPlayTooltip)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      final view = t.widget<PlayerView>(find.byType(PlayerView));
      expect(view.ctl.lectureId, 'fixture');
      expect(view.ctl.source?.uri, contains('/media-file/copy'));
      expect(view.ctl.segments.single.text, 'Caption');
      expect(player.requestedPlayback, isNull);
      for (final tip in [l10n.playerSpeedTooltip, l10n.playerSubtitlesTooltip, l10n.playerBookmarkTooltip, l10n.playerFullscreen]) {
        expect(find.descendant(of: find.byType(PlayerView), matching: find.byTooltip(tip)), findsOneWidget);
      }
      if (expand) {
        expect(find.widgetWithText(AppBar, '同节录像'), findsOneWidget);
        await t.tap(find.byType(BackButton));
        await t.pump();
      }
      expect(canvas.currentState!.document!.camera, camera);
      expect(find.text('同节录像'), findsOneWidget);
    });
  }

  testWidgets('fullscreen from a recording poster stays paused and returns to the same card', (t) async {
    const window = MethodChannel('window_manager');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final transitions = <bool>[];
    var systemFullscreen = false;
    messenger.setMockMethodCallHandler(window, (call) async {
      if (call.method == 'isFullScreen') return systemFullscreen;
      if (call.method == 'setFullScreen') {
        systemFullscreen = call.arguments['isFullScreen'] as bool;
        transitions.add(systemFullscreen);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(window, null));
    final doc = StudyDocument()..cards.add(StudyCard(
      id: 'linked', type: 'video', sourceLectureId: 'remote',
      originalPath: 'mounted/recording.mp4', title: 'Linked', layer: 'main',
      rect: const Rect.fromLTWH(120, 160, 500, 300),
    ));
    final api = FixtureApi(doc.json());
    api.responses['/api/lectures/remote'] = {
      'lecture': {'duration_s': 120}, 'assets': [{'kind':'video','path':'mounted/recording.mp4'}],
      'playback': {'position_ms': 12400},
    };
    api.responses['/api/lectures/remote/transcript'] = [];
    SharedPreferences.setMockInitialValues({});
    final prefs = await UiPrefs.load();
    final canvas = await open(t,api,wrap: (app) => MultiProvider(providers:[
      ChangeNotifierProvider.value(value:prefs),
      ChangeNotifierProvider<ScheduleStore>(create: (_) => _EmptySchedule()),
    ],child: app));
    final camera = canvas.currentState!.document!.camera;
    await t.tap(find.byTooltip(l10n.playerFullscreen));
    await t.pumpAndSettle();
    final full = t.widget<PlayerView>(find.byType(PlayerView));
    expect(full.fullscreen, isTrue);
    expect(full.ctl.positionMs, 12400);
    expect(full.ctl.playing, isFalse);
    expect(full.ctl.video, isNull, reason: 'opening the poster must not allocate a decoder');
    expect(find.byTooltip(l10n.playerExitFullscreen), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    final embedded = t.widget<PlayerView>(find.byType(PlayerView));
    expect(embedded.fullscreen, isFalse);
    expect(identical(embedded.ctl, full.ctl), isTrue);
    expect(embedded.ctl.positionMs, 12400);
    expect(canvas.currentState!.document!.camera,camera);
    expect(find.widgetWithText(AppBar, 'Linked'), findsNothing);
    expect(transitions, [true, false]);

    // The same live controller can re-enter from its inline controls. If
    // macOS was already fullscreen, removing the card must leave it there.
    systemFullscreen = true;
    await t.tap(find.byTooltip(l10n.playerFullscreen));
    await t.pumpAndSettle();
    expect(t.widget<PlayerView>(find.byType(PlayerView)).ctl, same(full.ctl));
    canvas.currentState!.document!
      ..cards.clear()
      ..changed();
    await t.pumpAndSettle();
    expect(find.byType(PlayerView), findsNothing);
    expect(transitions, [true, false]);
    expect(systemFullscreen, isTrue);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  for (final localCopy in [false, true]) {
    testWidgets('a ${localCopy ? 'canvas-local' : 'different'} file keeps its own controls and idle speed', (t) async {
      final doc = StudyDocument()..cards.clear()..cards.add(
        StudyCard(id: 'other', type: 'video', layer: 'main', title: 'Other file',
            rect: const Rect.fromLTWH(100, 120, 600, 340),
            sourceLectureId: 'fixture', path: localCopy ? 'study-assets/local.mp4' : '',
            originalPath: localCopy ? 'lesson/recording.mp4' : 'lesson/other.mp4'),
      );
      final api = FixtureApi(doc.json())..responses['/api/lectures/fixture'] = {
        'lecture': {'segments': 1},
        'assets': [{'kind': 'video', 'path': 'lesson/recording.mp4'}],
      };
      await open(t, api);
      expect(find.byType(PlayerView), findsNothing);
      expect(find.byTooltip(l10n.playerBookmarkTooltip), findsNothing);
      expect(find.byTooltip(l10n.playerSubtitlesTooltip), findsNothing);
      await t.tap(find.byTooltip(l10n.playerSpeedTooltip));
      await t.pumpAndSettle();
      await t.tap(find.text(speedLabel(1.5)));
      await t.pumpAndSettle();
      expect(find.text(speedLabel(1.5)), findsOneWidget);
      expect(find.byType(PlayerView), findsNothing);
    });
  }

  testWidgets('a canvas recording link pans to the recording and seeks in place', (t) async {
    final player = FixturePlayer();
    final doc = StudyDocument()..cards.clear()..cards.addAll([
      StudyCard(id: 'lecture', type: 'video', sourceLectureId: 'fixture', layer: 'main',
        rect: const Rect.fromLTWH(1900, 120, 450, 280), title: '课程录像'),
      StudyCard(id: 'handout', type: 'markdown', layer: 'main',
        rect: const Rect.fromLTWH(600, 120, 550, 420),
        title: '讲义.md', source: 'study-assets/fixture/source.md',
        text: '[课堂录像](coursive://lecture/fixture?t=83)'),
    ]);
    final key = await open(t, FixtureApi(doc.json()), player: player);
    final canvas = key.currentState!;
    final before = canvas.document!.camera;
    await t.tap(find.byType(TimestampChip));
    await t.pumpAndSettle();
    expect(player.seekedMs, 83000);
    expect(player.pausedAfterCitation, isTrue);
    expect(player.requestedPlayback, isNull);
    expect(canvas.document!.camera.dx, lessThan(before.dx));
    expect(find.byType(AppBar), findsNothing);
    final frame = find.byKey(const ValueKey('study-card/lecture'));
    expect(t.getCenter(frame).dx, inInclusiveRange(0, 1600));
    expect(canvas.returnFromSource(), isTrue);
    await t.pumpAndSettle();
    expect(canvas.document!.camera, before);
  });

  testWidgets('A recording citation returns to the expanded handout', (t) async {
    final player = FixturePlayer();
    final doc = StudyDocument()
      ..cards.clear()
      ..cards.addAll([
        StudyCard(
          id: 'lecture', type: 'video', sourceLectureId: 'fixture', layer: 'main',
          rect: const Rect.fromLTWH(80, 120, 450, 280), title: '课程录像',
        ),
        StudyCard(
          id: 'handout', type: 'markdown', layer: 'main',
          rect: const Rect.fromLTWH(600, 120, 550, 420),
          title: '讲义.md', source: 'study-assets/fixture/source.md',
          text: '[回听原文](coursive://lecture/fixture?t=83)\n\n讲义正文',
        ),
      ]);

    await open(t, FixtureApi(doc.json()), player: player);
    final openHandout = find.descendant(
      of: find.ancestor(of: find.text('讲义.md'), matching: find.byType(Row)).first,
      matching: find.byTooltip('展开阅读或播放'),
    );
    await t.tap(openHandout);
    await t.pumpAndSettle();
    final reader = find.byType(MarkdownReader);
    final scroll = find.descendant(of: reader, matching: find.byType(Scrollable)).first;
    final scrollState = t.state<ScrollableState>(scroll);
    await t.tap(find.byIcon(Icons.search_rounded));
    await t.pumpAndSettle();
    final search = find.descendant(of: find.byType(ReaderSearchBar), matching: find.byType(TextField));
    await t.enterText(search, '正文');
    await t.pumpAndSettle();
    await t.tap(find.byType(TimestampChip));
    await t.pumpAndSettle();
    expect(player.requestedPlayback, 83000);
    expect(find.widgetWithText(AppBar, '课程录像'), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '讲义.md'), findsOneWidget);
    expect(t.state<ScrollableState>(scroll), same(scrollState));
    expect(t.widget<TextField>(search).controller!.text, '正文');
    expect(player.pausedAfterCitation, isTrue);
    expect(t.takeException(), isNull);
  });


  testWidgets('card ports save the chosen relationship and undo it', (t) async {
    final doc = StudyDocument()
      ..cards.addAll([
        StudyCard(id: 'source', type: 'markdown', layer: 'main',
          rect: const Rect.fromLTWH(265, 410, 240, 150), title: '源材料'),
        StudyCard(id: 'target', type: 'markdown', layer: 'main',
          rect: const Rect.fromLTWH(720, 410, 240, 150), title: '目标材料')
          ..rotation = .27,
      ]);
    final api = FixtureApi(doc.json());
    final key = await open(t, api);
    await t.tap(find.byKey(const ValueKey('study-tool-select')));
    await t.pumpAndSettle();
    await t.tap(find.text('源材料'));
    await t.pumpAndSettle();
    final ports = {
      for (final edge in StudyCardEdge.values)
        edge: find.byKey(ValueKey('study-card-link-${edge.name}')),
    };
    for (final port in ports.values) {
      expect(port.hitTestable(), findsOneWidget);
    }
    final top = t.getCenter(ports[StudyCardEdge.top]!);
    final rotation = t.getCenter(find.byKey(const ValueKey('study-rotation-handle')));
    expect(rotation.dy, lessThan(top.dy - 30));
    final right = t.getCenter(ports[StudyCardEdge.right]!);
    final current = key.currentState!.document!;
    final source = StudyCardTransform(current.cards.firstWhere((c) => c.id == 'source'));
    final target = StudyCardTransform(current.cards.firstWhere((c) => c.id == 'target'));
    final drop = right + (target.edgeCenter(StudyCardEdge.left) -
        source.edgeCenter(StudyCardEdge.right)) * current.zoom;
    final drag = await t.startGesture(right);
    await drag.moveTo(drop);
    await t.pump();
    expect(api.doc['connections'], isEmpty);
    await drag.up();
    await t.pumpAndSettle();
    final link = StudyDocument.fromJson(api.doc).connections.single;
    expect((link.from, link.fromEdge), ('source', StudyCardEdge.right));
    expect((link.to, link.toEdge), ('target', StudyCardEdge.left));
    final pending = await t.startGesture(t.getCenter(ports[StudyCardEdge.top]!));
    await pending.moveBy(const Offset(0, -140));
    await pending.cancel();
    await t.pumpAndSettle();
    expect(api.doc['connections'], hasLength(1));
    await t.tap(find.byTooltip('撤销'));
    await t.pumpAndSettle();
    expect(current.connections, isEmpty);
    expect(await key.currentState!.flush(), isTrue);
    expect(api.doc['connections'], isEmpty);
    await t.tap(find.byTooltip('重做'));
    await t.pumpAndSettle();
    expect(await key.currentState!.flush(), isTrue);
    expect(StudyDocument.fromJson(api.doc).connections.single.toEdge, StudyCardEdge.left);
  });

  testWidgets('tap a canvas relationship to edit its saved label in place', (t) async {
    final doc = StudyDocument()
      ..cards.addAll([
        StudyCard(id: 'a', type: 'markdown', layer: 'main',
          rect: const Rect.fromLTWH(265, 410, 240, 150), title: '讲义'),
        StudyCard(id: 'b', type: 'markdown', layer: 'main',
          rect: const Rect.fromLTWH(720, 410, 240, 150), title: '例题'),
      ])
      ..connections.add(StudyConnection('edge', 'a', 'b', '旧说明',
        fromEdge: StudyCardEdge.right, toEdge: StudyCardEdge.left));
    final api = FixtureApi(doc.json());
    final key = await open(t, api);
    await t.tap(find.byKey(const ValueKey('study-tool-select')));
    await t.pumpAndSettle();
    final d = key.currentState!.document!;
    final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
    Offset midpoint() => origin + d.camera + const Offset(612, 485) * d.zoom;
    double hoverWidth() {
      final layer = t.widget<CustomPaint>(find.byKey(const ValueKey('study-connection-hover')));
      final canvas = TestRecordingCanvas();
      layer.painter!.paint(canvas, const Size(1600, 1100));
      final path = canvas.invocations.where((call) => call.invocation.memberName == #drawPath).firstOrNull;
      return path == null ? 0 : (path.invocation.positionalArguments.last as Paint).strokeWidth * d.zoom;
    }
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: midpoint() - const Offset(0, 40));
    await mouse.moveTo(midpoint());
    await t.pump();
    await t.pump(const Duration(milliseconds: 30));
    final entering = hoverWidth();
    expect(entering, greaterThan(1.8));
    await t.pump(const Duration(milliseconds: 100));
    expect(hoverWidth(), greaterThan(entering));
    expect(find.byTooltip('关系说明'), findsNothing);
    await mouse.moveTo(midpoint() + const Offset(0, 42));
    await t.pump();
    await t.pump(const Duration(milliseconds: 30));
    expect(hoverWidth(), inExclusiveRange(1.8, 3.3));
    await t.pumpAndSettle();
    expect(hoverWidth(), 0);
    await mouse.removePointer();
    await t.dragFrom(midpoint(), const Offset(35, 30));
    await t.pumpAndSettle();
    expect(find.text('关系说明'), findsNothing);
    await t.tapAt(midpoint() + const Offset(0, 24));
    await t.pumpAndSettle();
    expect(find.text('关系说明'), findsNothing);
    await t.tapAt(midpoint() + const Offset(0, 5));
    await t.pumpAndSettle();
    final field = find.widgetWithText(TextField, '关系说明');
    expect(field, findsNothing);
    await t.tap(find.byTooltip('关系说明'));
    await t.pumpAndSettle();
    expect(field, findsOneWidget);
    await t.enterText(field, '这道例题用到了讲义里的定义');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(await key.currentState!.flush(), isTrue);
    expect(StudyDocument.fromJson(api.doc).connections.single.label,
        '这道例题用到了讲义里的定义');
    await t.tapAt(midpoint());
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('关系说明'));
    await t.pumpAndSettle();
    await t.enterText(field, '放弃这次修改');
    await t.tapAt(midpoint() - const Offset(0, 130));
    await t.pumpAndSettle();
    expect(field, findsNothing);
    expect(d.connections.single.label, '这道例题用到了讲义里的定义');
    await t.tap(find.byTooltip('撤销'));
    await t.pumpAndSettle();
    expect(d.connections.single.label, '旧说明');
    await t.tapAt(midpoint());
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('颜色'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('connection-color-4291786547')));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('方向'));
    await t.pumpAndSettle();
    await t.tap(find.text('双向'));
    await t.pumpAndSettle();
    expect(await key.currentState!.flush(), isTrue);
    final styled = StudyDocument.fromJson(api.doc).connections.single;
    expect(styled.direction, 'both');
    expect(styled.color, 0xffcf7733);
    await t.tap(find.byTooltip('移除关联'));
    await t.pumpAndSettle();
    expect(d.connections, isEmpty);
    await t.tap(find.byTooltip('撤销'));
    await t.pumpAndSettle();
    expect(d.connections.single.direction, 'both');
  });

  testWidgets('dragging either half of a relationship reconnects that end', (
    t,
  ) async {
    final doc = StudyDocument()
      ..cards.addAll([
        StudyCard(
          id: 'a', type: 'markdown', layer: 'main', title: '原起点',
          rect: const Rect.fromLTWH(265, 410, 240, 150),
        ),
        StudyCard(
          id: 'b', type: 'markdown', layer: 'main', title: '原终点',
          rect: const Rect.fromLTWH(720, 410, 240, 150),
        ),
        StudyCard(
          id: 'c', type: 'markdown', layer: 'main', title: '新卡片',
          rect: const Rect.fromLTWH(490, 650, 240, 130),
        ),
      ])
      ..connections.add(StudyConnection(
        'edge', 'a', 'b', '保留说明',
        color: 0xff458669, direction: 'both', showLabel: true,
      ));
    final api = FixtureApi(doc.json());
    final key = await open(t, api);
    await t.tap(find.byKey(const ValueKey('study-tool-select')));
    await t.pumpAndSettle();
    final d = key.currentState!.document!;
    final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
    Offset screen(Offset point) => origin + d.camera + point * d.zoom;
    final preview = find.byKey(const ValueKey('study-card-link-preview'));
    const firstHalf = Offset(552, 485), secondHalf = Offset(675, 485);
    const drop = Offset(610, 650);

    final initialZoom = d.zoom;
    final firstTouch = await t.startGesture(screen(firstHalf));
    await firstTouch.moveBy(const Offset(0, 24));
    await t.pump();
    expect(preview, findsOneWidget);
    final secondTouch = await t.startGesture(screen(const Offset(647, 584)));
    await secondTouch.moveBy(const Offset(24, 30));
    await t.pump();
    expect(preview, findsNothing);
    expect(d.zoom, greaterThan(initialZoom));
    await secondTouch.up();
    await firstTouch.up();
    await t.pumpAndSettle();
    expect(d.connections.single.from, 'a');
    expect(d.canUndo, isFalse);
    final camera = (d.camera, d.zoom);

    final mouse = await t.startGesture(
      screen(firstHalf),
      kind: PointerDeviceKind.mouse,
    );
    // Crossing the midpoint during the drag keeps the endpoint chosen at down.
    await mouse.moveTo(screen(secondHalf));
    await mouse.moveTo(screen(drop));
    await t.pump();
    expect(preview, findsOneWidget);
    final previewCanvas = TestRecordingCanvas();
    t.widget<CustomPaint>(preview).painter!.paint(previewCanvas, t.getSize(preview));
    final stroke = previewCanvas.invocations.firstWhere(
      (call) => call.invocation.memberName == #drawPath,
    );
    final curve = (stroke.invocation.positionalArguments.first as Path)
        .computeMetrics().single;
    final fixed = screen(const Offset(720, 485)) - t.getTopLeft(preview);
    expect((curve.getTangentForOffset(curve.length)!.position - fixed).distance,
        lessThan(0.01));
    expect((d.camera, d.zoom), camera);
    expect(d.connections.single.from, 'a');
    await mouse.up();
    await t.pumpAndSettle();
    expect(preview, findsNothing);
    expect(await key.currentState!.flush(), isTrue);
    final saved = StudyDocument.fromJson(api.doc).connections.single;
    expect((saved.from, saved.fromEdge), ('c', StudyCardEdge.top));
    expect((saved.to, saved.toEdge), ('b', StudyCardEdge.left));
    expect(
      (saved.id, saved.label, saved.color, saved.direction, saved.showLabel),
      ('edge', '保留说明', 0xff458669, 'both', true),
    );

    await t.tap(find.byTooltip('撤销'));
    await t.pumpAndSettle();
    expect((d.connections.single.from, d.connections.single.to), ('a', 'b'));
    expect(d.connections.single.fromEdge, isNull);
    expect(d.connections.single.toEdge, isNull);
    expect(d.canUndo, isFalse);

    final cancelled = await t.startGesture(screen(secondHalf));
    await cancelled.moveTo(screen(drop));
    await cancelled.cancel();
    await t.pumpAndSettle();
    expect(preview, findsNothing);
    expect(d.connections.single.to, 'b');
    expect(d.canUndo, isFalse);

    final invalid = await t.startGesture(screen(secondHalf));
    await invalid.moveTo(screen(const Offset(610, 580)));
    await invalid.up();
    await t.pumpAndSettle();
    expect(d.connections.single.to, 'b');
    expect(d.canUndo, isFalse);
    expect((d.camera, d.zoom), camera);

    final finger = await t.startGesture(screen(secondHalf));
    await finger.moveTo(screen(drop));
    await finger.up();
    await t.pumpAndSettle();
    expect((d.connections.single.from, d.connections.single.fromEdge),
        ('a', StudyCardEdge.right));
    expect((d.connections.single.to, d.connections.single.toEdge),
        ('c', StudyCardEdge.top));
    expect((d.camera, d.zoom), camera);

    final blank = await t.startGesture(screen(const Offset(610, 330)));
    await blank.moveBy(const Offset(40, 20));
    await blank.up();
    await t.pumpAndSettle();
    expect(d.camera, camera.$1 + const Offset(40, 20));
  });

  testWidgets('legacy opt-out does not disable snap on the rotation handle', (t) async {
    SharedPreferences.setMockInitialValues({
      'study.notein-layout.v2': '{"angle_snapping":false}',
    });
    final doc = StudyDocument()..cards.add(StudyCard(id: 'rotate-card',
      type: 'markdown', layer: 'main', title: '旋转测试',
      rect: const Rect.fromLTWH(300, 400, 240, 160)));
    final key = await open(t, FixtureApi(doc.json()), resetPreferences: false);
    await t.tap(find.byKey(const ValueKey('study-tool-select')));
    await t.pumpAndSettle();
    await t.tap(find.text('旋转测试'));
    await t.pumpAndSettle();
    final top = t.getCenter(find.byKey(const ValueKey('study-card-link-top')));
    final bottom = t.getCenter(find.byKey(const ValueKey('study-card-link-bottom')));
    final pivot = (top + bottom) / 2;
    final grip = t.getCenter(find.byKey(const ValueKey('study-rotation-handle')));
    final drag = await t.startGesture(grip, kind: PointerDeviceKind.mouse);
    final v = grip - pivot;
    final card = key.currentState!.document!.cards.singleWhere((c) => c.id == 'rotate-card');
    await drag.moveTo(pivot + Offset(-v.dy * .25, v.dy));
    await t.pump();
    expect(card.rotation, greaterThan(.2));
    await drag.moveTo(pivot + Offset(-v.dy * .05, v.dy));
    await drag.up();
    await t.pumpAndSettle();
    expect(card.rotation, 0);
  });

  testWidgets('the primary recording header supports rename, delete and undo', (t) async {
    final player = FixturePlayer();
    final doc = StudyDocument()..cards.add(StudyCard(id: 'lecture', type: 'video', sourceLectureId: 'fixture',
        layer: 'main', rect: const Rect.fromLTWH(40, 120, 450, 280), title: '课程视频'));
    final api = FixtureApi(doc.json());
    final canvas = await open(t, api, player: player);
    Future<void> menu() async {
      await t.tap(find.byTooltip('更多').first);
      await t.pumpAndSettle();
    }
    await menu();
    await t.tap(find.text('重命名'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField), '进程与线程');
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    expect(find.text('进程与线程'), findsOneWidget);
    final current = canvas.currentState!.document!;
    expect(StudyDocument.fromJson(current.json()).cards.single.headerTitle, '进程与线程');
    expect(current.cards.single.title, '课程视频');
    await menu();
    await t.tap(find.text('删除模块'));
    await t.pumpAndSettle();
    expect(current.cards, isEmpty);
    expect(player.pausedAfterCitation, isTrue);
    await t.tap(find.byTooltip('撤销'));
    await t.pumpAndSettle();
    expect(find.text('进程与线程'), findsOneWidget);
  });


  testWidgets('canvas can exit during loading and after a failed read, then retry', (t) async {
    final read = Completer<Map<String, dynamic>>();
    final api = FixtureApi(StudyDocument().json())..nextRead = read;
    var exits = 0;
    final key = await open(t, api, onBack: () => exits++, settle: false);
    await t.tap(find.byType(BackButton));
    expect(exits, 1);
    read.completeError(StateError('offline'));
    await t.pumpAndSettle();
    expect(find.textContaining('offline'), findsOneWidget);
    await t.tap(find.byType(BackButton));
    expect(exits, 2);
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    expect(key.currentState!.document, isNotNull);
    expect(find.textContaining('offline'), findsNothing);
  });

  testWidgets(
    'Command V reads Finder only on the active canvas outside text entry',
    (t) async {
      var reads = 0;
      final doc = StudyDocument()
        ..cards.add(StudyCard(
          id: 'annotation', type: 'markdown', layer: 'main',
          rect: const Rect.fromLTWH(130, 60, 520, 650), title: '自测',
          generation: 'markdown-annotation',
        ));
      final key = await open(t, FixtureApi(doc.json()), clipboard: () async {
        reads++;
        return [];
      });
      final platform = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      platform.setMockMethodCallHandler(SystemChannels.platform, (call) async =>
          call.method == 'Clipboard.getData' ? {'text': '正文'} : null);
      addTearDown(() => platform.setMockMethodCallHandler(SystemChannels.platform, null));
      Future<void> paste() async {
        await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyV);
        await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await t.pump();
      }
      await t.sendKeyEvent(LogicalKeyboardKey.keyV);
      expect(reads, 0);
      await paste();
      expect(reads, 1);
      await t.tap(find.byTooltip(l10n.studyEditAnnotation));
      await t.pumpAndSettle();
      final field = find.byType(TextField);
      await t.tap(field);
      await t.pumpAndSettle();
      await paste();
      expect(reads, 1);
      expect(t.widget<TextField>(field).controller!.text, '正文');
      FocusManager.instance.primaryFocus!.unfocus();
      await t.pumpAndSettle();
      final dialog = showDialog<void>(
        context: key.currentContext!,
        builder: (_) => const AlertDialog(content: TextField(autofocus: true)),
      );
      await t.pumpAndSettle();
      await paste();
      expect(reads, 1);
      expect(t.widget<EditableText>(find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(EditableText),
      )).controller.text, '正文');
      Navigator.of(key.currentContext!).pop();
      await t.pumpAndSettle();
      await dialog;
      await paste();
      expect(reads, 2);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
    skip: !Platform.isMacOS,
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
  testWidgets(
    'a long new stroke retains already painted history through pen-up and undo',
    (t) async {
      final key = await open(t, FixtureApi(StudyDocument().json()));
      await t.tap(find.byKey(const ValueKey('study-tool-pen')));
      final doc = key.currentState!.document!;
      final history = List.generate(128, (i) => CountingStroke('test-$i'));
      doc.strokes.addAll(history);
      doc.changed();
      await t.pumpAndSettle();
      int paints() => history.fold(0, (n, s) => n + s.paints);
      final count = paints();
      expect(count, greaterThan(0));
      final pen = await t.startGesture(
        const Offset(420, 360),
        kind: ui.PointerDeviceKind.stylus,
      );
      for (var i = 0; i < 100; i++) {
        await pen.moveTo(Offset(421 + i * 3, i.isEven ? 367 : 360));
        if (i % 8 == 0) await t.pump();
      }
      await pen.up();
      await t.pumpAndSettle();
      expect(doc.strokes.length, greaterThan(129));
      expect(paints(), count);
      doc.undo();
      await t.pump();
      expect(doc.strokes, history);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Android pen mode suspends backdrop sampling until browsing resumes',
    (t) async {
      await open(t, FixtureApi(StudyDocument().json()));
      final filters = find.descendant(
        of: find.byType(GlassBackdropScope),
        matching: find.byType(BackdropFilter),
      );
      expect(filters, findsWidgets);
      await t.tap(find.byKey(const ValueKey('study-tool-pen')));
      await t.pumpAndSettle();
      expect(filters, findsNothing);
      await t.tap(find.byKey(const ValueKey('study-tool-select')));
      await t.pumpAndSettle();
      expect(filters, findsWidgets);
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
  for (final scale in [.6, 1.0, 1.2]) {
    testWidgets('recording header opens the focused reader at zoom $scale', (
      t,
    ) async {
      final doc = StudyDocument()
        ..camera = const Offset(100, 120)
        ..zoom = scale
        ..cards.add(
          StudyCard(
            id: 'lecture',
            type: 'video', sourceLectureId: 'fixture',
            layer: 'main',
            rect: const Rect.fromLTWH(100, 100, 700, 500),
          ),
        );
      await open(t, FixtureApi(doc.json()));
      final button = find.byTooltip(l10n.studyOpenMaterial);
      expect(button, findsOneWidget);
      await t.tap(button);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('study-focus/lecture')), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });
  }
  testWidgets(
    'paper appearance survives reopening without editing the course',
    (t) async {
      final api = FixtureApi(StudyDocument().json());
      final capture = GlobalKey();
      final key = await open(t, api, capture: capture);
      final before = jsonEncode(key.currentState!.document!.json());
      await t.tap(find.byTooltip('纸张背景'));
      await t.pumpAndSettle();
      await t.tap(find.text('空白'));
      await t.tap(find.text('米色'));
      await t.tap(find.text('完成'));
      await t.pumpAndSettle();
      expect(jsonEncode(key.currentState!.document!.json()), before);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await open(t, api, capture: capture, resetPreferences: false);
      final boundary =
          capture.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = (await t.runAsync(() => boundary.toImage(pixelRatio: 1)))!;
      final pixels = (await t.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      ))!;
      final i = (500 * image.width + 500) * 4;
      expect(
        [pixels.getUint8(i), pixels.getUint8(i + 1), pixels.getUint8(i + 2)],
        [255, 246, 221],
      );
      image.dispose();
      await t.tap(find.byTooltip('纸张背景'));
      await t.pumpAndSettle();
      expect(
        t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '米色')).selected,
        isTrue,
      );
      await t.tap(find.text('方格'));
      await t.tap(find.text('完成'));
      await t.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(
        jsonDecode(prefs.getString('study.notein-layout.v2')!)['paper'],
        'grid',
      );
      await t.pumpWidget(const SizedBox());
      await api.syncEvents.close();
    },
  );

  testWidgets('edge docking persists without changing course content', (
    t,
  ) async {
    final doc = StudyDocument()
      ..camera = Offset.zero
      ..zoom = 1;
    final api = FixtureApi(doc.json());
    final key = await open(t, api);
    final before = jsonEncode(key.currentState!.document!.json());
    await t.sendEventToBinding(
      PointerScrollEvent(
        position: t.getCenter(
          find.byKey(const ValueKey('study-dock-handle-pens')),
        ),
        scrollDelta: const Offset(0, 80),
      ),
    );
    await t.pumpAndSettle();
    final stage = t.getRect(find.byKey(const ValueKey('study-input')));
    expect(stage.top, 0);
    expect(find.textContaining('拖动卡片标题'), findsNothing);
    final handle = find.byKey(const ValueKey('study-dock-handle-pens'));
    expect(t.widget<SizedBox>(handle).child, isNull);
    final swatch = find.byKey(const ValueKey('study-pen-color-4293284709'));
    expect(
      t.getRect(handle).bottom,
      lessThanOrEqualTo(t.getRect(swatch).top + .01),
    );
    Future<void> dragDock(Offset target) async {
      final start = t.getCenter(handle);
      final gesture = await t.startGesture(start);
      await gesture.moveTo((start + target) / 2);
      await t.pump(const Duration(milliseconds: 32));
      await gesture.moveTo(target);
      await t.pump(const Duration(milliseconds: 32));
      await gesture.up();
      await t.pumpAndSettle();
    }

    // Navigation stays at the top and dragging its background never pans ink.
    final modules = find.byKey(const ValueKey('study-top-navigation'));
    final original = t.getRect(modules);
    final toolbar = find.byKey(const ValueKey('study-top-tools'));
    final tools = t.getRect(toolbar);
    expect(find.byTooltip('手写 / 浏览'), findsNothing);
    expect(find.byTooltip('课程资料'), findsNothing);
    final actions = find.byKey(const ValueKey('study-top-actions'));
    expect(
      t
          .widgetList<Icon>(
            find.descendant(of: actions, matching: find.byType(Icon)),
          )
          .map((icon) => icon.icon),
      [Icons.more_horiz],
    );
    expect(
      find.descendant(
        of: toolbar,
        matching: find.byIcon(Icons.near_me_outlined),
      ),
      findsOneWidget,
    );
    expect(tools.height, 36);
    expect(tools.width, lessThan(stage.width * .6));
    expect((tools.center.dx - stage.center.dx).abs(), lessThan(1));
    await t.dragFrom(
      original.topLeft + const Offset(4, 4),
      const Offset(80, 280),
    );
    await t.pumpAndSettle();
    expect(t.getRect(modules), original);
    expect(
      find.byKey(const ValueKey('study-dock-handle-modules')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('study-dock-handle-tools')), findsNothing);

    // Docks keep an 8 px margin from the edge they snap to.
    const margin = 8.0;
    await dragDock(stage.centerLeft);
    expect(
      t.getRect(find.byKey(const ValueKey('study-dock-pens'))).left,
      margin,
    );
    expect(t.getRect(modules), original);
    for (final target in [
      stage.topCenter,
      stage.bottomCenter,
      stage.centerRight,
      stage.centerLeft,
    ]) {
      await dragDock(target);
      final rect = t.getRect(find.byKey(const ValueKey('study-dock-pens')));
      expect(stage.contains(rect.topLeft), isTrue);
      expect(rect.right, lessThanOrEqualTo(stage.right));
      expect(rect.bottom, lessThanOrEqualTo(stage.bottom));
      final error = t.takeException();
      expect(error, isNull, reason: 'docking to $target');
    }
    t.view.physicalSize = const Size(400, 700);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    t.view.physicalSize = const Size(1600, 1100);
    await t.pumpAndSettle();
    expect(jsonEncode(key.currentState!.document!.json()), before);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await open(t, api, resetPreferences: false);
    expect(
      t.getRect(find.byKey(const ValueKey('study-dock-pens'))).left,
      margin,
    );
    await t.pumpWidget(const SizedBox());
    await api.syncEvents.close();
  });

  testWidgets(
    'pen dock unfolds and stays clear of the fixed conversation entry',
    (t) async {
      final api = FixtureApi(StudyDocument().json());
      final key = await open(t, api);
      final original = jsonEncode(key.currentState!.document!.json());
      await t.tap(find.byTooltip('收起笔盒'));
      await t.pumpAndSettle();
      final handle = find.byKey(const ValueKey('study-dock-handle-pens'));
      final drag = await t.startGesture(t.getCenter(handle));
      await drag.moveTo(const Offset(1450, 550));
      await t.pump();
      expect(
        find.byKey(const ValueKey('study-dock-floating-pens')),
        findsOneWidget,
      );
      await drag.up();
      await t.pumpAndSettle();
      expect(find.byTooltip('收起笔盒'), findsOneWidget);

      expect(find.byKey(const ValueKey('study-assistant-capsule')), findsOneWidget);
      expect(find.byTooltip('发送'), findsNothing);
      expect(find.byTooltip('页面与材料').hitTestable(), findsOneWidget);
      void separated() {
        final rects = [
          t.getRect(find.byKey(const ValueKey('study-dock-pens'))),
          for (final id in ['navigation', 'tools', 'actions'])
            t.getRect(find.byKey(ValueKey('study-top-$id'))),
        ];
        for (var i = 0; i < rects.length; i++) {
          expect(rects[i].left, greaterThanOrEqualTo(0));
          expect(rects[i].right, lessThanOrEqualTo(t.view.physicalSize.width));
          expect(
            rects[i].bottom,
            lessThanOrEqualTo(t.view.physicalSize.height),
          );
          for (var j = i + 1; j < rects.length; j++) {
            expect(
              rects[i].overlaps(rects[j]),
              false,
              reason: '${rects[i]} vs ${rects[j]}',
            );
          }
        }
      }

      separated();
      t.view.physicalSize = const Size(400, 700);
      await t.pumpAndSettle();
      separated();
      expect(t.takeException(), isNull);
      t.view.physicalSize = const Size(1600, 1100);
      await t.pumpAndSettle();
      final aiRect = t.getRect(find.byKey(const ValueKey('study-assistant-capsule')));
      expect(jsonEncode(key.currentState!.document!.json()), original);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await open(t, api, resetPreferences: false);
      expect(t.getRect(find.byKey(const ValueKey('study-assistant-capsule'))), aiRect);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      // Previously saved overlapping collapsed controls must also recover.
      api.viewport = null; // A canvas opened for the first time inherits the legacy dock layout.
      SharedPreferences.setMockInitialValues({
        'study.notein-layout.v2': jsonEncode({
          for (final name in ['pens', 'tools', 'modules', 'ai'])
            name: {'edge': 'right', 'offset': .5},
          'pens_small': true,
          'tools_small': true,
        }),
      });
      await open(t, api, resetPreferences: false);
      separated();
      expect(find.byTooltip('展开笔盒'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('study-tool-select')).hitTestable(),
        findsOneWidget,
      );
      expect(find.byTooltip('展开工具栏'), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'width slider edits one slot above the dock and survives reopening',
    (t) async {
      final api = FixtureApi(StudyDocument().json());
      await open(t, api);
      final button = find.byTooltip('笔宽 3');
      final buttonTop = t.getTopLeft(button).dy;
      await t.tap(button);
      await t.pumpAndSettle();
      final slider = find.byKey(const ValueKey('study-width-slider'));
      expect(t.getBottomLeft(slider).dy, lessThanOrEqualTo(buttonTop));
      await t.tapAt(t.getCenter(slider));
      await t.pumpAndSettle();
      final value = t.widget<Slider>(slider).value;
      expect(value, greaterThan(3));
      final label = value == value.roundToDouble()
          ? value.toInt().toString()
          : value.toStringAsFixed(1);
      await t.tapAt(const Offset(60, 120));
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await open(t, api, resetPreferences: false);
      expect(find.byTooltip('笔宽 $label'), findsOneWidget);
      expect(find.byTooltip('笔宽 1'), findsOneWidget);
      expect(find.byTooltip('笔宽 6'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );

  testWidgets('quick brush settings and the pen box share the saved preset', (t) async {
    final api = FixtureApi(StudyDocument().json());
    await open(t, api);

    Future<void> tap(Finder target) async {
      await t.ensureVisible(target);
      await t.tap(target);
      await t.pumpAndSettle();
    }

    Finder slider(String label) => find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == label,
      ),
      matching: find.byType(Slider),
    );
    final ballpoint = find.byKey(const ValueKey('study-pen-1'));
    await tap(ballpoint);
    await tap(ballpoint);
    expect(slider(l10n.studyBrushPressure), findsNothing);
    expect(slider(l10n.studyBrushOpacity), findsNothing);
    final width = slider(l10n.studyBrushWidth);
    expect(t.widget<Slider>(width).max, 20);
    await tap(width);
    final chosen = t.widget<Slider>(width).value;
    final assist = find.byKey(const ValueKey('study-shape-assist'));
    await tap(assist);
    await tap(find.byTooltip('收藏为新预设'));
    await tap(find.text('更多画笔设置'));
    expect(t.widget<SwitchListTile>(assist).value, isFalse);
    expect(slider(l10n.studyBrushPressure), findsOneWidget);
    expect(slider(l10n.studyBrushOpacity), findsOneWidget);
    await tap(find.widgetWithText(Tab, '粗细'));
    expect(t.widget<Slider>(width).max, 80);
    expect(t.widget<Slider>(width).value, chosen);

    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await open(t, api, resetPreferences: false);
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('study.brush-presets.v1')!) as Map;
    final presets = saved['presets'] as List;
    expect(presets.length, 6);
    expect(presets[saved['selected']]['width'], chosen);
    expect(presets[saved['selected']]['shape_assist'], isFalse);
    expect(presets[1]['brush']['family'], 'ballpoint');
    await tap(find.byTooltip('画笔与橡皮设置'));
    await tap(find.widgetWithText(Tab, '粗细'));
    expect(t.widget<Slider>(width).value, chosen);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('eraser mode and pressure switch carry into the pen box', (t) async {
    await open(t, FixtureApi(StudyDocument().json()));
    final eraser = find.byKey(const ValueKey('study-tool-eraser'));
    await t.tap(eraser);
    await t.pumpAndSettle();
    await t.tap(eraser);
    await t.pumpAndSettle();
    final mode = find.widgetWithText(ChoiceChip, l10n.studyEraseLasso);
    await t.tap(mode);
    await t.pumpAndSettle();
    final pressure = find.widgetWithText(SwitchListTile, l10n.studyPressureEraser);
    await t.tap(pressure);
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('更多画笔设置'));
    await t.tap(find.text('更多画笔设置'));
    await t.pumpAndSettle();
    expect(t.widget<ChoiceChip>(mode).selected, isTrue);
    expect(t.widget<SwitchListTile>(pressure).value, isFalse);
    expect(find.text(l10n.studyEraserThreshold), findsNothing);
    await t.tap(pressure);
    await t.pumpAndSettle();
    expect(find.text(l10n.studyEraserThreshold), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('pen artwork shares a common height and baseline', (t) async {
    await open(t, FixtureApi(StudyDocument().json()));
    final tools = [
      'study-tool-pen',
      for (var i = 1; i < 5; i++) 'study-pen-$i',
      'study-tool-eraser',
      'study-tool-region',
    ];
    final bounds = <String, (int, int)>{};
    for (final key in tools) {
      final artwork = find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(CustomPaint),
      );
      final paint = t.widget<CustomPaint>(artwork);
      final recorder = ui.PictureRecorder();
      paint.painter!.paint(Canvas(recorder), const Size(22, 38));
      final picture = recorder.endRecording();
      final image = picture.toImageSync(22, 38);
      final pixels = (await t.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      ))!;
      image.dispose();
      picture.dispose();
      final rows = [
        for (var y = 0; y < 38; y++)
          if (Iterable<int>.generate(22)
              .any((x) => pixels.getUint8((y * 22 + x) * 4 + 3) >= 128))
            y,
      ];
      bounds[key] = (rows.first, rows.last);
    }
    final (referenceTip, referenceBase) = bounds.values.first;
    for (final MapEntry(key: key, value: (tip, base)) in bounds.entries) {
      // Pointed and rounded tips cover different fractions of the first pixel.
      expect(tip, closeTo(referenceTip, 2), reason: key);
      expect(base, closeTo(referenceBase, 1), reason: key);
    }
  });

  testWidgets(
    'pen selection recalls its settings and second tap opens settings',
    (t) async {
      final api = FixtureApi(StudyDocument().json());
      await open(t, api);
      final first = find.byKey(const ValueKey('study-tool-pen'));
      final second = find.byKey(const ValueKey('study-pen-1'));
      await t.tap(first);
      await t.pumpAndSettle();
      expect(find.text('实时笔迹预览'), findsNothing);
      await t.tap(find.byTooltip('笔宽 6'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('study-width-slider')), findsOneWidget);
      await t.tapAt(const Offset(60, 120));
      await t.pumpAndSettle();
      await t.tap(second);
      await t.pumpAndSettle();
      expect(
        t
            .widget<IconButton>(
              find
                  .ancestor(
                    of: find.byTooltip('笔宽 6'),
                    matching: find.byType(IconButton),
                  )
                  .first,
            )
            .isSelected,
        isFalse,
      );
      await t.tap(first);
      await t.pumpAndSettle();
      expect(
        t
            .widget<IconButton>(
              find
                  .ancestor(
                    of: find.byTooltip('笔宽 6'),
                    matching: find.byType(IconButton),
                  )
                  .first,
            )
            .isSelected,
        isTrue,
      );
      await t.tap(first);
      await t.pumpAndSettle();
      expect(find.text('实时笔迹预览'), findsOneWidget);
      expect(
        t.getRect(find.byKey(const ValueKey('study-pen-popover'))).bottom,
        lessThan(t.getRect(first).top),
      );
      await t.tap(find.byTooltip('关闭设置'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('study-tool-eraser')));
      await t.pumpAndSettle();
      final color = find.byKey(const ValueKey('study-pen-color-4293284709'));
      await t.ensureVisible(color);
      await t.tap(color);
      await t.pumpAndSettle();
      expect(
        t
            .getSemantics(find.byKey(const ValueKey('study-tool-eraser')))
            .getSemanticsData()
            .flagsCollection.isSelected,
        isNot(ui.Tristate.isTrue),
      );
      await t.pumpWidget(const SizedBox());
      await api.syncEvents.close();
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets('canvas controls remain readable in ${brightness.name} mode', (
      t,
    ) async {
      await open(t, FixtureApi(StudyDocument().json()), brightness: brightness);

      void readable(Finder control, double minimum) {
        final glyph = find
            .descendant(of: control, matching: find.byType(RichText))
            .first;
        final foreground = t.widget<RichText>(glyph).text.style!.color!;
        final page = find
            .ancestor(of: glyph, matching: find.byType(Material))
            .evaluate()
            .map((e) => e.widget as Material)
            .firstWhere((m) => m.color?.a == 1)
            .color!;
        // Glass panes composite their fill over what lies beneath.
        final glass = find.ancestor(
          of: glyph,
          matching: find.byType(GlassSurface),
        );
        final background = glass.evaluate().isEmpty
            ? page
            : Color.alphaBlend(
                GlassSurface.fillOf(
                  t.element(glass.first),
                  depth: t.widget<GlassSurface>(glass.first).depth,
                  tint: t.widget<GlassSurface>(glass.first).tint,
                ),
                page,
              );
        final ink = Color.alphaBlend(foreground, background).computeLuminance();
        final paper = background.computeLuminance();
        final ratio =
            (ink > paper ? ink + .05 : paper + .05) /
            (ink > paper ? paper + .05 : ink + .05);
        expect(ratio, greaterThanOrEqualTo(minimum), reason: '$control');
      }

      readable(find.byKey(const ValueKey('study-tool-select')), 3);
      expect(find.byKey(const ValueKey('study-tool-hand')), findsNothing);
      readable(find.byTooltip('画笔与橡皮设置'), 3);
      readable(find.byTooltip('画布菜单'), 3);
      readable(find.byTooltip('插入图片、PDF 或文件'), 3);
      readable(find.byKey(const ValueKey('study-open-shelf')), 3);
      expect(
        t
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo))
            .onPressed,
        isNull,
      );
      await t.tap(find.byTooltip('画笔与橡皮设置'));
      await t.pumpAndSettle();
      readable(find.text('笔盒'), 4.5);
      readable(find.text('实时笔迹预览'), 4.5);
      readable(find.text(l10n.studyBrushResponseHint), 4.5);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });
  }

  testWidgets(
    'latest saved whole canvas refreshes and pending edits finish automatically',
    (t) async {
      final first = StudyDocument()..baseHash = 'old';
      final api = FixtureApi(first.json());
      final key = await open(t, api);
      final remote = StudyDocument()..baseHash = 'remote';
      remote.cards.add(
        StudyCard(
          id: 'remote',
          type: 'markdown',
          layer: 'main',
          rect: const Rect.fromLTWH(40, 70, 300, 200),
          text: '另一端内容',
          title: '远端',
        ),
      );
      api.doc = remote.json();
      api.syncEvents.add({
        'type': 'sync_done',
        'data': {'downloaded': 1},
      });
      await t.pumpAndSettle();
      expect(key.currentState!.document!.cards.single.id, 'remote');
      final local = key.currentState!.document!;
      local.cards.single.text = '本机未保存';
      local.changed();
      await t.pump(const Duration(milliseconds: 10));
      final latest = StudyDocument.fromJson(remote.json())
        ..baseHash = 'new-remote';
      latest.cards.single.text = '另一端再次修改';
      api.doc = latest.json();
      api.syncEvents.add({
        'type': 'sync_done',
        'data': {'downloaded': 1},
      });
      await t.pumpAndSettle();
      expect(key.currentState!.document!.cards.single.text, '本机未保存');
      expect(find.text('保留本机'), findsNothing);
      expect(find.text('采用另一端'), findsNothing);
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
      expect(api.doc['objects'].single['text'], '本机未保存');
      expect(api.savedDraft!['objects'].single['text'], '另一端再次修改');
      expect(find.byTooltip('已保存到本机'), findsNothing);
      final next = StudyDocument.fromJson(api.doc)..baseHash = 'next';
      next.cards.clear();
      api.doc = next.json();
      api.syncEvents.add({
        'type': 'sync_done',
        'data': {'downloaded': 1},
      });
      await t.pumpAndSettle();
      expect(key.currentState!.document!.cards, isEmpty);
      await t.pumpWidget(const SizedBox());
      await api.syncEvents.close();
    },
  );

  testWidgets('canvas catches up when a sync notification is missed', (
    t,
  ) async {
    final api = FixtureApi(StudyDocument().json());
    final key = await open(t, api);
    final remote = StudyDocument()..baseHash = 'arrived-without-event';
    remote.cards.add(
      StudyCard(
        id: 'arrived',
        type: 'markdown',
        layer: 'main',
        rect: const Rect.fromLTWH(40, 70, 300, 200),
        text: '已到本机但未推送',
        title: '收到更新',
      ),
    );
    api.doc = remote.json();
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(key.currentState!.document!.cards.single.id, 'arrived');
    await t.pumpWidget(const SizedBox());
    await api.syncEvents.close();
  });

  testWidgets('a local edit started during a remote read finishes saving', (
    t,
  ) async {
    final api = FixtureApi(StudyDocument().json());
    final key = await open(t, api);
    final read = Completer<Map<String, dynamic>>();
    api.nextRead = read;
    api.syncEvents.add({
      'type': 'sync_done',
      'data': {'downloaded': 1},
    });
    await t.pump();
    final doc = key.currentState!.document!;
    doc.cards.add(
      StudyCard(
        id: 'typing',
        type: 'markdown',
        layer: 'main',
        rect: const Rect.fromLTWH(40, 70, 300, 200),
        text: '刚刚开始写',
        title: '本机',
      ),
    );
    doc.changed();
    api.doc = (StudyDocument()..baseHash = 'remote-read').json();
    read.complete(api.doc);
    await t.pumpAndSettle();
    expect(key.currentState!.document!.cards.single.text, '刚刚开始写');
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    expect(api.doc['objects'].single['text'], '刚刚开始写');
    await t.pumpWidget(const SizedBox());
    await api.syncEvents.close();
  });

  testWidgets('a revision retry preserves the current format and the recovery copy', (
    t,
  ) async {
    final initial = StudyDocument();
    final api = FixtureApi(initial.json());
    final key = await open(t, api);
    api.doc = {...api.doc, 'revision': 1, 'base_hash': 'remote'};
    final doc = key.currentState!.document!;
    doc.cards.add(StudyCard(id:'new',type:'markdown',layer:'main',title:'local',rect:const Rect.fromLTWH(0,0,220,160)));
    doc.camera = const Offset(90,100);
    doc.changed();

    expect(await key.currentState!.flush(), isTrue);
    expect(api.savedDraft?['version'], StudyDocument.currentFormatVersion);
    expect(api.doc['version'], StudyDocument.currentFormatVersion);
    expect(api.doc['revision'], 2);
    expect(api.doc['camera']['x'], 40);
      expect(api.doc['objects'].single['title'],'local');

    await t.pumpWidget(const SizedBox());
    await api.syncEvents.close();
  });

  for (final conflicts in [2, 3]) {
    testWidgets('canvas save retries are bounded after $conflicts races', (
      t,
    ) async {
      final api = FixtureApi(StudyDocument().json())..saveConflicts = conflicts;
      final key = await open(t, api);
      final doc = key.currentState!.document!;
      doc.cards.add(StudyCard(id:'new',type:'markdown',layer:'main',title:'local',rect:const Rect.fromLTWH(0,0,220,160)));
    doc.camera = const Offset(90,100);
      doc.changed();
      final saved = await key.currentState!.flush();
      expect(saved, conflicts == 2);
      expect(doc.camera, const Offset(90, 100));
      if (saved) {
        expect(api.doc['camera']['x'], 40);
      expect(api.doc['objects'].single['title'],'local');
      } else {
        expect(doc.edit, greaterThan(0));
      }
      await t.pumpWidget(const SizedBox());
      await api.syncEvents.close();
    });
  }

  testWidgets('deleting the active marker writes the next stroke with the selected pen', (t) async {
    final api = FixtureApi(StudyDocument().json());
    final key = await open(t, api);
    await t.tap(find.byKey(const ValueKey('study-pen-4')));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('画笔与橡皮设置'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('删除当前收藏'));
    await t.pumpAndSettle();
    Navigator.pop(t.element(find.byType(Dialog)));
    await t.pumpAndSettle();
    final canvas = find.byKey(const ValueKey('study-input'));
    await t.dragFrom(t.getCenter(canvas), const Offset(55, 12), kind: ui.PointerDeviceKind.stylus);
    await t.pumpAndSettle();
    expect(await key.currentState!.flush(), isTrue);
    final stroke = StudyDocument.fromJson(api.doc).strokes.single;
    expect(stroke.brush!.family, 'fountain');
    expect(stroke.tool, 'pen');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('a saved pencil retains the exact opacity chosen by its owner', (t) async {
    final doc = StudyDocument(), api = FixtureApi(doc.json());
    final preset = StudyPenPreset('铅笔', 0xff4d5969, 4,
        const StudyBrush(family: 'pencil', opacity: .72));
    SharedPreferences.setMockInitialValues({
      'study.brush-presets.v1': jsonEncode({'presets': [preset.json()], 'selected': 0}),
    });
    final key = await open(t, api, resetPreferences: false);
    await t.tap(find.byKey(const ValueKey('study-tool-pen')));
    await t.pumpAndSettle();
    await t.dragFrom(t.getCenter(find.byKey(const ValueKey('study-input'))),
        const Offset(55, 12), kind: ui.PointerDeviceKind.stylus);
    await t.pumpAndSettle();
    expect(await key.currentState!.flush(), isTrue);
    expect(StudyDocument.fromJson(api.doc).strokes.single.brush!.opacity, .72);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('pen dock does not draw ink and brush choice is saved', (
    t,
  ) async {
    final capture = GlobalKey();
    final key = await open(
      t,
      FixtureApi(StudyDocument().json()),
      capture: capture,
    );
    await t.tap(find.byKey(const ValueKey('study-tool-pen')));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('画笔与橡皮设置'));
    await t.pumpAndSettle();
    final header = t.getRect(find.text('笔盒'));
    final boundary =
        capture.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = (await t.runAsync(() => boundary.toImage(pixelRatio: 1)))!;
    final pixels = (await t.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    ))!;
    var dark = 0;
    for (var y = header.top.ceil(); y < header.bottom.floor(); y++) {
      for (var x = header.left.ceil(); x < header.right.floor(); x++) {
        final i = (y * image.width + x) * 4;
        if (pixels.getUint8(i) < 120 &&
            pixels.getUint8(i + 1) < 120 &&
            pixels.getUint8(i + 2) < 120) {
          dark++;
        }
      }
    }
    image.dispose();
    expect(dark, greaterThan(20), reason: '笔触预览不能覆盖其边界外的笔盒标题');
    await t.tap(find.text('铅笔').last);
    await t.pumpAndSettle();
    expect(key.currentState!.document!.strokes, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('study.brush-presets.v1'), contains('pencil'));
    final saved = jsonDecode(prefs.getString('study.brush-presets.v1')!);
    expect(saved['presets'][0]['name'], '铅笔');
    // Older versions could save a new brush under a stale built-in name.
    saved['presets'][0]['name'] = '钢笔';
    await prefs.setString('study.brush-presets.v1', jsonEncode(saved));
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await open(t, FixtureApi(StudyDocument().json()), resetPreferences: false);
    expect(find.byTooltip('钢笔：点选，再点设置'), findsNothing);
    expect(find.byTooltip('铅笔：点选，再点设置'), findsNWidgets(2));
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets(
    'real text selection offsets and video time reach context; missing model is visible',
    (t) async {
      final d = StudyDocument()
        ..cards.add(
          StudyCard(
            id: 'text',
            type: 'markdown',
            layer: 'main',
            rect: const Rect.fromLTWH(130, 80, 500, 400),
            text: '前😀后选中内容',
            title: '材料',
          ),
        );
      final api = FixtureApi(d.json());
      final key = await open(t, api);
      await selectMarkdownText(t, '前😀后选中内容', 3, 6);
      await t.tap(find.text('旁问').hitTestable());
      await t.pumpAndSettle();
      expect(api.selection?['objects'], ['text']);
      expect(api.selection?['selection']['start'], 3);
      expect(api.selection?['selection']['end'], 6);
      expect(api.selection!.containsKey('include_video'), isFalse);
      expect(key.currentState!.document!.cards.last.sources.single.quote, '后选中');
      await t.enterText(find.byType(TextField).last, '解释选区');
      await t.tap(find.byTooltip('发送'));
      await t.pumpAndSettle();
      expect(find.text('尚未配置模型，请到设置添加'), findsOneWidget);
      expect(key.currentState!.document!.cards.where((c) => c.type != 'aside').single.id, 'text');
      expect(api.conversations.values.single['turns'], isNotEmpty);

      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );
  testWidgets('drawn ink is attached as one bounded real PNG after 「看图」', (
    t,
  ) async {
    final api = FixtureApi(StudyDocument().json());
    final key = await open(t, api);
    await t.tap(find.byKey(const ValueKey('study-tool-pen')));
    await t.pumpAndSettle();
    await t.dragFrom(
      const Offset(400, 350),
      const Offset(160, 90),
      kind: ui.PointerDeviceKind.stylus,
    );
    await t.pumpAndSettle();
    expect(key.currentState!.document!.strokes, isNotEmpty);
    await t.tap(find.byKey(const ValueKey('study-tool-region')));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('矩形框选'));
    await t.pumpAndSettle();
    final drag = await t.startGesture(const Offset(370, 320), kind: ui.PointerDeviceKind.stylus);
    await drag.moveTo(const Offset(590, 470));
    await drag.up();
    await t.pumpAndSettle();
    await t.tap(find.text('问 AI').last);
    await t.pumpAndSettle();
    expect(api.uploadedSnapshot, isNull);
    await t.enterText(find.byKey(const ValueKey('study-quick-question')), '解释这条实际笔迹');
    await t.runAsync(() async {
      await t.tap(find.text('看图'));
      for (var i = 0; i < 80 && find.byKey(const ValueKey('study-quick-shot')).evaluate().isEmpty; i++) {
        await t.pump();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await t.pumpAndSettle();
    await t.runAsync(() async {
      await t.tap(find.byTooltip('发送问题'));
      for (var i = 0; i < 80 && api.request == null; i++) {
        await t.pump();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await t.pumpAndSettle();
    final attachment = (api.request!['attachments'] as List).single as Map;
    expect(attachment['id'], 'snapshot');
    final bytes = api.uploadedSnapshot!;
    expect(bytes.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    final codec = (await t.runAsync(() => ui.instantiateImageCodec(bytes)))!;
    final frame = (await t.runAsync(codec.getNextFrame))!;
    expect(frame.image.width, lessThanOrEqualTo(1600));
    expect(frame.image.height, lessThanOrEqualTo(1600));
    expect(bytes.length, lessThanOrEqualTo(3 * 1024 * 1024));
    final pixels = (await t.runAsync(
      () => frame.image.toByteData(format: ui.ImageByteFormat.rawRgba),
    ))!;
    var dark = 0;
    for (var i = 0; i < pixels.lengthInBytes; i += 4) {
      if (pixels.getUint8(i) < 120 &&
          pixels.getUint8(i + 1) < 120 &&
          pixels.getUint8(i + 2) < 120) {
        dark++;
      }
    }
    expect(dark, greaterThan(10), reason: '选区附件必须包含实际画出的深色笔迹');
    frame.image.dispose();
    codec.dispose();

    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets(
    'clicking a citation focuses the moved source and exposes its real excerpt',
    (t) async {
      final d = StudyDocument()
        ..cards.addAll([
          StudyCard(
            id: 'source',
            type: 'markdown',
            layer: 'main',
            rect: const Rect.fromLTWH(1800, 800, 500, 600),
            title: '原资料',
            text: '前😀后选中内容',
          ),
          StudyCard(
            id: 'answer',
            type: 'markdown',
            layer: 'main',
            rect: const Rect.fromLTWH(130, 60, 520, 440),
            title: '协议卡',
            generation: 'protocol-fixture',
            text: '引用导航测试',
            sources: [
              StudyAnchor(
                id: 'object-source',
                objectId: 'source',
                kind: 'text',
                workspaceId: 'lec:fixture',
                start: 3,
                end: 6,
                quote: '后选中',
              ),
            ],
          ),
        ]);
      final key = await open(t, FixtureApi(d.json()));
      final before = key.currentState!.document!.camera;
      await t.tap(find.byTooltip(l10n.studyCardMore).hitTestable().first);
      await t.pumpAndSettle();
      await t.tap(find.text(l10n.studySelectionSource('后选中')));
      await t.pumpAndSettle();
      expect(key.currentState!.document!.camera, isNot(before));
      // It lands like a citation: the passage lit, and a way back.
      expect(
        key.currentState!.document!.cards
            .singleWhere((c) => c.id == 'source')
            .text,
        '前😀后选中内容',
      );
      expect(find.text('原资料'), findsOneWidget);
      expect(key.currentState!.returnFromSource(), isTrue);
      await t.pumpAndSettle();
      expect(key.currentState!.document!.camera, before);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );
}
