import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:coursive/core/reference_navigation.dart';
import 'package:coursive/features/player/playback_focus.dart';
import 'package:coursive/features/player/player_view.dart';
import 'package:coursive/features/player/recording_page_builder.dart';
import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:coursive/reference_routes.dart';

import 'support/desk_capture.dart';
import 'support/study_canvas.dart' show FixtureApi, FixturePlayer, open;

typedef _Request = ({String lectureId, int? startMs, int ticket});

Widget _recordings(Widget app, List<_Request> opened) => MultiProvider(
  providers: [
    Provider<OpenReference>.value(value: routeReference),
    Provider<RecordingPageBuilder>.value(
      value: ({required lectureId, int? startMs, required playbackTicket}) {
        opened.add((
          lectureId: lectureId,
          startMs: startMs,
          ticket: playbackTicket,
        ));
        return const Scaffold(body: BackButton());
      },
    ),
  ],
  child: app,
);

StudyDocument _handout() => StudyDocument()
  ..cards.clear()
  ..cards.add(
    StudyCard(
      id: 'source',
      type: 'text',
      layer: 'main',
      rect: const Rect.fromLTWH(100, 120, 500, 300),
      title: '引用',
      source: 'study-assets/fixture/source.md',
      text:
          '[从头](coursive://lecture/next?t=0)\n\n'
          '[精确定位](coursive://lecture/next?t=8&start_ms=8317)',
    ),
  );

class _PausingPlayer extends FixturePlayer {
  final pauses = <Completer<void>>[];

  @override
  Future<void> pause() {
    final hold = Completer<void>();
    pauses.add(hold);
    return hold.future;
  }
}

void main() {
  testWidgets(
    'an online lecture card opens the recording before any offline download',
    (t) async {
      final doc = _handout()
        ..cards.add(
          StudyCard(
            id: 'remote',
            type: 'video',
            layer: 'main',
            documentId: 'next',
            generation: 'desk-lecture',
            title: 'Seminar recording',
            rect: const Rect.fromLTWH(680, 120, 640, 400),
          ),
        );
      final api = FixtureApi(doc.json())
        ..responses['/api/lectures/next'] = {
          'lecture': {
            'id': 'next',
            'course_id': 'course',
            'title': 'Seminar recording',
            'has_playback': true,
          },
          'assets': <dynamic>[],
        };
      final requests = <_Request>[], boundary = GlobalKey();
      await loadDeskCaptureFonts(t);
      await open(
        t,
        api,
        capture: boundary,
        wrap: (app) => _recordings(app, requests),
      );
      await t.pumpAndSettle();
      expect(find.text('下载离线缓存'), findsOneWidget);
      expect(requests, isEmpty);
      await captureDeskWidget(t, boundary, 'COURSIVE_RECORDING_CAPTURE');
      await t.tap(find.text('打开课次录播'));
      await t.pumpAndSettle();
      expect(requests.single.lectureId, 'next');
    },
  );

  testWidgets(
    'opening a complete recording preserves resume and cited offsets',
    (t) async {
      final doc = _handout()
        ..cards.add(
          StudyCard(
            id: 'recording',
            type: 'video',
            layer: 'main',
            rect: const Rect.fromLTWH(700, 120, 500, 320),
            title: '完整录像',
            sourceLectureId: 'archive',
            originalPath: 'class/archive.mp4',
          ),
        );
      final api = FixtureApi(doc.json())
        ..responses['/api/lectures/next'] = {'lecture': {'id': 'next', 'has_playback': true}}
        ..responses['/api/lectures/archive'] = {
          'assets': [
            {'kind': 'video', 'path': 'class/archive.mp4'},
          ],
          'playback': {'position_ms': 5000},
        };
      final opened = <_Request>[];
      final canvas = await open(
        t,
        api,
        wrap: (app) => _recordings(app, opened),
      );
      final before = canvas.currentState!.document!.camera;
      expect(
        t
            .widget<EmbeddedVideoPreview>(find.byType(EmbeddedVideoPreview))
            .positionMs,
        5000,
      );
      expect(opened, isEmpty);
      for (final (button, lecture, ms) in [
        (find.text('从头'), 'next', 0),
        (find.text('精确定位'), 'next', 8317),
      ]) {
        await t.tap(button);
        await t.pumpAndSettle();
        final request = opened.removeLast();
        expect((request.lectureId, request.startMs), (lecture, ms));
        expect(PlaybackFocus.instance.current(request.ticket), isTrue);
        expect(opened, isEmpty);
        await t.pageBack();
        await t.pumpAndSettle();
        expect(canvas.currentState!.document!.camera, before);
      }
    },
  );

  testWidgets(
    'a newer request, covering route or unmount cancels pending playback',
    (t) async {
      final player = _PausingPlayer();
      final opened = <_Request>[];
      await open(
        t,
        FixtureApi(_handout().json())..responses['/api/lectures/next'] = {'lecture': {'id': 'next', 'has_playback': true}},
        player: player,
        wrap: (app) => _recordings(app, opened),
      );
      await t.tap(find.text('从头'));
      await t.pump();
      await t.tap(find.text('精确定位'));
      await t.pump();
      expect(player.pauses, hasLength(2));
      player.pauses[0].complete();
      await t.pump();
      expect(opened, isEmpty);
      player.pauses[1].complete();
      await t.pumpAndSettle();
      expect(opened.single.startMs, 8317);
      await t.pageBack();
      await t.pumpAndSettle();
      opened.clear();

      await t.tap(find.text('从头'));
      await t.pump();
      final navigator = Navigator.of(t.element(find.byType(StudyCanvas)));
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: BackButton()),
          ),
        ),
      );
      await t.pumpAndSettle();
      player.pauses[2].complete();
      await t.pumpAndSettle();
      expect(opened, isEmpty);
      await t.pageBack();
      await t.pumpAndSettle();

      await t.tap(find.text('从头'));
      await t.pump();
      await t.pumpWidget(const SizedBox.shrink());
      player.pauses[3].complete();
      await t.pump();
      expect(opened, isEmpty);
      expect(t.takeException(), isNull);
    },
  );
}
