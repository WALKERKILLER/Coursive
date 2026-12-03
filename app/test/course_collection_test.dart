import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coursive/core/models.dart';
import 'package:coursive/features/courses/course_collection.dart';
import 'package:coursive/features/materials/materials_page.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:coursive/widgets/course_visuals.dart';

import 'support/shell_fixture.dart' show pump;

Course _course(
  String id,
  String title, {
  String term = '20251',
  bool pinned = false,
  double progress = 0,
  String learnt = '',
}) => Course({
  'id': id,
  'title': title,
  'term': term,
  'pinned': pinned,
  'progress': progress,
  'last_learn_at': learnt,
});

/// Lets animations finish, and fails if anything keeps animating.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  expect(
    t.binding.hasScheduledFrame,
    isFalse,
    reason: 'something keeps animating',
  );
}

void main() {
  test('courses sort by the chosen key, pinned first, reversed, or in the user order', () async {
    SharedPreferences.setMockInitialValues({});
    final p = await UiPrefs.load();
    final courses = [
      _course('a', 'Algebra', progress: 0.2, learnt: '2026-03-01'),
      _course(
        'b',
        'Biology',
        progress: 0.9,
        learnt: '2026-05-01',
        pinned: true,
      ),
      _course('c', 'Chemistry', progress: 0.5, learnt: '2026-04-01'),
    ];
    List<String> ids() => sortCourses(courses, p).map((c) => c.id).toList();
    expect(ids(), ['b', 'c', 'a']);
    p.courseSort = 'name';
    expect(ids(), ['b', 'a', 'c']);
    p.coursePinnedFirst = false;
    expect(ids(), ['a', 'b', 'c']);
    p.courseReverse = true;
    expect(ids(), ['c', 'b', 'a']);
    p.courseSort = 'progress';
    expect(ids(), ['a', 'c', 'b']);
    // The user's order ignores reversing; courses it lacks follow by recency.
    p.courseSort = 'custom';
    p.courseOrder = ['c', 'a'];
    expect(ids(), ['c', 'a', 'b']);
  });

  testWidgets(
    'course art squeezed to no height paints nothing rather than hanging',
    (t) async {
      for (final layout in [0, 1, 2, 3, 4]) {
        await t.pumpWidget(
          MaterialApp(
            home: SizedBox(
              width: 200,
              height: 0,
              child: CourseArt(course: _course('a', 'Algebra'), layout: layout),
            ),
          ),
        );
      }
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('every view and size lays out on wide and narrow windows', (
    t,
  ) async {
    await pump(t, const MaterialsPage());
    final prefs = t.element(find.byType(MaterialsPage)).read<UiPrefs>();
    for (final width in [1200.0, 400.0]) {
      t.view.physicalSize = Size(width, 900);
      for (final (view, size) in [
        ('cards', 0),
        ('cards', 1),
        ('cards', 2),
        ('list', 1),
      ]) {
        prefs.update((p) {
          p.courseView = view;
          p.courseSize = size;
        });
        await _settle(t);
        expect(t.takeException(), isNull, reason: '$view $size at $width');
        expect(find.text('Current Pack'), findsOneWidget);
      }
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('without grouping the order follows the sort and its direction', (
    t,
  ) async {
    await pump(t, const MaterialsPage());
    final prefs = t.element(find.byType(MaterialsPage)).read<UiPrefs>();
    prefs.update((p) {
      p.courseGroup = false;
      p.courseSort = 'name';
    });
    await _settle(t);
    double y(String title) => t.getTopLeft(find.text(title)).dy;
    double x(String title) => t.getTopLeft(find.text(title)).dx;
    bool before(String a, String b) =>
        y(a) < y(b) || (y(a) == y(b) && x(a) < x(b));
    expect(before('Current Pack', 'History Pack'), isTrue);
    prefs.update((p) => p.courseReverse = true);
    await _settle(t);
    expect(before('History Pack', 'Current Pack'), isTrue);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a course dragged onto another takes its place in a custom order',
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    (t) async {
      await pump(t, const MaterialsPage());
      final prefs = t.element(find.byType(MaterialsPage)).read<UiPrefs>();
      prefs.update((p) {
        p.courseGroup = false;
        p.courseSort = 'name';
      });
      await _settle(t);
      final from = t.getCenter(find.text('History Pack'));
      final to = t.getCenter(find.text('Current Pack'));
      final g = await t.startGesture(from, kind: PointerDeviceKind.mouse);
      for (var i = 1; i <= 10; i++) {
        await g.moveTo(Offset.lerp(from, to, i / 10)!);
        await t.pump(const Duration(milliseconds: 50));
      }
      await g.up();
      await _settle(t);
      expect(prefs.courseSort, 'custom');
      expect(prefs.courseOrder!.take(2), ['old', 'new']);
      await t.pumpWidget(const SizedBox());
    },
  );
}
