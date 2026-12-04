import 'package:coursive/core/api.dart';
import 'package:coursive/core/models.dart';
import 'package:coursive/features/player/lecture_player.dart';
import 'package:coursive/features/player/recording_navigation.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('chapter and caption navigation seek the same idle recording', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final player =
        LecturePlayer(
            api: Api('http://127.0.0.1:9', 'fixture'),
            lectureId: '',
            prefs: await UiPrefs.load(),
            createDecoder: () => throw StateError('unexpected decoder'),
          )
          ..chapters = [
            Chapter({'start_ms': 8000, 'title': 'Chapter two'}),
          ]
          ..segments = [
            Segment({'start_ms': 12150, 'text': 'Spoken words'}),
          ];
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return Scaffold(
              body: TextButton(
                onPressed: () => navigateRecording(context, player),
                child: const Text('Navigate'),
              ),
            );
          },
        ),
      ),
    );
    await t.tap(find.text('Navigate'));
    await t.pumpAndSettle();
    await t.tap(find.text('Chapter two'));
    await t.pumpAndSettle();
    expect(player.positionMs, 8000);
    await t.tap(find.text('Navigate'));
    await t.pumpAndSettle();
    await t.tap(find.text(l10n.studyShelfTranscript));
    await t.pumpAndSettle();
    await t.tap(find.text('Spoken words'));
    await t.pumpAndSettle();
    expect(player.positionMs, 12150);
    expect(find.text('Navigate'), findsOneWidget);
    await player.close();
  });
}
