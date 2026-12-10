import 'package:coursive/core/app_state.dart';
import 'package:coursive/features/assistant/assistant_controller.dart';
import 'package:coursive/features/assistant/assistant_presentation.dart';
import 'package:provider/provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coursive/features/assistant/assistant_panel.dart';

import 'support/assistant_models.dart';

Widget _host(Widget child, {double width = 360, double textScale = 1}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: Size(width, 780), textScaler: TextScaler.linear(textScale)),
        child: Scaffold(body: Center(child: child)),
      ),
    );

void main() {
  testWidgets('a single header opens history and starts a new chat on a phone', (tester) async {
    final app = FakeApp(FakeApi())..agent = {'state': 'starting'};
    final screen = ScreenContext();
    final player = PlayerHub();
    final assistant = AssistantController(app, screen, player);
    addTearDown(() {
      assistant.dispose();
      app.dispose();
      screen.dispose();
      player.dispose();
    });
    assistant.sessionId = 'current';
    assistant.sessions = [ChatSession({'id': 'current', 'title': 'Earlier session'})];
    await tester.pumpWidget(_host(ChangeNotifierProvider.value(
      value: assistant,
      child: const SizedBox(width: 320, child: AssistantPanel(AssistantPlacement.docked)),
    )));
    expect(find.byType(SegmentedButton<String>), findsNothing);
    expect(find.text(assistant.botName), findsOneWidget);
    await tester.tap(find.byTooltip('全部会话'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Earlier session').hitTestable(), findsOneWidget);
    expect(assistant.sessionId, 'current');
    await tester.tap(find.byTooltip('新会话'));
    await tester.pump();
    expect(assistant.sessionId, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the approval chip names the mode and switches it from its menu', (tester) async {
    var mode = 'auto';
    await tester.pumpWidget(_host(StatefulBuilder(
      builder: (context, setState) => ApprovalModeChip(mode: mode, onChanged: (m) => setState(() => mode = m)),
    )));
    expect(find.text('自动'), findsOneWidget);
    expect(find.bySemanticsLabel('操作模式：自动'), findsOneWidget);
    await tester.tap(find.text('自动'));
    await tester.pumpAndSettle();
    expect(find.text('改动先生成卡片，由你应用'), findsOneWidget);
    expect(find.text('永久删除、覆盖原件和批量修改都会先问你'), findsOneWidget);
    await tester.tap(find.text('询问'));
    await tester.pumpAndSettle();
    expect(mode, 'ask');
    expect(find.text('询问'), findsOneWidget);
    expect(find.byIcon(Icons.front_hand_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
