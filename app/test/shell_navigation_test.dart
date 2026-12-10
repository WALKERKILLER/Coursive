import 'package:coursive/core/shell_navigation.dart';
import 'package:coursive/shell_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('primary navigation destination uses 首页 label and home icons', () {
    final home = shellDestinations.first;
    expect(home.label, '首页');
    expect(home.screen, '首页');
    expect(home.icon, Icons.home_outlined);
    expect(home.selected, Icons.home_rounded);
  });

  testWidgets('a disposed shell cannot navigate a replacement tab', (t) async {
    final first = GlobalKey<NavigatorState>();
    final next = GlobalKey<NavigatorState>();
    var selected = 0;
    final detachFirst = ShellNav.attach([first], (_) {}, () => 0);
    // The old tab has no Navigator yet. Its push is scheduled for the next frame.
    ShellNav.push(0, const Text('old page'));
    final detachNext = ShellNav.attach([next], (_) => selected++, () => 0);
    addTearDown(detachNext);
    detachFirst();
    await t.pumpWidget(MaterialApp(navigatorKey: next, home: const Text('home')));
    await t.pumpAndSettle();
    expect(find.text('old page'), findsNothing);
    ShellNav.push(0, const Material(child: Text('new page')));
    await t.pumpAndSettle();
    expect(find.text('new page'), findsOneWidget);
    expect(selected, 1);
    ShellNav.pop(0);
    await t.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    detachNext();
    ShellNav.goTo(0);
    expect(selected, 1);
  });
}
