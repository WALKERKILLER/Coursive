import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/core/models.dart';
import 'package:coursive/core/profile.dart';
import 'package:coursive/core/plugins.dart';
import 'package:coursive/features/assistant/task_inbox.dart';
import 'package:coursive/features/schedule/schedule_store.dart';
import 'package:coursive/features/schedule/schedule_widgets.dart';
import 'package:coursive/shell.dart';
import 'package:coursive/features/study_canvas/canvas_page.dart';
import 'package:coursive/widgets/glass_rail.dart';
import 'package:coursive/features/assistant/assistant_controller.dart';
import 'package:coursive/features/assistant/assistant_panel.dart';
import 'package:coursive/features/home/canvas_start.dart';
import 'package:coursive/features/home/home_layout.dart';
import 'package:coursive/features/home/home_modules.dart';
import 'package:coursive/features/courses/course_page.dart';
import 'package:coursive/features/library/notebooks.dart' show openNotebook;
import 'package:coursive/features/materials/materials_page.dart';
import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:coursive/theme/prefs.dart';
import 'study_canvas_ui_test.dart' show FixtureApi, selectMarkdownText;

class CanvasStartFixtureApi extends FixtureApi {
  CanvasStartFixtureApi() : super(StudyDocument().json());
  Completer<void>? lectureRead;
  final recent = <Map<String, dynamic>>[];
  final canvasRows = <Map<String, dynamic>>[];
  final patches = <Map<String, dynamic>>[];
  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    if (path == '/agent/sessions/resident' || path == '/agent/sessions/scheduled') {
      return {'kind': path.endsWith('resident') ? 'bot' : 'task', 'messages': []};
    }
    if (path == '/api/recent') return recent;
    if (path == '/api/lectures/fixture') {
      if (lectureRead != null) await lectureRead!.future;
      return {
        'lecture': {
          'id': 'fixture',
          'title': 'Lecture',
          'dir': 'courses/fixture',
        },
      };
    }
    if (path == '/api/lectures/fixture/media') return {'streams': []};
    return super.get(path, query);
  }

  Map? lastChat;
  @override
  Stream<Map<String, dynamic>> sse(String path, {String method = 'GET', Object? body}) {
    if (path != '/agent/chat') return super.sse(path, method: method, body: body);
    lastChat = {'route': path, 'method': method, 'request': body};
    return Stream.fromIterable([
      {'type':'start', 'session_id':'shared-session'},
      {'type':'text', 'delta':'Selection received'},
      {'type':'done'},
    ]);
  }

  final bundles=<int>[];
  @override Future<dynamic> importCanvasBundle(Stream<List<int>> data,int length) async {
    await for(final bytes in data){bundles.addAll(bytes);}
    return {'id':'nb:0123456789abcdef0123456789abcdef','title':'Pack'};
  }
  final created = <String?>[];
  final removed = <String>[];
  Completer<void>? discard;
  final seenPacks = <String>[];
  @override
  Future<dynamic> listCanvases({String? packId, String? query, int? limit}) async => canvasRows;

  @override
  Future<dynamic> patchCanvas(String id, Map<String, dynamic> changes) async {
    final row = canvasRows.where((row) => row['id'] == id).firstOrNull ?? {'id': id};
    row.addAll(changes);
    patches.add(changes);
    return row;
  }
  @override
  Future<dynamic> createCanvas({
    String? title,
    List<String>? packIds,
    List<String>? initialFiles,
    String? lectureId,
  }) async {
    created.add(title);
    return {
      'id': 'nb:0123456789abcdef0123456789abcdef',
      'title': title ?? l10n.canvasUntitled,
    };
  }

  @override
  Future<dynamic> deleteCanvas(String id, {bool onlyEmpty = false}) async {
    if (!onlyEmpty) {
      final count = canvasRows.length;
      canvasRows.removeWhere((row) => row['id'] == id);
      expect(canvasRows, hasLength(count - 1));
    }
    removed.add(id);
    await discard?.future;
    return {};
  }

  @override
  Future<dynamic> libraryCatalog({String? courseId}) async {
    seenPacks.add(courseId!);
    return [];
  }

  @override
  Future<dynamic> importCanvasAsset(
    String id,
    String name,
    Stream<List<int>> bytes,
    int size,
  ) async => {
    'objects': [
      StudyCard(
        id: 'file',
        type: 'markdown',
        title: name,
        layer: 'main',
        rect: const Rect.fromLTWH(0, 0, 200, 200),
      ).json(),
    ],
  };
}

class _App extends AppState {
  _App(this.api) : super(DaemonService());
  @override
  final CanvasStartFixtureApi api;
}

class _Agent extends AssistantController {
  _Agent(AppState app) : super(app, ScreenContext(), PlayerHub());
  final tasks = <String>[];
  Map<String, dynamic>? sentCanvas;
  @override
  bool get ready => available;
  bool available = true;
  @override
  Future<void> send(String text, {Map<String, dynamic>? canvas, VoidCallback? onStarted}) async {
    sentCanvas = canvas;
    tasks.add(text);
    if (canvas != null) await super.send(text, canvas: canvas, onStarted: onStarted);
  }
}

Future<(CanvasStartFixtureApi, _Agent)> pump(WidgetTester t, Widget body, {void Function(CanvasStartFixtureApi)? seed}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await UiPrefs.load(), api = CanvasStartFixtureApi(), app = _App(api);
  seed?.call(api);
  app.courses = [
    Course({'id': 'new', 'title': 'Current Pack', 'term': '2026'}),
    Course({'id': 'old', 'title': 'History Pack', 'term': '2025'}),
  ];
  final agent = _Agent(app);
  final profile = await UserProfile.load()
    ..showQuote = false;
  addTearDown(agent.dispose);
  t.view.physicalSize = const Size(1200, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<UserProfile>.value(value: profile),
        ChangeNotifierProvider(create: (_) => ScreenContext()),
        ChangeNotifierProvider(create: (_) => PlayerHub()),
        ChangeNotifierProvider(create: (_) => PluginStore(app)),
        ChangeNotifierProvider(create: (_) => ScheduleStore(app)),
        ChangeNotifierProvider(create: (_) => ScheduleFocus()),
        ChangeNotifierProvider(create: (_) => TaskInbox(app)),
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<AssistantController>.value(value: agent),
        ChangeNotifierProvider<UiPrefs>.value(value: prefs),
      ],
      child: MaterialApp(home: Scaffold(body: body)),
    ),
  );
  await t.pump();
  return (api, agent);
}

void main() {
  Widget tile(HomeModule module) => SizedBox(
    width: 700,
    height: 350,
    child: Builder(builder: (context) =>
        buildHomeModule(context, HomeTile(module, const TileSize(2, 2)))),
  );

  testWidgets('Continue opens the current canvas and requests its recording reader', (t) async {
    await pump(t, tile(HomeModule.continueWatching), seed: (api) {
      api.recent.add({'id': 'fixture', 'course_id': 'new', 'title': 'Recording A'});
    });
    await t.tap(find.text('Recording A'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    final page = t.widget<CanvasPage>(find.byType(CanvasPage));
    expect((page.id, page.focusRecording), ('lec:fixture', true));
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('This term opens its course detail and All selects Materials', (t) async {
    await pump(t, tile(HomeModule.courses));
    final selected = <int>[];
    final detach = ShellNav.attach([], selected.add, () => Tabs.home);
    addTearDown(detach);
    expect(find.text('History Pack'), findsNothing);
    await t.tap(find.text(l10n.commonAll));
    expect(selected, [Tabs.materials]);
    await t.tap(find.text('Current Pack'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(t.widget<CoursePage>(find.byType(CoursePage)).courseId, 'new');
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('recent canvas hover and context menu patch and delete the same canvas', (t) async {
    const id = 'nb:0123456789abcdef0123456789abcdef';
    final (api, _) = await pump(t, tile(HomeModule.canvases), seed: (api) {
      api.canvasRows.add({'id': id, 'kind': 'notebook', 'title': 'Revision board'});
    });
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(t.getCenter(find.text('Revision board')));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip(l10n.commonMore));
    await t.pumpAndSettle();
    await t.tap(find.text(l10n.canvasPin));
    await t.pumpAndSettle();
    expect(api.patches.single, {'pinned': true});
    Future<void> contextMenu(String title) async {
      await t.tapAt(t.getCenter(find.text(title)), buttons: kSecondaryMouseButton);
      await t.pumpAndSettle();
    }
    await contextMenu('Revision board');
    await t.tap(find.text(l10n.commonRename));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Renamed board');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(api.patches.last, {'title': 'Renamed board'});
    await contextMenu('Renamed board');
    await t.tap(find.text(l10n.commonDelete));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, l10n.commonDelete));
    await t.pumpAndSettle();
    expect(api.removed, [id]);
    expect(find.text('Renamed board'), findsNothing);
    await mouse.removePointer();
  });
  testWidgets('lecture can be closed while its metadata retry is pending', (t) async {
    final (api, _) = await pump(t, const Text('library'));
    api.lectureRead = Completer<void>();
    final parent = t.element(find.text('library'));
    Navigator.of(parent).push(
      MaterialPageRoute<void>(builder: (_) => const CanvasPage(id: 'lec:fixture')),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text(l10n.playerPreparing), findsOneWidget);
    t.view.physicalSize = const Size(600, 280);
    api.lectureRead!.completeError(StateError(List.filled(18, 'offline').join('\n')));
    await t.pumpAndSettle();
    expect(find.byType(BackButton), findsOneWidget);
    expect(t.takeException(), isNull);

    api.lectureRead = Completer<void>();
    await t.ensureVisible(find.text(l10n.commonRetry));
    await t.tap(find.text(l10n.commonRetry));
    await t.pump();
    expect(find.text(l10n.playerPreparing), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('library'), findsOneWidget);
    api.lectureRead!.complete();
    await t.pumpAndSettle();
    expect(find.byType(CanvasPage), findsNothing);
    expect(parent.read<PlayerHub>().value, isNull);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'lecture opens its canvas even when no playable recording exists',
    (t) async {
      await pump(t, const CanvasPage(id: 'lec:fixture'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(StudyCanvas), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'desktop shell switches four main and three auxiliary destinations',
    (t) async {
      await pump(t, const AppShell());
      await t.pump();
      final rail = find.byKey(const ValueKey('shell-rail'));
      expect(t.widget<GlassNavRail>(rail).items, hasLength(4));
      expect(find.byType(AssistantPanel), findsOneWidget);
      for (final entry in [
        (l10n.canvasMaterials, Tabs.materials),
        (l10n.commonSchedule, Tabs.schedule),
        (l10n.navTasks, Tabs.tasks),
        (l10n.commonDownload, Tabs.downloads),
        (l10n.commonPlugins, Tabs.plugins),
        (l10n.commonSettings, Tabs.settings),
        (l10n.navCanvas, Tabs.home),
      ]) {
        final target = find.descendant(
          of: rail,
          matching: find.byTooltip(entry.$1),
        );
        if (target.evaluate().isNotEmpty) {
          await t.tap(target.first);
        } else {
          await t.tap(
            find.descendant(of: rail, matching: find.text(entry.$1)).first,
          );
        }
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(ShellNav.current, entry.$2);
      }
      await t.tap(find.text(l10n.canvasStartNew).first);
      await t.pump();
      await t.pump(const Duration(milliseconds: 450));
      expect(find.byType(StudyCanvas), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('canvas capsule overlays the same session and freezes its selection', (t) async {
    final (api, agent) = await pump(t, const CanvasGrid());
    agent.sessionId = 'shared-session';
    agent.messages = [ChatMessage.user('Previous conversation')];
    final original = StudyDocument()..cards.add(StudyCard(
      id: 'source', type: 'markdown', layer: 'main', text: 'Select this source',
      rect: const Rect.fromLTWH(120, 120, 420, 220),
    ));
    api.doc = original.json();
    api.viewport = {'camera': {'x': 0, 'y': 0, 'z': 1}};
    await t.tap(find.text(l10n.canvasStartNew));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    final surface = find.byType(StudyCanvas);
    final state = t.state<StudyCanvasState>(surface);
    final before = (t.getRect(surface), state.document!.camera, state.document!.zoom);
    expect(find.byType(AssistantPanel), findsNothing);
    await t.tap(find.byKey(const ValueKey('study-tool-select')));
    await t.pumpAndSettle();
    await selectMarkdownText(t, 'Select this source', 7, 11);
    final capsule = find.byKey(const ValueKey('study-assistant-capsule'));
    expect(t.getCenter(capsule).dx, greaterThan(900));
    await t.tap(capsule);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(AssistantPanel), findsOneWidget);
    expect(find.text('Previous conversation'), findsOneWidget);
    await t.enterText(find.descendant(of: find.byType(AssistantPanel), matching: find.byType(TextField)).last, 'Explain this');
    await t.pump();
    await t.tap(find.descendant(of: find.byType(AssistantPanel), matching: find.byIcon(Icons.arrow_upward_rounded)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(agent.tasks, ['Explain this']);
    expect(agent.sentCanvas?['id'], 'nb:0123456789abcdef0123456789abcdef');
    expect(agent.sentCanvas?['selection']['objects'], ['source']);
    expect(agent.sentCanvas?['selection']['selection']['start'], 7);
    expect(agent.sentCanvas?['selection']['selection']['end'], 11);
    expect(agent.sentCanvas?['selection']['revision'], state.document!.revision);
    final wire = jsonDecode(File('../daemon/internal/server/testdata/canvas-library/resident-chat.json').readAsStringSync()) as Map;
    expect(api.lastChat?['route'], wire['route']);
    expect(api.lastChat?['method'], wire['method']);
    final payload = api.lastChat?['request'] as Map;
    expect(payload['session_id'], wire['request']['session_id']);
    expect(payload['message'], wire['request']['message']);
    expect(payload.containsKey('context'), isFalse);
    final selected = wire['request']['canvas']['selection'] as Map;
    expect(payload['canvas']['id'], wire['request']['canvas']['id']);
    expect(payload['canvas']['selection']['revision'], selected['revision']);
    expect(payload['canvas']['selection']['objects'], selected['objects']);
    for (final entry in (selected['selection'] as Map).entries) {
      expect(payload['canvas']['selection']['selection'][entry.key], entry.value);
    }
    await t.tap(find.byTooltip(l10n.commonCollapse));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect((t.getRect(surface), state.document!.camera, state.document!.zoom), before);
    expect(find.byType(AssistantPanel), findsNothing);
    expect(agent.sessionId, 'shared-session');
    expect(state.document!.cards.single.id, 'source');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  for (final available in [true, false]) {
    testWidgets('a canvas start intent stays in the resident session (ready: $available)', (t) async {
      // The resident avatar continues to animate while its dialog is open.
      Future<void> animateRoute() async {
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        await t.pump();
      }

      final (api, agent) = await pump(t, const Text('library'));
      await agent.openSession('resident');
      await agent.openSession('scheduled');
      agent.available = available;
      unawaited(openNotebook(t.element(find.text('library')), '0123456789abcdef0123456789abcdef',
        'Review', packIds: const ['math'], intent: 'Prepare a review'));
      await animateRoute();
      expect(find.byType(AssistantPanel), findsNothing);
      expect(find.byKey(const ValueKey('study-stage-idle')), findsNothing);
      expect(api.doc['objects'], isEmpty);
      if (!available) {
        expect(api.lastChat, isNull);
        agent.available = true;
        await t.tap(find.byKey(const ValueKey('study-assistant-capsule')));
        await animateRoute();
        final field = find.descendant(of: find.byType(AssistantPanel), matching: find.byType(TextField)).last;
        expect(t.widget<TextField>(field).controller!.text, 'Prepare a review');
        await t.enterText(field, 'Review the examples');
        await t.tap(find.byTooltip(l10n.commonCollapse));
        await animateRoute();
        await t.tap(find.byKey(const ValueKey('study-assistant-capsule')));
        await animateRoute();
        expect(t.widget<TextField>(field).controller!.text, 'Review the examples');
        await t.tap(find.byTooltip(l10n.chatSend));
        await animateRoute();
      }
      final wire = jsonDecode(File('../daemon/internal/server/testdata/canvas-library/resident-chat.json').readAsStringSync());
      final request = api.lastChat!['request'] as Map;
      expect(request['session_id'], 'resident');
      expect(request['message'], available ? 'Prepare a review' : 'Review the examples');
      for (final key in ['task', 'context_scope']) {
        expect(request['canvas'][key], wire['start_intent'][key]);
      }
      expect(request['canvas']['selection']['objects'], isEmpty);
      expect(api.conversations, isEmpty);
      expect(api.doc['objects'], isEmpty);
      if (!available) {
        final field = find.descendant(of: find.byType(AssistantPanel), matching: find.byType(TextField)).last;
        await t.enterText(field, 'One more question');
        await t.pump();
        await t.tap(find.byTooltip(l10n.chatSend));
        await animateRoute();
        expect(api.lastChat!['request']['message'], 'One more question');
        expect(api.lastChat!['request']['canvas']['task'], isNull);
        expect(api.lastChat!['request']['canvas']['context_scope'], isNull);
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 3));
    });
  }

  testWidgets('blank opens directly and closing requests conditional discard', (
    t,
  ) async {
    final (api, _) = await pump(t, const CanvasGrid());
    await t.pumpAndSettle();
    await t.tap(find.text(l10n.canvasStartNew));
    await t.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(StudyCanvas), findsOneWidget);
    expect(api.created, [null]);
    await t.tap(find.byTooltip('返回').first);
    await t.pumpAndSettle();
    expect(api.removed, hasLength(1));
    expect(find.byType(StudyCanvas), findsNothing);
  });
  for (final failed in [false, true]) {
    testWidgets('can leave an unread new notebook (failed: $failed)', (t) async {
      final (api, _) = await pump(t, const CanvasGrid());
      final read = Completer<Map<String, dynamic>>();
      api.nextRead = read;
      await t.tap(find.text(l10n.canvasStartNew));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      if (failed) {
        read.completeError(StateError('offline'));
        await t.pumpAndSettle();
      }
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(find.byType(StudyCanvas), findsNothing);
      expect(api.removed, isEmpty);
      if (!failed) read.complete(api.doc);
      await t.pump();
    });
  }
  testWidgets('a delayed or failed empty check cannot trap the user', (t) async {
    final (api, _) = await pump(t, const CanvasGrid());
    await t.tap(find.text(l10n.canvasStartNew));
    await t.pumpAndSettle();
    api.discard = Completer<void>();
    await t.tap(find.byTooltip('返回').first);
    await t.pumpAndSettle();
    expect(find.byType(StudyCanvas), findsNothing);
    expect(api.removed, hasLength(1));
    api.discard!.completeError(StateError('offline'));
    await t.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
  });
  testWidgets('an old local recovery draft leaves the current notebook available', (t) async {
    final (api, _) = await pump(t, const CanvasGrid());
    const key = 'notebook-draft-0123456789abcdef0123456789abcdef';
    final prefs = await SharedPreferences.getInstance();
    final retired = jsonEncode({...api.doc, 'version': 9});
    await prefs.setString(key, retired);
    await t.tap(find.text(l10n.canvasStartNew));
    await t.pumpAndSettle();
    final canvas = t.state<StudyCanvasState>(find.byType(StudyCanvas));
    expect(canvas.document!.json()['version'], StudyDocument.currentFormatVersion);
    expect(find.text(l10n.canvasUseRemoteDraft), findsNothing);
    expect(prefs.getString(key), retired);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('leaving a recovery conflict preserves the notebook and draft', (t) async {
    final (api, _) = await pump(t, const CanvasGrid());
    const key = 'canvas-draft-v${StudyDocument.currentFormatVersion}-nb:0123456789abcdef0123456789abcdef';
    final prefs = await SharedPreferences.getInstance();
    final draft = jsonEncode(api.doc);
    await prefs.setString(key, draft);
    await t.tap(find.text(l10n.canvasStartNew));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('返回').first);
    await t.pumpAndSettle();
    await t.tap(find.text(l10n.studyKeepEditing));
    await t.pumpAndSettle();
    expect(find.byType(StudyCanvas), findsOneWidget);
    await t.tap(find.byTooltip('返回').first);
    await t.pumpAndSettle();
    await t.tap(find.text(l10n.studyDiscardAndLeave));
    await t.pumpAndSettle();
    expect(find.byType(StudyCanvas), findsNothing);
    expect(api.removed, isEmpty);
    expect(prefs.getString(key), draft);
  });
  testWidgets('a failed remote choice leaves the recovered notebook available for retry', (t) async {
    final (api, _) = await pump(t, const CanvasGrid());
    const key = 'canvas-draft-v${StudyDocument.currentFormatVersion}-nb:0123456789abcdef0123456789abcdef';
    final prefs = await SharedPreferences.getInstance();
    final local = StudyDocument()
      ..cards.add(StudyCard(id: 'draft', type: 'markdown', layer: 'main',
          rect: const Rect.fromLTWH(20, 20, 300, 150))..text = 'unsaved edit');
    final draft = jsonEncode(local.json());
    await prefs.setString(key, draft);
    api.viewport = {'camera': {'x': 25, 'y': 72, 'z': 1.5}, 'collapsed_ids': ['draft']};
    await t.tap(find.text(l10n.canvasStartNew));
    await t.pumpAndSettle();
    final state = t.state<StudyCanvasState>(find.byType(StudyCanvas));
    expect(state.document!.camera, const Offset(25, 72));
    expect(state.document!.zoom, 1.5);
    expect(state.document!.cards.single.collapsed, isTrue);
    state.document!.camera = const Offset(81, 42);
    final read = Completer<Map<String, dynamic>>();
    api.nextRead = read;
    await t.tap(find.text(l10n.canvasUseRemoteDraft));
    await t.pump();
    read.completeError(StateError('offline'));
    await t.pumpAndSettle();
    expect(prefs.getString(key), draft);
    expect(state.document!.cards.single.text, 'unsaved edit');
    expect(find.text(l10n.canvasUseRemoteDraft), findsOneWidget);
    await t.tap(find.text(l10n.canvasUseRemoteDraft));
    await t.pumpAndSettle();
    expect(state.document!.cards, isEmpty);
    expect(state.document!.camera, const Offset(81, 42));
    expect(prefs.getString(key), isNull);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('keeping notebook edits preserves the latest shared view and the local view', (t) async {
    final (api, _) = await pump(t, const CanvasGrid());
    final original = StudyDocument()
      ..cards.add(StudyCard(id: 'card', type: 'markdown', layer: 'main',
          rect: const Rect.fromLTWH(40, 50, 320, 300)));
    api.doc = original.json();
    api.viewport = {'camera': {'x': 12, 'y': 34, 'z': 1}, 'collapsed_ids': []};
    await t.tap(find.text(l10n.canvasStartNew));
    await t.pumpAndSettle();
    final canvas = t.state<StudyCanvasState>(find.byType(StudyCanvas));
    final local = canvas.document!;
    local.cards.single.text = 'local edit';
    local.changed();
    final remote = StudyDocument.fromJson(api.doc)
      ..revision = 1
      ..baseHash = 'remote'
      ..camera = const Offset(250, 150);
    remote.cards.single
      ..collapsed = true
      ..expandedH = 300
      ..rect = const Rect.fromLTWH(40, 50, 320, 60);
    api.doc = remote.json();
    expect(await canvas.flush(), isFalse);
    await t.pumpAndSettle();
    await t.tap(find.text(l10n.canvasKeepLocalDraft));
    await t.pumpAndSettle();
    expect(api.doc['revision'], 2);
    expect(api.doc['camera'], remote.json()['camera']);
    final saved = api.doc['objects'].single;
    expect(saved['text'], 'local edit');
    expect(saved['collapsed'], isTrue);
    expect(saved['h'], 60);
    expect(saved['expanded_h'], 300);
    expect(local.camera, const Offset(12, 34));
    expect(local.cards.single.collapsed, isFalse);
    expect(local.cards.single.rect.height, 300);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('canvas-draft-v${StudyDocument.currentFormatVersion}-nb:0123456789abcdef0123456789abcdef'), isNull);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('assistant button stays top-right and re-docks the right pane', (t) async {
    await pump(t, const AppShell());
    await t.pump();
    expect(find.byType(AssistantPanel), findsOneWidget);
    expect(find.byType(SegmentedButton<String>), findsNothing);
    expect(find.byTooltip(l10n.chatAllSessions), findsOneWidget);
    expect(find.byTooltip(l10n.chatNewSession), findsOneWidget);
    final element = t.element(find.byType(AppShell));
    final agent = element.read<AssistantController>();
    await t.tap(find.byTooltip(l10n.chatNewSession));
    await t.pump();
    expect(agent.sessionId, isNull);
    expect(agent.course, isNull);
    await agent.openCourseAgent('pack', 'Pack', fresh: true);
    element.read<UiPrefs>().update((p) => p.assistantDocked = false);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(AssistantPanel), findsNothing);
    final rightPill = find.byKey(const ValueKey('shell-assistant-right'));
    expect(rightPill, findsOneWidget);
    expect(t.getCenter(rightPill).dx, greaterThan(900));
    expect(t.getCenter(rightPill).dy, lessThan(120));
    await t.tap(rightPill);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(element.read<UiPrefs>().assistantDocked, isTrue);
    expect(agent.course?.id, 'pack');
    expect(find.byType(AssistantPanel), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('a .coursive drop opens the imported workspace exactly once',(t)async{
    final (api,_)=await pump(t,const CanvasGrid());
    await t.pumpAndSettle();
    t.widget<DropTarget>(find.byType(DropTarget)).onDragDone!(DropDoneDetails(files:[DropItemFile.fromData(Uint8List.fromList([80,75]),name:'Pack.coursive',path:'Pack.coursive')],globalPosition:Offset.zero,localPosition:Offset.zero));
    await t.pumpAndSettle();
    expect(api.created,isEmpty);expect(api.bundles,[80,75]);expect(find.byKey(const ValueKey('study-input')),findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('a dropped file supplies a canvas title and an imported card', (
    t,
  ) async {
    final (api, _) = await pump(t, const CanvasGrid());
    await t.pumpAndSettle();
    t.widget<DropTarget>(find.byType(DropTarget)).onDragDone!(
      DropDoneDetails(
        files: [
          DropItemFile.fromData(
            Uint8List.fromList([65]),
            name: 'Review.md',
            path: 'Review.md',
          ),
        ],
        globalPosition: Offset.zero,
        localPosition: Offset.zero,
      ),
    );
    await t.pumpAndSettle();
    expect(api.created, ['Review']);
    expect(api.doc['objects'].single['title'], 'Review.md');
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('the folder browser finds courses across terms', (t) async {
    await pump(t, const MaterialsPage());
    expect(find.text('Current Pack'), findsOneWidget);
    expect(find.text('History Pack'), findsOneWidget);
    await t.enterText(find.descendant(of: find.byType(SearchBar), matching: find.byType(TextField)), 'History');
    await t.pumpAndSettle();
    expect(find.text('History Pack'), findsOneWidget);
    expect(find.text('Current Pack'), findsNothing);
  });
}
