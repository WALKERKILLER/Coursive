import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show debugOnProfilePaint;
import 'package:flutter_test/flutter_test.dart';

import 'support/study_canvas.dart' as fixture;
import 'support/study_ink.dart' show sheet;

Future<Set<RenderObject>> _paintFrame(WidgetTester t) async {
  final painted = <RenderObject>{};
  final previous = debugOnProfilePaint;
  try {
    debugOnProfilePaint = painted.add;
    await t.pump();
  } finally {
    debugOnProfilePaint = previous;
  }
  expect(painted, isNotEmpty);
  return painted;
}

void main() {
  testWidgets('zoom updates its label without repainting the workspace', (
    t,
  ) async {
    final key = await fixture.open(t, fixture.FixtureApi(sheet().json()));
    final workspace = t.renderObject(find.byKey(key));
    final tools = t.renderObject(find.byKey(const ValueKey('study-top-tools')));
    final center = t.getCenter(find.byKey(const ValueKey('study-input')));
    final a = await t.startGesture(center);
    final b = await t.startGesture(center + const Offset(200, 0));
    await t.pump();
    await b.moveBy(const Offset(20, 0));
    final painted = await _paintFrame(t);
    expect(find.text('110%'), findsOneWidget);
    expect(painted, isNot(contains(tools)));
    expect(painted, isNot(contains(workspace)));
    await b.up();
    await a.up();
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('放大'));
    await t.pumpAndSettle();
    expect(key.currentState!.document!.zoom, closeTo(1.32, .001));
    await fixture.close(t);
  });

  testWidgets('a further stroke commits without repainting the workspace', (
    t,
  ) async {
    final key = await fixture.open(t, fixture.FixtureApi(sheet().json()));
    final surface = t.getCenter(find.byKey(const ValueKey('study-input')));
    await t.tap(find.byKey(const ValueKey('study-tool-pen')));
    await t.pumpAndSettle();
    final workspace = t.renderObject(find.byKey(key));
    for (var i = 0; i < 2; i++) {
      final pen = await t.startGesture(
        surface + Offset(0, 20.0 * i),
        kind: PointerDeviceKind.stylus,
      );
      await pen.moveBy(const Offset(28, 4));
      await t.pump();
      await pen.up();
      final painted = await _paintFrame(t);
      expect(key.currentState!.document!.strokes, hasLength(i + 1));
      if (i > 0) expect(painted, isNot(contains(workspace)));
      await t.pumpAndSettle();
    }
    await fixture.close(t);
  });
}
