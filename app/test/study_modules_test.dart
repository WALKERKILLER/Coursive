import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coursive/core/models.dart';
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
  List<Note> get notes => const [];
  int? sought;
  @override
  int segmentAt(int ms) => segments.lastIndexWhere((s) => s.startMs <= ms);
  @override
  void seekTo(int ms) => sought = ms;
}

void main() {
  test('note Markdown becomes headings, lists, code and paragraphs', () {
    final blocks = studyBlocksFromMarkdown(
      '# 缓存\n命中率高。\n\n- 时间局部性\n- 空间局部性\n\n1. 查标签\n2. 比较\n\n```c\nint x;\n```',
    );
    expect(blocks.map((b) => b.type), [
      'heading',
      'paragraph',
      'list',
      'steps',
      'code',
    ]);
    expect(blocks[2].items, ['时间局部性', '空间局部性']);
    expect(blocks[4].language, 'c');
    expect(
      studyBlocksFromMarkdown(List.filled(40, '段落').join('\n\n')).length,
      32,
    );
  });

  testWidgets('opening legacy canvas reads chat history only on request', (t) async {
    final doc = StudyDocument()..cards.add(StudyCard(
      id: 'old-object',
      type: 'conversation',
      layer: 'main',
      rect: const Rect.fromLTWH(400, 100, 300, 200),
      title: 'Saved discussion',
      conversationId: 'separate-history',
    ));
    final api = AnswerApi(doc.json());
    final state = await fixture.open(t, api);
    expect(api.historyReads, isEmpty);
    expect(find.text('Saved discussion'), findsNothing);
    expect(find.byKey(const ValueKey('study-card/old-object')), findsNothing);
    await fixture.openHistory(t);
    await t.pumpAndSettle();
    expect(api.historyReads, ['separate-history']);
    expect(find.text('Saved discussion').hitTestable(), findsOneWidget);
    expect(state.currentState!.document!.cards.single.json(), doc.cards.single.json());
    expect(api.conversations, isEmpty);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('subtitles drag from the shelf onto the canvas as cited cards', (
    t,
  ) async {
    final api = AnswerApi(StudyDocument().json());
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
    final placed = cards.singleWhere((c) => c.type == 'note');
    expect(placed.blocks.single.text, contains('缓存命中更快'));
    expect(placed.sources.single.kind, 'video');
    expect(placed.sources.single.objectId, 'lecture');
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
      (c) => c.type == 'note',
    );
    expect(chapterCard, isNot(same(placed)));
    expect(chapterCard.blocks.single.text.split('\n'), hasLength(3));
    final d = key.currentState!.document!;
    final world = (const Offset(900, 500) - d.camera) / d.zoom;
    expect((chapterCard.rect.center - world).distance, lessThan(80));
    await t.tap(find.byKey(const ValueKey('study-shelf-threads')));
    await t.pumpAndSettle();
    final savedEdit = d.edit;
    expect(find.widgetWithText(ListTile, '新对话'), findsNothing);
    expect(d.edit, savedEdit);
    expect(d.cards.where((c) => c.type == 'conversation'), isEmpty);
    expect(api.conversations, isEmpty);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('archived sidecars retain independent drafts, attachments and inert legacy operations', (t) async {
    final api = AnswerApi(StudyDocument().json());
    final sidecar = {
      'version': 2, 'revision': 5, 'id': 'sidebar-first', 'draft': 'first draft',
      'query': {'objects': [], 'selection': {}, 'include_video': false},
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
    expect(api.request!['selection']['include_video'], false);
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
    'PDF page ink and applied agent transaction IDs survive persistence',
    () {
      final d = StudyDocument()
        ..cards.add(
          StudyCard(
            id: 'pdf',
            type: 'pdfdoc',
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
      d.appliedRuns.add('run');
      expect(d.strokeVisible(ink), true);
      d.cards.first.page = 2;
      expect(d.strokeVisible(ink), false);
      expect(d.erase(const Offset(30, 30), const Offset(35, 35), 20), false);
      final reopened = StudyDocument.fromJson(d.json());
      expect(reopened.appliedRuns, contains('run'));
      expect(reopened.strokes.first.page, 1);
    },
  );
  test('unrelated drawing does not reject a result, but changed reference text does', () {
    final d = StudyDocument()
      ..cards.add(
        StudyCard(
          id: 'text',
          type: 'text',
          layer: 'main',
          rect: const Rect.fromLTWH(0, 0, 400, 300),
          text: 'original',
        ),
      );
    final stamps = {'text': d.cards.first.contentStamp};
    d.changed();
    final batch = {
      'id': 'run',
      'operations': [],
      'sources': [],
      'editable_ids': [],
    };
    expect(
      () => d.applyAgentBatch(
        batch,
        0,
        const Rect.fromLTWH(0, 0, 1000, 800),
        expectedContents: stamps,
      ),
      returnsNormally,
    );
    d.cards.first.text = 'edited';
    expect(
      () => d.applyAgentBatch(
        batch,
        0,
        const Rect.fromLTWH(0, 0, 1000, 800),
        expectedContents: stamps,
      ),
      throwsFormatException,
    );
  });
}
