import 'package:coursive/core/models.dart';
import 'package:coursive/core/reference_navigation.dart';
import 'package:coursive/core/study_reference.dart';
import 'package:coursive/features/courseware/courseware.dart';
import 'package:coursive/features/library/markdown_focus_reader.dart';
import 'package:coursive/features/player/lecture_player.dart';
import 'package:coursive/features/player/side_panel.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'support/shell_fixture.dart' as shell;

void main() {
  testWidgets(
    'classic player shares the note reader and keeps timestamp editing and courseware',
    (t) async {
      late LecturePlayer player;
      CoursiveRef? opened;
      final (api, _) = await shell.pump(
        t,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => Provider<OpenReference>.value(
                  value: (_, ref, {lectureId = '', onSeek, onPlay}) =>
                      opened = ref,
                  child: Scaffold(
                    body: SizedBox(
                      width: 380,
                      child: PlayerSidePanel(ctl: player),
                    ),
                  ),
                ),
              ),
            ),
            child: const Text('Open player notes'),
          ),
        ),
      );
      final note = Note({
        'id': 'optics',
        'title': 'Optics notes',
        'body': '## Lenses\n\nFocal length and magnification.',
        'lecture_id': 'lecture',
        'path': 'notes/optics.md',
      });
      api.responses['/api/notes/optics'] = note.j;
      player =
          LecturePlayer(
              api: api,
              lectureId: 'lecture',
              prefs: t.element(find.text('Open player notes')).read<UiPrefs>(),
            )
            ..notes = [note]
            ..courseware = [
              CoursewareFile({'name': 'Lens handout.pdf', 'path': 'lens.pdf'}),
            ];
      player.position.value = const Duration(seconds: 42);
      player.panelTab.value = 'notes';
      await t.tap(find.text('Open player notes'));
      await t.pumpAndSettle();
      await t.tap(find.text(note.title));
      await t.pumpAndSettle();
      expect(find.byType(MarkdownFocusReader), findsOneWidget);
      await t.tap(find.byTooltip('在阅读器中打开'));
      expect((opened as NoteRef).noteId, note.id);
      await t.tap(find.byIcon(Icons.edit_outlined));
      await t.pumpAndSettle();
      await t.tap(find.text('插入时间'));
      await t.pump();
      expect(
        t.widget<TextField>(find.byKey(const ValueKey('e'))).controller!.text,
        contains('[00:42]'),
      );
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(find.byType(MarkdownFocusReader), findsOneWidget);
      player.panelTab.value = 'materials';
      await t.pumpAndSettle();
      expect(find.byType(CoursewareList), findsOneWidget);
      expect(find.text('Lens handout.pdf'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      player.dispose();
    },
  );
}
