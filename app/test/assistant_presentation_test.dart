import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/features/assistant/assistant_controller.dart';
import 'package:coursive/features/assistant/assistant_presentation.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SessionsApi extends Api {
  _SessionsApi() : super('http://localhost', 'synthetic');

  int reads = 0;

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    expect(path, '/agent/sessions');
    reads++;
    return const [];
  }
}

class _PresentationApp extends AppState {
  _PresentationApp() : super(DaemonService());

  @override
  final _SessionsApi api = _SessionsApi();
}

void main() {
  testWidgets(
    'course assistant uses the root on narrow screens and docks at 840',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await UiPrefs.load();
      prefs.update((p) => p.assistantDocked = false);
      final app = _PresentationApp();
      final screen = ScreenContext();
      final players = PlayerHub();
      final assistant = AssistantController(app, screen, players);
      final root = GlobalKey<NavigatorState>();
      final tab = GlobalKey<NavigatorState>();
      addTearDown(() {
        assistant.dispose();
        app.dispose();
        screen.dispose();
        players.dispose();
        prefs.dispose();
      });
      t.view.physicalSize = const Size(839, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: assistant),
            ChangeNotifierProvider.value(value: prefs),
          ],
          child: MaterialApp(
            navigatorKey: root,
            builder: (_, child) => Provider<AssistantViewBuilder>.value(
              value: (placement) => Text(placement.name),
              child: child!,
            ),
            home: Navigator(
              key: tab,
              onGenerateRoute: (_) => MaterialPageRoute(
                builder: (context) => Scaffold(
                  body: Column(
                    children: [
                      TextButton(
                        onPressed: () =>
                            openCourseAssistant(context, 'OS', '操作系统'),
                        child: const Text('课程助手'),
                      ),
                      TextButton(
                        onPressed: () => openAssistantPanel(context),
                        child: const Text('打开助手'),
                      ),
                      if (context.watch<UiPrefs>().assistantDocked)
                        buildAssistantView(context, AssistantPlacement.docked),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await t.tap(find.text('课程助手'));
      await t.pumpAndSettle();
      final panel = find.text('fullscreen');
      expect(panel, findsOneWidget);
      expect(
        (ModalRoute.of(t.element(panel))! as MaterialPageRoute)
            .fullscreenDialog,
        isTrue,
      );
      expect(root.currentState!.canPop(), isTrue);
      expect(tab.currentState!.canPop(), isFalse);
      expect(prefs.assistantDocked, isFalse);
      expect(assistant.course, (id: 'OS', title: '操作系统'));
      root.currentState!.pop();
      await t.pumpAndSettle();

      t.view.physicalSize = const Size(840, 900);
      await t.pumpAndSettle();
      await t.tap(find.text('打开助手'));
      await t.pumpAndSettle();
      expect(find.text('docked'), findsOneWidget);
      expect(root.currentState!.canPop(), isFalse);
      expect(assistant.course, (id: 'OS', title: '操作系统'));
      expect(app.api.reads, 1);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
