import 'dart:async';

import 'package:coursive/features/player/playback_focus.dart';
import 'package:coursive/features/player/player_view.dart';
import 'package:coursive/features/study_canvas/canvas_page.dart';
import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'support/shell_fixture.dart';

Widget launcher(String id) => Builder(
  builder: (context) => TextButton(
    child: const Text('Open canvas'),
    onPressed: () => Navigator.push(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => CanvasPage(id: id, title: 'Test notebook'),
      ),
    ),
  ),
);

void main() {
  for (final id in ['nb:example', 'lec:example']) {
    testWidgets('$id can go back while loading or after a failed load', (
      t,
    ) async {
      final (api, _) = await pump(t, launcher(id));
      final path = id.startsWith('nb:')
          ? '/api/notebooks/example/canvas'
          : '/api/lectures/example';
      final response = Completer<Map>();
      api.responses[path] = response.future;
      await t.tap(find.text('Open canvas'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(BackButton), findsOneWidget);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(find.byType(CanvasPage), findsNothing);
      response.completeError(StateError('test read failed'));
      await t.pump();

      final failure = Completer<Map>();
      api.responses[path] = failure.future;
      await t.tap(find.text('Open canvas'));
      await t.pump();
      failure.completeError(StateError('test read failed'));
      await t.pumpAndSettle();
      expect(find.textContaining('test read failed'), findsOneWidget);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(find.text('Open canvas'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  for (final canvasFirst in [false, true]) {
    testWidgets(
      'lecture preference opens the requested view and flushes edits ($canvasFirst)',
      (t) async {
        final (api, _) = await pump(t, launcher('lec:example'));
        t
            .element(find.text('Open canvas'))
            .read<UiPrefs>()
            .update((p) => p.lectureCanvas = canvasFirst);
        final response = Completer<Map>();
        api.responses['/api/lectures/example'] = response.future;
        api.responses['/api/lectures/example/media'] = {
          'streams': [
            {'label': 'Main', 'url': 'memory://recording'},
          ],
        };
        for (final path in [
          'slides',
          'timeline',
          'courseware',
          'transcript',
          'notes',
        ]) {
          api.responses['/api/lectures/example/$path'] = [];
        }
        await t.tap(find.text('Open canvas'));
        await t.pump();
        // The other window keeps decoder ownership. The requested view still opens.
        PlaybackFocus.instance.request();
        response.complete({
          'lecture': {
            'id': 'example',
            'course_id': 'new',
            'title': 'Test recording',
          },
          'course': {'id': 'new', 'title': 'Current Pack'},
        });
        await t.pumpAndSettle();
        final canvas = t.state<StudyCanvasState>(find.byType(StudyCanvas));
        final focusedVideo = find.byWidgetPredicate(
          (w) => w is PlayerView && !w.embedded,
        );
        if (canvasFirst) {
          expect(find.byTooltip('画布菜单').hitTestable(), findsOneWidget);
          expect(focusedVideo.hitTestable(), findsNothing);
        } else {
          expect(focusedVideo.hitTestable(), findsOneWidget);
          await t.binding.handlePopRoute();
          await t.pumpAndSettle();
          expect(find.byTooltip('画布菜单').hitTestable(), findsOneWidget);
        }
        canvas.document!.cards.add(
          StudyCard(
            id: 'saved-on-leave',
            type: 'text',
            layer: 'main',
            title: 'Saved',
            rect: const Rect.fromLTWH(1, 1, 200, 100),
          ),
        );
        canvas.document!.changed();
        await t.tap(find.byTooltip('返回').first);
        await t.pumpAndSettle();
        expect(find.text('Open canvas'), findsOneWidget);
        expect(
          (api.doc['objects'] as List).any((c) => c['id'] == 'saved-on-leave'),
          isTrue,
        );
      },
    );
  }
}
