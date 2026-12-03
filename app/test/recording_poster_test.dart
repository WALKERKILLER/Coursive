import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/core/models.dart';
import 'package:coursive/features/player/lecture_player.dart';
import 'package:coursive/features/player/player_view.dart';
import 'package:coursive/features/schedule/schedule_store.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'paused recording shows local and remote slides at the seek position',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await UiPrefs.load();
      final api = Api('http://127.0.0.1:9', 'fixture');
      var decoders = 0;
      final player =
          LecturePlayer(
              api: api,
              lectureId: 'recording',
              prefs: prefs,
              createDecoder: () {
                decoders++;
                throw StateError('unexpected decoder');
              },
            )
            ..duration = const Duration(seconds: 20)
            ..slides = [
              Slide({
                'idx': 8,
                't_sec': 0,
                'remote_url': 'https://slides.invalid/first',
              }),
              Slide({'idx': 23, 't_sec': 7, 'path': 'slides/second.png'}),
            ];
      final app = AppState(DaemonService());
      final schedule = ScheduleStore(app);
      Future<void> show([String? poster]) => t.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: prefs),
            ChangeNotifierProvider.value(value: schedule),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: PlayerView(
                ctl: player,
                fullscreen: false,
                onFullscreen: () {},
                onBack: null,
                posterUrl: poster,
              ),
            ),
          ),
        ),
      );
      String imageUrl() {
        final image = t.widget<Image>(find.byType(Image)).image;
        return ((image is ResizeImage ? image.imageProvider : image)
                as NetworkImage)
            .url;
      }

      await show();
      expect(
        imageUrl(),
        api.uri('/api/lectures/recording/slides/8/image', {
          'token': 'fixture',
        }).toString(),
      );
      player.seekTo(7300);
      await t.pump();
      expect(imageUrl(), api.fileUrl('slides/second.png'));
      final poster = api.fileUrl('posters/recording.jpg');
      await show(poster);
      player.seekTo(0);
      await t.pump();
      expect(imageUrl(), poster);
      expect(decoders, 0);
      expect(player.playing, isFalse);
      await t.pumpWidget(const SizedBox());
      schedule.dispose();
      app.dispose();
      await player.close();
    },
  );
}
