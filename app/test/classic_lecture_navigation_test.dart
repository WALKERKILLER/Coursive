import 'package:coursive/features/player/player_page.dart';
import 'package:coursive/features/player/side_panel.dart';
import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/shell_fixture.dart' as shell;

void main() {
  testWidgets(
    'a lecture switches from its canvas to the classic player and back',
    (t) async {
      const id = 'switch-fixture';
      final (api, _) = await shell.pump(
        t,
        Builder(
          builder: (context) {
            return TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const PlayerPage(lectureId: id, startInCanvas: true),
                ),
              ),
              child: const Text('Open fixture'),
            );
          },
        ),
      );
      api.responses['/api/lectures/$id'] = {
        'lecture': {'id': id, 'canvasId':'switch-board','spaceId':'switch-space', 'title': 'Switch fixture'},
      };
      api.responses['/api/lectures/$id/media'] = {
        'streams': [
          {'label': 'fixture', 'url': 'https://example.invalid/lecture'},
        ],
      };
      await t.tap(find.text('Open fixture'));
      await t.pumpAndSettle();
      expect(find.byType(StudyCanvas), findsOneWidget);
      await t.tap(find.byTooltip('页面与材料'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(ListTile, '视频'));
      await t.pumpAndSettle();
      await t.tap(find.text('切换到视频页'));
      await t.pumpAndSettle();
      expect(find.byType(StudyCanvas), findsNothing);
      expect(find.byType(PlayerSidePanel), findsOneWidget);
      await t.tap(find.byTooltip('切换到学习画布'));
      await t.pumpAndSettle();
      expect(find.byType(StudyCanvas), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );
}
