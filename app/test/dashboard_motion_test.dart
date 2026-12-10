import 'package:coursive/features/home/dashboard_grid.dart';
import 'package:coursive/features/home/home_layout.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:coursive/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _a = HomeModule.canvases, _b = HomeModule.downloads;

var _mounts = 0;

class _Module extends StatefulWidget {
  const _Module(this.label);
  final String label;
  @override
  State<_Module> createState() => _ModuleState();
}

class _ModuleState extends State<_Module> {
  @override
  void initState() {
    super.initState();
    _mounts++;
  }

  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: Colors.blueGrey, child: Text(widget.label));
}

Widget _grid(List<HomeTile> tiles, {bool reduce = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(size: const Size(800, 900), disableAnimations: reduce),
    child: Scaffold(
      body: SizedBox(
        width: 800,
        child: DashboardGrid(
          tiles: tiles,
          editing: false,
          onChanged: (_) {},
          onEdit: () {},
          builder: (context, t) =>
              _Module('${t.module.name} ${t.size.w}x${t.size.h}'),
        ),
      ),
    ),
  ),
);

double _top(WidgetTester t) =>
    t.getTopLeft(find.textContaining(_b.name).last).dy;

void main() {
  const before = [HomeTile(_a, TileSize(2, 1)), HomeTile(_b, TileSize(2, 1))];
  const after = [HomeTile(_a, TileSize(4, 1)), HomeTile(_b, TileSize(2, 1))];

  testWidgets('a neighbour glides to its new row on a spring', (t) async {
    await t.pumpWidget(_grid(before));
    final start = _top(t);
    await t.pumpWidget(_grid(after));
    final path = <double>[];
    for (var i = 0; i < 60; i++) {
      await t.pump(const Duration(milliseconds: 16));
      path.add(_top(t));
    }
    final end = path.last;
    expect(end, greaterThan(start));
    // Many distinct steps, none of them a jump across most of the way.
    expect(path.toSet().length, greaterThan(10));
    var prev = start;
    for (final y in path) {
      expect((y - prev).abs(), lessThan((end - start) * 0.35));
      prev = y;
    }
    await t.pumpAndSettle();
    expect(_top(t), end);
  });

  testWidgets('a resized module keeps its state and data', (t) async {
    await t.pumpWidget(_grid(before));
    _mounts = 0;
    await t.pumpWidget(_grid(after));
    await t.pumpAndSettle();
    expect(find.text('${_a.name} 2x1'), findsNothing);
    expect(find.text('${_a.name} 4x1'), findsOneWidget);
    expect(_mounts, 0);
  });

  testWidgets('reduced motion places tiles at once', (t) async {
    await t.pumpWidget(_grid(before, reduce: true));
    await t.pumpWidget(_grid(after, reduce: true));
    final y = _top(t);
    await t.pumpAndSettle();
    expect(_top(t), y);
    expect(find.text('${_a.name} 2x1'), findsNothing);
  });

  test(
    'saving the home layout keeps the theme, so nothing re-animates',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await UiPrefs.load();
      final theme = themeFor(prefs, Brightness.light, null);
      saveHomeTiles(prefs, after);
      expect(identical(themeFor(prefs, Brightness.light, null), theme), isTrue);
      prefs.update((p) => p.seed = const Color(0xFF4F7A3A));
      expect(
        identical(themeFor(prefs, Brightness.light, null), theme),
        isFalse,
      );
      prefs.dispose();
    },
  );
}
