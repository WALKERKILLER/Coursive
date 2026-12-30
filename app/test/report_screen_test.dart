import 'package:coursive/core/app_state.dart';
import 'package:coursive/widgets/report_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

const _tab = {'screen': '资料'};
const _course = {'screen': '课程', 'course_id': 'OS', 'course': '操作系统'};
const _player = {
  'screen': '播放',
  'course_id': 'OS',
  'course': '操作系统',
  'lecture_id': 'L6',
};

Widget _page(Map<String, String> value) =>
    ReportScreen(value: value, child: const SizedBox.expand());

void main() {
  late ScreenContext screen;
  final root = GlobalKey<NavigatorState>();
  final tab = GlobalKey<NavigatorState>();

  setUp(() => screen = ScreenContext());
  tearDown(() => screen.dispose());

  Future<void> pump(WidgetTester t) async {
    await t.pumpWidget(
      ChangeNotifierProvider.value(
        value: screen,
        child: MaterialApp(
          navigatorKey: root,
          home: Navigator(
            key: tab,
            onGenerateRoute: (_) =>
                MaterialPageRoute(builder: (_) => _page(_tab)),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('leaving a course page hands the screen back to the tab', (
    t,
  ) async {
    await pump(t);
    expect(screen.value, _tab);
    tab.currentState!.push(MaterialPageRoute<void>(builder: (_) => _page(_course)));
    await t.pumpAndSettle();
    expect(screen.value, _course);
    tab.currentState!.pop();
    await t.pumpAndSettle();
    expect(screen.value, _tab);
  });

  testWidgets('closing a root-navigator page restores the one beneath', (
    t,
  ) async {
    await pump(t);
    tab.currentState!.push(MaterialPageRoute<void>(builder: (_) => _page(_course)));
    await t.pumpAndSettle();
    root.currentState!.push(MaterialPageRoute<void>(builder: (_) => _page(_player)));
    await t.pumpAndSettle();
    expect(screen.value, _player);
    root.currentState!.pop();
    await t.pumpAndSettle();
    expect(screen.value, _course);
  });
}
