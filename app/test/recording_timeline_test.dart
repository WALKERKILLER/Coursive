import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/core/models.dart';
import 'package:coursive/features/player/lecture_player.dart';
import 'package:coursive/features/player/seek_bar.dart';
import 'package:coursive/features/schedule/schedule_store.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'poster and active timeline seek only on release and repaint moved bookmarks',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final player = LecturePlayer(
        api: Api('http://127.0.0.1:9', 'fixture'),
        lectureId: '',
        prefs: await UiPrefs.load(),
        createDecoder: () => throw StateError('unexpected decoder'),
      )..duration = const Duration(seconds: 10);
      final app = AppState(DaemonService());
      final schedule = ScheduleStore(app);
      Future<void> showTrack(bool active) => t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChangeNotifierProvider.value(
              value: schedule,
              child: SizedBox(
                width: 400,
                child: active
                    ? RecordingSeekBar.active(player)
                    : RecordingSeekBar(
                        positionMs: 2000,
                        durationMs: 10000,
                        onSeek: player.seekTo,
                      ),
              ),
            ),
          ),
        ),
      );
      final bar = find.byType(RecordingSeekBar);
      for (final active in [false, true]) {
        player.seekTo(2000);
        await showTrack(active);
        final start = t.getTopLeft(bar) + const Offset(40, 16);
        final drag = await t.startGesture(start);
        await drag.moveBy(const Offset(120, 0));
        await drag.moveBy(const Offset(100, 0));
        await drag.cancel();
        await t.pump();
        expect(player.positionMs, 2000);
        await t.tapAt(start + const Offset(160, 0));
        await t.pump();
        expect(player.positionMs, 5000);
        final next = await t.startGesture(start);
        await next.moveBy(const Offset(120, 0));
        await next.moveBy(const Offset(140, 0));
        await next.up();
        await t.pump();
        expect(player.positionMs, 7500);
      }

      final paintedTrack = find.descendant(
        of: bar,
        matching: find.byType(CustomPaint),
      );
      player.bookmarks = [
        Bookmark({'id': 1, 't_ms': 1200}),
      ];
      await showTrack(true);
      final before = t.widget<CustomPaint>(paintedTrack).painter!;
      player.bookmarks[0] = Bookmark({'id': 1, 't_ms': 6200});
      await showTrack(true);
      final after = t.widget<CustomPaint>(paintedTrack).painter!;
      expect(after.shouldRepaint(before), isTrue);
      await t.pumpWidget(const SizedBox());
      schedule.dispose();
      app.dispose();
      await player.close();
    },
  );
}
