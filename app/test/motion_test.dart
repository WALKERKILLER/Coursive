import 'package:coursive/app.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:coursive/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Starting extends AppState {
  _Starting(super.daemon);
  @override
  bool get connected => false;
}

/// The product of every fade above [text]: what the eye sees of that page.
double _opacity(WidgetTester tester, String text) {
  var opacity = 1.0;
  tester.element(find.text(text, skipOffstage: false)).visitAncestorElements((
    a,
  ) {
    final w = a.widget;
    if (w is FadeTransition) opacity *= w.opacity.value;
    return true;
  });
  return opacity;
}

void main() {
  testWidgets('toggling reduced motion keeps the gate child mounted', (
    tester,
  ) async {
    final daemon = DaemonService();
    var reduce = false;
    late StateSetter set;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<DaemonService>.value(value: daemon),
          ChangeNotifierProvider<AppState>(create: (_) => _Starting(daemon)),
        ],
        child: MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              set = setState;
              return MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(disableAnimations: reduce),
                child: const RootGate(),
              );
            },
          ),
        ),
      ),
    );
    final before = tester.element(find.byKey(const ValueKey('starting')));
    for (final next in [true, false]) {
      set(() => reduce = next);
      await tester.pump();
      expect(
        tester.element(find.byKey(const ValueKey('starting'))),
        same(before),
      );
    }
  });

  testWidgets('desktop pages fade through without overlapping', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await UiPrefs.load();
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        theme: buildTheme(buildScheme(prefs, Brightness.light), prefs),
        home: const Text('first'),
      ),
    );
    nav.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Text('second')),
    );
    await tester.pump();
    for (var ms = 0; ms <= 400; ms += 20) {
      final first = _opacity(tester, 'first');
      final second = _opacity(tester, 'second');
      expect(first == 0 || second == 0, isTrue, reason: 'at $ms ms');
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
    expect(find.text('first'), findsNothing);
    expect(_opacity(tester, 'second'), 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
