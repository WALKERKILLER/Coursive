import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coursive/core/models.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:coursive/features/courseware/course_files.dart';
import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/features/study_canvas/study_document.dart';
import 'study_canvas_ui_test.dart' as fixture;

class AnswerApi extends fixture.FixtureApi {
  AnswerApi(super.doc, {this.sources = const []});
  final List<Map<String, dynamic>> sources;
  final historyReads = <String>[];

  @override
  Future<dynamic> canvasConversation(String id, String conversation) {
    historyReads.add(conversation);
    return super.canvasConversation(id, conversation);
  }

  @override
  Future<dynamic> canvasRun(String id) async => {
    'id': id,
    'state': 'done',
    'answer': 'Model transport fixture answer',
    'context_key': 'scope',
    'operations': [
      {
        'op': 'create',
        'id': 'forbidden',
        'kind': 'note',
        'title': 'Unexpected card',
        'blocks': [
          {'type': 'paragraph', 'text': 'must not apply'},
        ],
        'source_ids': [],
      },
    ],
    'sources': sources,
    'editable_ids': [],
    'trace': [],
  };
}

/// A lecture with three subtitle lines, one chapter and one note.
class ShelfPlayer extends fixture.FixturePlayer {
  @override
  final segments = [
    for (final (i, t) in ['缓存命中更快', '未命中要访问主存', '局部性原理'].indexed)
      Segment({
        'idx': i,
        'start_ms': i * 4000,
        'end_ms': i * 4000 + 3500,
        'text': t,
      }),
  ];
  @override
  List<Chapter> get chapters => [
    Chapter({'idx': 0, 'start_ms': 0, 'end_ms': 12000, 'title': '存储层次'}),
  ];
  @override
  List<Note> get notes => [Note({'id': 'note-from-shelf', 'title': 'Seminar'})];
  int? sought;
  @override
  int segmentAt(int ms) => segments.lastIndexWhere((s) => s.startMs <= ms);
  @override
  void seekTo(int ms) => sought = ms;
}

class _CoursePlayer extends ShelfPlayer {
  @override
  Lecture get lecture => Lecture({'id': lectureId, 'course_id': 'os', 'title': 'OS recording'});
}

class _CourseMaterialApi extends fixture.FixtureApi {
  _CourseMaterialApi() : super(StudyDocument().json());
  final placed = <String>[];
  @override
  Future<dynamic> listCanvasMaterials(String id) async => [
    {'name': 'Original.md', 'path': 'os/Original.md', 'lecture_id': 'fixture', 'lecture': 'Week one'},
  ];
  @override
  Future<dynamic> importCanvasMaterial(String id, String path) async {
    placed.add('$id $path');
    return {'objects': [{'id':'imported', 'type':'markdown', 'text':'Original text', 'w':320, 'h':180}]};
  }
}

void main() {
  testWidgets('canvas menu places a course original and opens the recording directly', (t) async {
    final api = _CourseMaterialApi();
    final key = await fixture.open(t, api, player: _CoursePlayer(), video: const Text('Recording preview'));
    Future<void> menu() async {
      await t.tap(find.byTooltip(l10n.studyCanvasMenu));
      await t.pumpAndSettle();
    }
    await menu();
    await t.tap(find.text(l10n.studyCourseMaterials));
    await t.pumpAndSettle();
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.byType(CourseFiles)), findsOneWidget);
    expect(find.text(l10n.courseCurrentFiles('Week one')), findsOneWidget);
    await t.tap(find.text('Original.md'));
    await t.pumpAndSettle();
    expect(api.placed, ['lec:fixture os/Original.md']);
    expect(key.currentState!.document!.cards.single.text, 'Original text');
    await menu();
    await t.tap(find.text(l10n.studyOpenRecording));
    await t.pumpAndSettle();
    expect(find.text('Recording preview'), findsOneWidget);
    expect(find.byType(SimpleDialog), findsNothing);
    expect(key.currentState!.document!.cards, hasLength(1));
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('a course notebook can place an original through its own material picker', (t) async {
    const raw = '0123456789abcdef0123456789abcdef';
    final api = _CourseMaterialApi();
    final key = await fixture.open(t, api, notebook: 'nb:$raw');
    await t.tap(find.byTooltip(l10n.studyCanvasMenu));
    await t.pumpAndSettle();
    await t.tap(find.text(l10n.studyCourseMaterials));
    await t.pumpAndSettle();
    await t.tap(find.text('Original.md'));
    await t.pumpAndSettle();
    expect(api.placed, ['nb:$raw os/Original.md']);
    expect(key.currentState!.document!.cards.single.text, 'Original text');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('opening history reads the sidecar on demand and keeps the board empty', (t) async {
    final api = AnswerApi(StudyDocument().json())
      ..conversations['sidebar-saved'] = {
        'id': 'sidebar-saved', 'version': 2, 'revision': 1,
        'draft': 'Pending question', 'turns': [],
      };
    final state = await fixture.open(t, api);
    expect(api.historyReads, isEmpty);
    await fixture.openHistory(t);
    await t.pumpAndSettle();
    expect(api.historyReads, ['sidebar-saved']);
    expect(state.currentState!.document!.cards, isEmpty);
    expect(api.conversations['sidebar-saved']!['draft'], 'Pending question');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('an archived conversation can share an ID with a different placed aside', (t) async {
    final doc = StudyDocument()..cards.add(StudyCard(
      id: 'sidebar-history',
      conversationId: 'placed-conversation',
      type: 'aside',
      layer: 'main',
      rect: const Rect.fromLTWH(200, 210, 440, 440),
    ));
    final api = AnswerApi(doc.json());
    for (final (id, draft) in [('placed-conversation', 'on the board'), ('sidebar-history', 'in the archive')]) {
      api.conversations[id] = {
        'id': id, 'version': 2, 'revision': 3, 'draft': draft,
        'query': {'objects': []}, 'turns': [],
      };
    }
    final state = (await fixture.open(t, api)).currentState!;
    final board = jsonEncode(state.document!.json());
    final archive = find.byKey(const ValueKey('study-conversation-archive'));
    expect(find.text('on the board'), findsOneWidget);
    await fixture.openHistory(t, id: 'sidebar-history');
    expect(t.takeException(), isNull);
    expect(find.descendant(of: archive, matching: find.text('in the archive')), findsOneWidget);
    expect(jsonEncode(state.document!.json()), board);
    await t.tap(find.byKey(const ValueKey('study-archive-resume')));
    await t.pumpAndSettle();
    expect(archive, findsNothing);
    expect(state.document!.cards.map((card) => card.conversationId),
        ['placed-conversation', 'sidebar-history']);
    expect(find.text('on the board'), findsOneWidget);
    expect(find.text('in the archive'), findsOneWidget);
    expect(api.conversations['placed-conversation']!['draft'], 'on the board');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('placing a note keeps its complete Markdown through a save', (t) async {
    final body = [
      '# Seminar',
      '| Header | Value |\n| --- | --- |\n| A | B |',
      for (var section = 0; section < 40; section++) '## Section $section\n\n- [ ] Read',
      '```dart\nfinal value = 1;\n```',
    ].join('\n\n');
    final api = AnswerApi(StudyDocument().json())
      ..responses['/api/notes/note-from-shelf'] = {
        'id': 'note-from-shelf', 'title': 'Seminar', 'body': body,
      };
    final key = await fixture.open(t, api, player: ShelfPlayer());
    await t.tap(find.byKey(const ValueKey('study-open-shelf')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('study-shelf-notes')));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('放到画布').last);
    await t.pumpAndSettle();
    expect(await key.currentState!.flush(), isTrue);
    final saved = StudyDocument.fromJson(api.doc).cards.singleWhere((card) => card.title == 'Seminar');
    expect(saved.type, 'markdown');
    expect(saved.text, body);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  for (final lockLayer in [false, true]) {
    testWidgets('a pending shelf note respects the original layer when locked: $lockLayer', (t) async {
      final note = Completer<Map>();
      final api = AnswerApi(StudyDocument().json())
        ..responses['/api/notes/note-from-shelf'] = note.future;
      final canvas = (await fixture.open(t, api, player: ShelfPlayer())).currentState!;
      await t.tap(find.byKey(const ValueKey('study-open-shelf')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('study-shelf-notes')));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip(l10n.studyShelfPlace));
      await t.pump();
      final doc = canvas.document!, original = doc.activeLayer;
      doc.layers.singleWhere((layer) => layer.id == original).locked = lockLayer;
      doc.layers.add(StudyLayer('next', 'Next'));
      doc.activeLayer = 'next';
      note.complete({'id': 'note-from-shelf', 'title': 'Late note', 'body': 'Saved body'});
      await t.pumpAndSettle();
      expect(doc.cards.map((card) => card.layer), lockLayer ? isEmpty : [original]);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });
  }

  testWidgets('subtitles drag from the shelf onto the canvas as cited cards', (
    t,
  ) async {
    final recording = StudyCard(
      id: 'camera-front', type: 'video', sourceLectureId: 'fixture', layer: 'main',
      rect: const Rect.fromLTWH(420, 150, 400, 250),
    );
    final api = AnswerApi((StudyDocument()..cards.add(recording)).json());
    final player = ShelfPlayer();
    final key = await fixture.open(t, api, player: player);
    await t.tap(find.byKey(const ValueKey('study-open-shelf')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('study-shelf-transcript')));
    await t.pumpAndSettle();
    expect(find.text('存储层次'), findsOneWidget);
    // Tapping a line seeks; ＋ places it in view.
    await t.tap(find.text('未命中要访问主存'));
    expect(player.sought, 4000);
    await t.tap(find.byTooltip('放到画布').at(1));
    await t.pumpAndSettle();
    final cards = key.currentState!.document!.cards;
    final placed = cards.singleWhere((c) => c.type == 'markdown' && c.sources.any((source) => source.kind == 'video'));
    expect(placed.text, contains('缓存命中更快'));
    expect(placed.sources.single.kind, 'video');
    expect(placed.sources.single.objectId, recording.id);
    // A chapter drags sideways out of the shelf and lands where it drops.
    final chapter = t.getCenter(find.text('存储层次'));
    final gesture = await t.startGesture(chapter);
    await gesture.moveBy(const Offset(40, 0));
    await t.pump();
    await gesture.moveTo(const Offset(900, 500));
    await t.pump();
    expect(find.byType(CustomPaint), findsWidgets);
    await gesture.up();
    await t.pumpAndSettle();
    final chapterCard = key.currentState!.document!.cards.lastWhere(
      (c) => c.type == 'markdown' && c.sources.any((source) => source.kind == 'video'),
    );
    expect(chapterCard, isNot(same(placed)));
    expect(chapterCard.text.split('\n'), hasLength(3));
    final d = key.currentState!.document!;
    final world = (const Offset(900, 500) - d.camera) / d.zoom;
    expect((chapterCard.rect.center - world).distance, lessThan(80));
    await t.tap(find.byKey(const ValueKey('study-shelf-threads')));
    await t.pumpAndSettle();
    final savedEdit = d.edit;
    expect(find.widgetWithText(ListTile, '新对话'), findsNothing);
    expect(d.edit, savedEdit);
    expect(d.cards.where((c) => c.type == 'aside'), isEmpty);
    expect(api.conversations, isEmpty);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('archived sidecars retain independent drafts, attachments and inert legacy operations', (t) async {
    final api = AnswerApi(StudyDocument().json());
    final sidecar = {
      'version': 2, 'revision': 5, 'id': 'sidebar-first', 'draft': 'first draft',
      'query': {'objects': [], 'selection': {}},
      'turns': [{
        'id': 'legacy', 'question': 'old question', 'answer': 'archived answer', 'state': 'pending',
        'result': {'operations': [{'op':'create', 'id':'forbidden'}], 'sources': []},
      }],
    };
    api.conversations['sidebar-first'] = jsonDecode(jsonEncode(sidecar)) as Map;
    api.conversations['sidebar-next'] = {
      ...sidecar, 'id':'sidebar-next', 'draft':'another draft',
      'turns': [{'id':'lost', 'state':'running', 'question':'interrupted question'}],
    };
    final original = jsonEncode(api.conversations);
    final key = await fixture.open(t, api);
    await fixture.openHistory(t, id: 'sidebar-next');
    expect(find.text('another draft'), findsOneWidget);
    expect(find.text('interrupted question'), findsOneWidget);
    expect(find.byTooltip('发送'), findsNothing);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('study-conversation-archive')), matching: find.byType(BackButton)));
    await t.pumpAndSettle();
    await fixture.openHistory(t, id: 'sidebar-first');
    expect(find.text('first draft'), findsOneWidget);
    expect(find.text('历史画布操作已停用，回答仍保留在对话中。'), findsOneWidget);
    expect(find.textContaining('archived answer', findRichText:true), findsOneWidget);
    expect(find.text('预览并应用画布操作'), findsNothing);
    expect(jsonEncode(api.conversations), original);
    expect(key.currentState!.document!.cards, isEmpty);
    await t.tap(find.byKey(const ValueKey('study-archive-resume')));
    await t.pumpAndSettle();
    final aside = key.currentState!.document!.cards.single;
    expect(aside.passageAside, isTrue);
    expect(aside.conversationId, 'sidebar-first');
    expect(t.widget<TextField>(find.byType(TextField).last).controller!.text, 'first draft');
    await t.enterText(find.byType(TextField).last, 'new question');
    await t.tap(find.byTooltip('发送'));
    await t.pumpAndSettle();
    expect(find.textContaining('Model transport fixture answer', findRichText:true), findsOneWidget);
    expect(api.request!['selection'].containsKey('include_video'), isFalse);
    expect(key.currentState!.document!.cards.single, same(aside));
    expect(api.conversations['sidebar-first']!['turns'], hasLength(2));
    final next = jsonDecode(original)['sidebar-next'];
    expect(api.conversations['sidebar-next'], next);
    await key.currentState!.flush();
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    final reopened = await fixture.open(t, api);
    await fixture.openHistory(t, id:'sidebar-first', resume:true);
    expect(reopened.currentState!.document!.cards.single.id, aside.id);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('history on a narrow dark canvas preserves the viewport, strokes and unsent text', (t) async {
    final doc = StudyDocument()..strokes.add(StudyStroke(id:'ink',layer:'main',width:3,color:0xff000000,
      points:const [InkPoint(Offset(90,130),.3),InkPoint(Offset(135,188),.8)]));
    final api = AnswerApi(doc.json());
    api.conversations['sidebar-phone'] = {'version':2,'revision':3,'id':'sidebar-phone','draft':'still here',
      'query':{'objects':[]},'turns':[]};
    final state = await fixture.open(t, api, brightness: Brightness.dark);
    t.view.physicalSize = const Size(400, 800);
    await t.pumpAndSettle();
    final snapshot = jsonEncode(state.currentState!.document!.json());
    await fixture.openHistory(t);
    final archive = find.byKey(const ValueKey('study-conversation-archive'));
    expect(t.getSize(archive).width, 400);
    expect(find.byKey(const ValueKey('study-archive-resume')).hitTestable(), findsOneWidget);
    expect(find.text('still here'), findsOneWidget);
    expect(find.byTooltip('发送'), findsNothing);
    expect(await state.currentState!.prepareToLeave(), CanvasExit.stay);
    await t.pumpAndSettle();
    expect(archive, findsNothing);
    expect(jsonEncode(state.currentState!.document!.json()), snapshot);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  test(
    'PDF page ink stays on its page after reopening',
    () {
      final d = StudyDocument()
        ..cards.add(
          StudyCard(
            id: 'pdf',
            type: 'pdf',
            layer: 'main',
            rect: const Rect.fromLTWH(0, 0, 600, 800),
            page: 1,
            pageCount: 2,
          ),
        );
      final ink = StudyStroke(
        id: 'ink',
        layer: 'main',
        points: [const InkPoint(Offset(30, 30), .5)],
        color: 0xff000000,
        width: 3,
        anchor: 'pdf',
        page: 1,
      );
      d.strokes.add(ink);
      expect(d.strokeVisible(ink), true);
      d.cards.first.page = 2;
      expect(d.strokeVisible(ink), false);
      expect(d.erase(const Offset(30, 30), const Offset(35, 35), 20), false);
      final reopened = StudyDocument.fromJson(d.json());
      expect(reopened.strokes.first.page, 1);
    },
  );
}
