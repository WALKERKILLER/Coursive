import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/features/assistant/assistant_controller.dart';
import 'package:coursive/features/assistant/assistant_panel.dart';
import 'package:coursive/features/assistant/assistant_presentation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'support/assistant_models.dart';

/// The bot's thread and one 大学物理 course agent.
class _Api extends Api {
  _Api() : super('http://127.0.0.1', 'synthetic');

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async =>
      switch (path) {
        '/agent/sessions' => [
          {
            'id': 'phy-1',
            'kind': 'course',
            'course_id': 'PHY',
            'course': '大学物理',
            'title': '牛顿定律',
          },
        ],
        '/agent/sessions/bot-1' => {'kind': 'bot', 'messages': <dynamic>[]},
        '/agent/sessions/phy-1' => {
          'kind': 'course',
          'course_id': 'PHY',
          'course': '大学物理',
          'messages': <dynamic>[],
        },
        _ => const {},
      };
}

class _App extends FakeApp {
  _App() : super(FakeApi()) {
    agent = {'state': 'starting'};
  }

  @override
  Api get api => _api;
  final _api = _Api();
}

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late _App app;
  late ScreenContext screen;
  late PlayerHub players;
  late AssistantController a;

  setUp(() {
    app = _App();
    screen = ScreenContext();
    players = PlayerHub();
    a = AssistantController(app, screen, players)
      ..bot = {'session_id': 'bot-1'};
  });

  tearDown(() {
    a.dispose();
    app.dispose();
    screen.dispose();
    players.dispose();
  });

  test('the bot takes back the panel and remembers the course left', () async {
    await a.openCourseAgent('PHY', '大学物理');
    expect((a.view, a.sessionId, a.course?.id), ('sessions', 'phy-1', 'PHY'));
    await a.showBot();
    expect((a.view, a.sessionId, a.course), ('bot', 'bot-1', null));
    expect(a.recentCourse, (id: 'PHY', title: '大学物理'));
  });

  test('an idle course agent follows the course on screen', () async {
    await a.openCourseAgent('PHY', '大学物理');
    screen.set({'screen': '课程', 'course_id': 'OS', 'course': '操作系统'});
    await _settle();
    expect(a.course, (id: 'OS', title: '操作系统'));
    expect(a.sessionId, isNull);
    // The bot's own thread stays put.
    await a.showBot();
    screen.set({'screen': '课程', 'course_id': 'PHY', 'course': '大学物理'});
    await _settle();
    expect((a.view, a.sessionId), ('bot', 'bot-1'));
  });

  testWidgets('the header names one course and switches back to the bot', (
    t,
  ) async {
    await t.runAsync(() => a.openCourseAgent('PHY', '大学物理'));
    screen.set({'screen': '课程', 'course_id': 'OS', 'course': '操作系统'});
    await t.runAsync(_settle);
    await t.pumpWidget(
      MaterialApp(
        home: MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: screen),
            ChangeNotifierProvider.value(value: a),
          ],
          child: const Scaffold(
            body: SizedBox(
              width: 380,
              child: AssistantPanel(AssistantPlacement.docked),
            ),
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 600));
    final scope = find.byKey(const ValueKey('assistant-scope'));
    // The history drawer stays mounted off screen; only what shows counts.
    expect(find.text('操作系统').hitTestable(), findsOneWidget);
    expect(find.text('大学物理').hitTestable(), findsNothing);
    expect(find.text('课程助手'), findsOneWidget);

    await t.tap(find.descendant(of: scope, matching: find.text('小 C')));
    await t.runAsync(_settle);
    await t.pump(const Duration(milliseconds: 600));
    expect((a.view, a.sessionId), ('bot', 'bot-1'));
    // The course on screen stays one tap away.
    expect(
      find.descendant(of: scope, matching: find.text('操作系统')),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });
}
