import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/features/assistant/assistant_controller.dart';
import 'package:coursive/features/assistant/assistant_launcher.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:coursive/theme/tokens.dart';
import 'package:coursive/widgets/page_fab.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SessionsApi extends Api {
  _SessionsApi() : super('http://localhost', 'synthetic');

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async =>
      const [];
}

class _LauncherApp extends AppState {
  _LauncherApp() : super(DaemonService()) {
    agent = {'state': 'ready'};
  }

  @override
  final Api api = _SessionsApi();
}

/// The mascot never stops blinking, so let the launcher's own motion finish.
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late UiPrefs prefs;
  late _LauncherApp app;
  late ScreenContext screen;
  late PlayerHub players;
  late AssistantController assistant;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await UiPrefs.load();
    prefs.update((p) => p.assistantDocked = false);
    app = _LauncherApp();
    screen = ScreenContext();
    players = PlayerHub();
    assistant = AssistantController(app, screen, players);
    PageFab.shown.value = false;
  });

  tearDown(() {
    assistant.dispose();
    app.dispose();
    screen.dispose();
    players.dispose();
    prefs.dispose();
  });

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider.value(value: screen),
          ChangeNotifierProvider.value(value: assistant),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomRight,
              child: AssistantLauncher(),
            ),
          ),
        ),
      ),
    );
    await settle(t);
  }

  testWidgets("the launcher rises above a page's own button", (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider.value(value: screen),
          ChangeNotifierProvider.value(value: assistant),
        ],
        child: MaterialApp(
          home: Stack(
            children: [
              Positioned.fill(
                child: Navigator(
                  onGenerateRoute: (_) => MaterialPageRoute(
                    builder: (_) => Scaffold(
                      floatingActionButton: PageFab(
                        child: FloatingActionButton.extended(
                          key: const Key('page'),
                          onPressed: () {},
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('新建'),
                        ),
                      ),
                      body: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
              const Positioned(
                right: Space.lg,
                bottom: Space.lg,
                child: PageFabClearance(child: AssistantLauncher()),
              ),
            ],
          ),
        ),
      ),
    );
    await settle(t);
    final page = t.getRect(find.byKey(const Key('page')));
    final launcher = t.getRect(
      find.byKey(const ValueKey('shell-assistant-launcher')),
    );
    expect(launcher.overlaps(page), isFalse);
    expect(launcher.bottom, lessThan(page.top));
    expect(t.takeException(), isNull);
  });

  testWidgets('the launcher unfolds on hover and docks the panel', (t) async {
    // Left in a course agent, 问 小 C still asks the bot itself.
    assistant.view = 'sessions';
    assistant.course = (id: 'OS', title: '操作系统');
    await pump(t);
    expect(find.text('问 小 C'), findsNothing);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      t.getCenter(find.byKey(const ValueKey('shell-assistant-launcher'))),
    );
    await settle(t);
    expect(find.text('问 小 C'), findsOneWidget);
    expect(find.byKey(const ValueKey('shell-assistant-course')), findsNothing);
    await t.tap(find.byKey(const ValueKey('shell-assistant-launcher')));
    await settle(t);
    expect(prefs.assistantDocked, isTrue);
    expect((assistant.view, assistant.course), ('bot', null));
    expect(t.takeException(), isNull);
  });

  testWidgets('a course page adds a segment that opens its course agent', (
    t,
  ) async {
    screen.set({'screen': '课程', 'course_id': 'OS', 'course': '操作系统'});
    await pump(t);
    expect(find.text('操作系统'), findsOneWidget);
    expect(find.byTooltip('打开「操作系统」的课程助手'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('shell-assistant-course')));
    await settle(t);
    expect(prefs.assistantDocked, isTrue);
    expect(assistant.course, (id: 'OS', title: '操作系统'));
    expect(t.takeException(), isNull);
  });

  testWidgets('while the bot works the capsule says so instead', (t) async {
    screen.set({'screen': '课程', 'course_id': 'OS', 'course': '操作系统'});
    assistant.messages = [
      ChatMessage.user('第 6 讲讲了什么？'),
      ChatMessage.assistant()..streaming = true,
    ];
    await pump(t);
    // The status sweeps while the bot works; let a few frames run.
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('小 C 在想'), findsOneWidget);
    expect(find.byKey(const ValueKey('shell-assistant-course')), findsNothing);
    assistant.messages = [];
    assistant.notifyListeners();
    await settle(t);
    expect(find.text('小 C 在想'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
