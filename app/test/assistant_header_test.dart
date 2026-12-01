import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coursive/features/assistant/assistant_panel.dart';

Widget _host(Widget child, {double width = 360, double textScale = 1}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: Size(width, 780), textScaler: TextScaler.linear(textScale)),
        child: Scaffold(body: Center(child: child)),
      ),
    );

void main() {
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
    expect(find.text('删除文件在两种模式下都会先问你'), findsOneWidget);
    await tester.tap(find.text('询问'));
    await tester.pumpAndSettle();
    expect(mode, 'ask');
    expect(find.text('询问'), findsOneWidget);
    expect(find.byIcon(Icons.front_hand_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
