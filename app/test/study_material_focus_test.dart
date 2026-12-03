import 'dart:async';
import 'dart:typed_data';

import 'package:coursive/core/models.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/features/study_canvas/study_live_card.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:coursive/widgets/md_reader.dart';
import 'study_canvas_ui_test.dart' as fixture;
import 'study_handwriting_test.dart' show close, sheet;

StudyCard sample(String type) => StudyCard(
  id: 'sample',
  type: type,
  title: 'Sample',
  layer: 'main',
  rect: const Rect.fromLTWH(200, 200, 600, 440),
);

class CaptionPlayer extends fixture.FixturePlayer {
  @override
  final segments = [
    Segment({
      'idx': 0,
      'start_ms': 100,
      'end_ms': 500,
      'text': 'Exact caption',
    }),
  ];
  @override
  int segmentAt(int ms) => ms < 100 ? -1 : 0;
}

class FrameApi extends fixture.FixtureApi {
  FrameApi(super.doc);
  final frame = Completer<Uint8List>();
  final cancelled = <String>[];
  final uploads = <List<int>>[];
  @override
  Future<dynamic> prepareCanvasMedia(String id, Map query) async {
    expect(query, {
      'object_id': 'sample',
      'from_ms': 320,
      'to_ms': 321,
      'frame': true,
      'transcribe': false,
    });
    return {'id': 'job'};
  }

  @override
  Future<dynamic> canvasMediaTask(String id, String task) async => {
    'state': 'done',
    'result': {'image_path': 'synthetic/frame.png'},
  };
  @override
  Future<Uint8List> studyImageBytes(String path) => frame.future;
  @override
  Future<dynamic> cancelCanvasMedia(String id, String task) async {
    cancelled.add(task);
  }

  @override
  Future<dynamic> importCanvasAsset(
    String id,
    String name,
    Stream<List<int>> bytes,
    int length,
  ) async {
    expect(name, 'frame-320.png');
    uploads.add(await bytes.expand((part) => part).toList());
    return {
      'objects': [
        {
          ...sample('image').json(),
          'id': 'still',
          'path': 'study-assets/still.png',
        },
      ],
    };
  }
}

class LegacyOfficeApi extends fixture.FixtureApi {
  LegacyOfficeApi(super.doc);
  var reads = 0;
  @override
  Future<Map> readCanvasOriginal(String id, String card) async {
    reads++;
    return {
      'source': 'study-assets/source.ppt',
      'body': '### First slide\n\nLegacy slide',
    };
  }
}

class ClipPlayer extends fixture.FixturePlayer {
  @override
  Duration get duration => const Duration(seconds: 12);
}

class ClipApi extends fixture.FixtureApi {
  ClipApi(super.doc);
  final requests = <Map>[];
  @override
  Future<dynamic> prepareCanvasMedia(String id, Map query) async {
    requests.add(query);
    return {'id': 'clip'};
  }

  @override
  Future<dynamic> canvasMediaTask(String id, String task) async => {
    'state': 'done', 'result': {'text': '[320–450 ms] test audio'},
  };
}

void main() {
  testWidgets('a silent recording opens normally and transcribes only the requested interval', (t) async {
    final api = ClipApi((sheet()..cards.add(sample('video')..sourceLectureId = 'fixture')).json());
    final canvas = (await fixture.open(t, api, player: ClipPlayer()..seekTo(320))).currentState!;
    await t.tap(find.byTooltip(l10n.studyOpenMaterial));
    await t.pumpAndSettle();
    expect(api.requests, isEmpty);
    await t.tap(find.byTooltip(l10n.studyTranscribeClip));
    await t.pumpAndSettle();
    expect(find.text('[320–450 ms] test audio'), findsOneWidget);
    expect(api.requests.single, {
      'object_id': 'sample', 'from_ms': 320, 'to_ms': 12000, 'frame': false, 'transcribe': true,
    });
    expect(canvas.document!.edit, 0);
    await t.tap(find.text(l10n.commonClose));
    await t.pumpAndSettle();
    await close(t);
  });
  testWidgets(
    'reading a legacy Office original hydrates only the display, including after undo',
    (t) async {
      final card = sample('markdown')
        ..generation = 'office-original'
        ..source = 'study-assets/source.ppt';
      final api = LegacyOfficeApi((sheet()..cards.add(card)).json());
      final state = (await fixture.open(t, api)).currentState!;
      final doc = state.document!;
      final before = doc.cards.single.json();
      expect(api.reads, 0);
      await t.tap(find.byTooltip(l10n.studyOpenMaterial));
      await t.pumpAndSettle();
      expect(api.reads, 1);
      expect(doc.cards.single.text, contains('Legacy slide'));
      expect(doc.cards.single.json(), before);
      expect(doc.cards.single.copy().json(), before);
      expect(doc.edit, 0);
      expect(find.byType(MarkdownReader), findsOneWidget);
      await t.tap(find.byTooltip(l10n.studyEditText));
      await t.pumpAndSettle();
      await t.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        '',
      );
      await t.tap(find.text(l10n.commonSave));
      await t.pumpAndSettle();
      expect(doc.cards.single.text, '');
      expect(doc.cards.single.generation, 'office-edited');
      doc.undo();
      await t.pumpAndSettle();
      expect(doc.cards.single.json(), before);
      await close(t);
    },
  );

  testWidgets(
    'a timestamp link still opens the recording after its canvas card was removed',
    (t) async {
      final api = fixture.FixtureApi(sheet().json());
      final state = (await fixture.open(
        t,
        api,
        openRecording: true,
        video: const Text('Recording'),
      )).currentState!;
      expect(find.widgetWithText(AppBar, l10n.assetVideo), findsOneWidget);
      expect(find.text('Recording'), findsOneWidget);
      expect(state.document!.cards, isEmpty);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(state.document!.cards, isEmpty);
      await close(t);
    },
  );

  testWidgets(
    'focused recording places the exact active caption and skips a gap',
    (t) async {
      final api = fixture.FixtureApi(
        (sheet()..cards.add(sample('video')..sourceLectureId = 'fixture')).json(),
      );
      final player = CaptionPlayer()..seekTo(800);
      final canvas = (await fixture.open(t, api, player: player)).currentState!;
      await t.tap(find.byTooltip(l10n.studyOpenMaterial));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip(l10n.studySaveCaption));
      await t.pumpAndSettle();
      expect(canvas.document!.cards, hasLength(1));
      player.seekTo(320);
      await t.tap(find.byTooltip(l10n.studySaveCaption));
      await t.pumpAndSettle();
      final note = canvas.document!.cards.last;
      expect(note.contentText, contains('Exact caption'));
      final anchor = note.sources.single;
      expect(
        [anchor.objectId, anchor.timeStartMs, anchor.timeEndMs],
        ['sample', 100, 500],
      );
      expect(find.byType(AppBar), findsNothing);
      await close(t);
    },
  );

  for (final cancel in [false, true]) {
    testWidgets(
      'extracts one frame from the requested instant; reader dismissed $cancel',
      (t) async {
        final api = FrameApi((sheet()..cards.add(sample('video')..sourceLectureId = 'fixture')).json());
        final canvas = (await fixture.open(
          t,
          api,
          player: CaptionPlayer()..seekTo(320),
        )).currentState!;
        await t.tap(find.byTooltip(l10n.studyOpenMaterial));
        await t.pumpAndSettle();
        await t.tap(find.byTooltip(l10n.studySaveRecordingFrame));
        await t.pump();
        if (cancel) {
          await t.tap(find.byType(BackButton));
          await t.pumpAndSettle();
        }
        api.frame.complete(Uint8List.fromList([1, 2, 3]));
        await t.pumpAndSettle();
        expect(api.cancelled, ['job']);
        expect(canvas.document!.cards.length, cancel ? 1 : 2);
        expect(
          api.uploads,
          cancel
              ? []
              : [
                  [1, 2, 3],
                ],
        );
        if (!cancel) {
          final card = canvas.document!.cards.last;
          expect(card.type, 'image');
          final source = card.sources.single;
          expect(
            [source.objectId, source.timeStartMs, source.timeEndMs],
            ['sample', 320, 321],
          );
        }
        await close(t);
      },
    );
  }

  testWidgets(
    'a plain note opens as Markdown, edits and returns to the same camera',
    (t) async {
      final card = sample('markdown')..text = '# Title\n\nOld passage';
      final key = await fixture.open(
        t,
        fixture.FixtureApi((sheet()..cards.add(card)).json()),
      );
      final doc = key.currentState!.document!;
      final camera = (doc.camera, doc.zoom);
      await t.tap(find.byTooltip(l10n.studyOpenMaterial));
      await t.pumpAndSettle();
      expect(find.byType(MarkdownReader), findsOneWidget);
      await t.tap(find.byTooltip(l10n.studyEditText));
      await t.pumpAndSettle();
      await t.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        '# Replacement',
      );
      await t.tap(find.text(l10n.commonSave));
      await t.pumpAndSettle();
      expect(doc.cards.single.text, '# Replacement');
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect((doc.camera, doc.zoom), camera);
      expect(doc.cards.single.generation, isEmpty);
      expect(doc.cards.single.type, 'markdown');
      await close(t);
    },
  );

  testWidgets(
    'focused exercise retains its answers, escaped table cells and code on edit',
    (t) async {
      final card = sample('practice')
        ..blocks = [
          StudyBlock(type: 'exercise', text: 'What?', answer: 'Expected'),
          StudyBlock(
            type: 'table',
            columns: ['A', 'B'],
            rows: [
              ['a\tb', 'line\nnext'],
            ],
          ),
          StudyBlock(type: 'code', language: 'go', text: 'func run() {}'),
        ]
        ..responses = {'0': 'Old answer'};
      final key = await fixture.open(
        t,
        fixture.FixtureApi((sheet()..cards.add(card)).json()),
      );
      final doc = key.currentState!.document!;
      await t.tap(find.byTooltip(l10n.studyOpenMaterial));
      await t.pumpAndSettle();
      expect(find.byType(DataTable, skipOffstage: false), findsOneWidget);
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        'Old answer',
      );
      await t.enterText(find.byType(TextField), 'New answer');
      await t.tap(find.byTooltip(l10n.commonEdit));
      await t.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await t.enterText(fields.first, 'Changed question');
      await t.enterText(fields.at(3), 'First\tB\na\\tb\tline\\nnext');
      await t.tap(find.text(l10n.commonSave));
      await t.pumpAndSettle();
      final result = doc.cards.single;
      expect(result.responses, {'0': 'New answer'});
      expect(result.blocks.first.text, 'Changed question');
      expect(result.blocks[1].columns, ['First', 'B']);
      expect(result.blocks[1].rows, card.blocks[1].rows);
      expect(result.blocks.last.json(), card.blocks.last.json());
      expect(result.type, 'practice');
      await t.tap(find.byTooltip(l10n.commonEdit));
      await t.pumpAndSettle();
      await t.enterText(fields.first, 'Stale edit');
      result.blocks.first.text = 'Elsewhere';
      doc.changed();
      await t.pump();
      await t.tap(find.text(l10n.commonSave));
      await t.pumpAndSettle();
      expect(result.blocks.first.text, 'Elsewhere');
      expect(fields, findsWidgets);
      await close(t);
    },
  );

  testWidgets(
    'opening a disabled plugin card shows a single fallback without changing its data',
    (t) async {
      final card = StudyCard.fromJson({
        ...sample('widget').json(),
        'widget': {
          'plugin_id': 'uninstalled',
          'object_type': 'lesson',
          'state': {'view_id': 'v'},
          'fallback': {'summary': 'Saved lesson'},
          'version': 1,
        },
      });
      final key = await fixture.open(
        t,
        fixture.FixtureApi((sheet()..cards.add(card)).json()),
      );
      final doc = key.currentState!.document!;
      final before = doc.cards.single.json();
      await t.tap(find.byTooltip(l10n.studyOpenMaterial));
      await t.pumpAndSettle();
      expect(find.text('Saved lesson'), findsOneWidget);
      expect(find.byType(StudyLiveCard, skipOffstage: false), findsOneWidget);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(doc.cards.single.json(), before);
      await close(t);
    },
  );
}
