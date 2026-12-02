// Real widget rasterization and snapshot lifecycle; no claim of model quality.
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/features/study_canvas/study_document.dart';
import 'package:coursive/l10n/l10n.dart';
import 'study_canvas_ui_test.dart' as fixture;
import 'study_selection_tools_test.dart' show settleAsync;

class SelectionApi extends fixture.FixtureApi {
  SelectionApi(super.doc);
  final uploads = <Uint8List>[];
  final metadata = <Map>[];
  bool failUpload = false;
  Map<String, dynamic>? answerResult;
  @override
  Future<dynamic> listCanvasDrafts(String id) async {
    if (request?['task'] != 'propose_draft' || answerResult?['draft_id'] == null) return [];
    return [{
      'draft_id':answerResult!['draft_id'], 'title':'Review', 'author':{'label':'Resident'},
      'operations':[{'op':'add','op_id':'review','status':'pending','card':{
        'id':'suggested', 'type':'text','layer':'main','title':'Review','x':100,'y':160,'w':240,'h':180,
      }}],
    }];
  }
  @override
  Future<dynamic> canvasRun(String id) async =>
      answerResult ?? await super.canvasRun(id);
  @override
  Future<dynamic> studyContext(String id, Map<String, dynamic> query) async {
    selection = query;
    return {
      'sources': [
        if (((query['selection'] as Map?)?['stroke_ids'] as List? ?? []).isNotEmpty)
          {
            'id': 'selected-ink', 'kind': 'ink', 'availability': 'vision_required',
            'anchor': {
              ...query['selection'] as Map, 'id': 'selected-ink', 'kind': 'ink',
              'workspace_id': id, 'fingerprint': 'original-ink',
            },
          },
        for (final id in query['objects'] as List? ?? [])
          {
            'id': 'object-$id',
            'label': 'Selected page',
            'text': 'Page text',
            'availability': 'text',
            'anchor': {
              'id': 'object-$id',
              'kind': 'text',
              'object_id': id,
              'workspace_id': 'fixture',
              'fingerprint': 'page',
            },
          },
      ],
    };
  }

  @override
  Future<dynamic> uploadStudyAttachment(
    String lecture,
    Uint8List bytes,
    Map selection,
  ) async {
    uploads.add(Uint8List.fromList(bytes));
    metadata.add(jsonDecode(jsonEncode(selection)) as Map);
    if (failUpload) throw Exception('upload failed');
    return {
      'id': 'snapshot-${uploads.length}',
      'sha256': 'fixture-hash',
      'resource': 'saved.png',
      'mime_type': 'image/png',
      'width': 100,
      'height': 100,
      'selection': selection,
    };
  }
}

/// A free lasso through [points]; the region tool starts freehand.
Future<void> selectPolygon(WidgetTester t, List<Offset> points) async {
  await t.tap(find.byKey(const ValueKey('study-tool-region')));
  await t.pumpAndSettle();
  await t.tap(find.byTooltip('自由套索'));
  await t.pumpAndSettle();
  final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
  final g = await t.startGesture(
    origin + points.first,
    kind: PointerDeviceKind.stylus,
  );
  for (final p in points.skip(1)) {
    await g.moveTo(origin + p);
    await t.pump();
  }
  await g.up();
  await t.pumpAndSettle();
}

/// A rectangle from [a] to [b].
Future<void> selectRect(WidgetTester t, Offset a, Offset b) async {
  await t.tap(find.byKey(const ValueKey('study-tool-region')));
  await t.pumpAndSettle();
  await t.tap(find.byTooltip('矩形框选'));
  await t.pumpAndSettle();
  final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
  final g = await t.startGesture(origin + a, kind: PointerDeviceKind.stylus);
  await g.moveTo(origin + b);
  await g.up();
  await t.pumpAndSettle();
}

/// Lassoes [rect], opens 「问 AI」 in place and types the question.
Future<void> enclose(WidgetTester t, Rect rect) async {
  await selectPolygon(t, [
    rect.topLeft,
    rect.topRight,
    rect.bottomRight,
    rect.bottomLeft,
    rect.topLeft,
  ]);
  await t.tap(find.text('问 AI').last);
  await t.pumpAndSettle();
  await t.enterText(
    find.byKey(const ValueKey('study-quick-question')),
    'Explain this page',
  );
}

/// 「看图」 in the quick composer, which takes the screenshot to preview.
Future<void> allowImages(WidgetTester t) async {
  await t.tap(find.widgetWithText(FilterChip, l10n.studyAllowImages));
  await settleAsync(t);
}

Future<void> send(WidgetTester t, SelectionApi api) async {
  await t.runAsync(() async {
    await t.tap(find.byTooltip('发送问题'));
    for (var i = 0; i < 80 && api.request == null; i++) {
      await t.pump();
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });
  await t.pumpAndSettle();
}

/// The selection bar's attach button: the region's pixels join the
/// conversation on stage, or start one.
Future<void> attachShot(WidgetTester t) async {
  await t.tap(find.byKey(const ValueKey('study-snapshot-attach')));
  await settleAsync(t);
}

Future<ui.Image> decode(WidgetTester t, Uint8List bytes) async =>
    (await t.runAsync(() async {
      final codec = await ui.instantiateImageCodec(bytes);
      return (await codec.getNextFrame()).image;
    }))!;

StudyDocument document() => StudyDocument()
  ..camera = Offset.zero
  ..zoom = 1
  ..cards = [
    for (var i = 0; i < 3; i++)
      StudyCard(
        id: 'p$i',
        type: 'text',
        layer: 'main',
        rect: Rect.fromLTWH(200 + i * 220, 220, 180, 200),
        title: 'Page $i',
        text: 'Content $i',
      ),
  ];

void main() {
  testWidgets('an oversized selection keeps the question and creates no attachments or conversations', (t) async {
    final board = document()..cards.clear();
    for (var i = 0; i < 25; i++) {
      board.cards.add(StudyCard(
        id: 'card-$i', type: 'text', layer: 'main',
        rect: Rect.fromLTWH(220 + i * 10, 250, 148, 80),
        title: 'Card $i', text: 'Source $i',
      ));
    }
    final api = SelectionApi(board.json());
    final key = await fixture.open(t, api);
    await enclose(t, const Rect.fromLTRB(185, 200, 650, 370));
    await t.tap(find.byTooltip('发送问题'));
    await t.pumpAndSettle();
    expect(find.textContaining(l10n.studySelectionSourceLimit), findsOneWidget);
    expect(find.text('Explain this page'), findsOneWidget);
    expect(api.request, isNull);
    expect(api.uploads, isEmpty);
    expect(api.conversations, isEmpty);
    expect(key.currentState!.document!.cards, hasLength(25));
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('a concave open lasso binds thirteen cards and anchored ink but skips its cutout', (t) async {
    final board = document()..cards.clear();
    for (var i = 0; i < 13; i++) {
      board.cards.add(StudyCard(id: 'card-$i', type: 'text', layer: 'main',
          rect: Rect.fromLTWH(230 + i * 24, 250, 148, 80), title: 'Card $i', text: 'Content $i'));
    }
    board.cards.add(StudyCard(id: 'cutout', type: 'text', layer: 'main',
        rect: const Rect.fromLTWH(430, 440, 148, 80), text: 'Outside the lasso'));
    board.strokes.add(StudyStroke(id: 'anchored', layer: 'main', anchor: 'card-0',
        width: 3, color: 0xff222222, points: const [
          InkPoint(Offset(245, 285), 1), InkPoint(Offset(275, 285), 1)]));
    final api = SelectionApi(board.json());
    await fixture.open(t, api);
    await selectPolygon(t, const [Offset(200, 210), Offset(760, 210),
      Offset(760, 370), Offset(395, 370), Offset(395, 590), Offset(200, 590)]);
    expect(find.byKey(const ValueKey('study-rotation-handle')), findsNothing);
    await t.tap(find.text('问 AI').last);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('study-quick-question')), 'Read card 13');
    await allowImages(t);
    await send(t, api);
    final ids = [for (var i = 0; i < 13; i++) 'card-$i'];
    final query = api.request!['selection'];
    expect(query['objects'], ids);
    expect(query['selection']['stroke_ids'], ['anchored']);
    final snapshot = api.metadata.single;
    expect(snapshot['bounds'], [200, 210, 560, 380]);
    expect((snapshot['sources'] as List).map((s) => s['object_id']).where((id) => id != ''), ids);
    expect((api.conversations.values.single['query'] as Map)['objects'], ids);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  for (final action in [l10n.studyQuickHandout, l10n.outlineQuick]) {
    testWidgets('$action submits a draft from the selected sources without opening another panel', (t) async {
      final api = SelectionApi(document().json())..answerResult = {'state':'done','draft_id':'d','answer':'Prepared'};
      final key = await fixture.open(t, api);
      await enclose(t, const Rect.fromLTRB(180, 200, 402, 436));
      await t.tap(find.byKey(const ValueKey('study-quick-create')));
      await t.pumpAndSettle();
      await t.tap(find.text(action));
      await t.pumpAndSettle();
      expect(api.request?['question'], contains('Explain this page'));
      expect(api.request?['task'], 'propose_draft');
      expect(api.request?['selection']['objects'], ['p0']);
      expect(api.uploads, isEmpty);
      final cards = key.currentState!.document!.cards;
      expect(cards.where((c) => c.type != 'conversation').map((c) => c.id), ['p0','p1','p2']);
      expect(cards.last.passageAside, isTrue);
      expect(find.byKey(const ValueKey('outline-title')), findsNothing);
      expect(find.text('留在画布'), findsNothing);
      expect(find.byKey(const ValueKey('ghost-review')), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });
  }

  testWidgets(
    'a handout saved by a previous version can still be pinned, answered and reviewed',
    (t) async {
      final api = SelectionApi(document().json());
      api.conversations['sidebar-saved'] = {
        'id':'sidebar-saved', 'revision':1, 'version':2, 'draft':'',
        'query':{'objects':['p0'], 'selection':{}, 'include_video':false},
        'turns':[{
          'id':'old-turn', 'state':'done', 'question':l10n.studyHandoutPrompt,
          'answer':'# 进程调度\n\n## 概念\n核心是轮流运行。\n\n## 自测\n为什么单核也能并发？\n\n## 下一步\n尝试举出一个例子。',
          'result':{'sources':[{'id':'source-p0','workspace_id':'fixture','kind':'text','object_id':'p0',
            'start':0,'end':9,'quote':'Content 0'}]},
        }],
      };
      final key = await fixture.open(t, api);
      await t.tap(find.byKey(const ValueKey('study-ai-tab')));
      await t.pumpAndSettle();
      await t.tap(find.text('留在画布'));
      await t.pumpAndSettle();
      final card = key.currentState!.document!.cards.singleWhere(
        (c) => c.handout,
      );
      expect(card.title, '进程调度');
      expect(card.blocks.map((b) => b.type), [
        'paragraph',
        'exercise',
        'paragraph',
      ]);
      expect(card.sources.single.objectId, 'p0');
      final review = find.widgetWithText(TextButton, '核对作答');
      expect(t.widget<TextButton>(review).onPressed, isNull);
      final input = find.descendant(
        of: find.byKey(ValueKey('${card.id}/answer/1')),
        matching: find.byType(TextField),
      );
      await t.ensureVisible(input);
      await t.enterText(input, '不同进程在不同时间片运行');
      await t.pumpAndSettle();
      await key.currentState!.flush();
      expect(
        StudyDocument.fromJson(api.doc).cards
            .singleWhere((c) => c.handout)
            .responses['1'],
        '不同进程在不同时间片运行',
      );
      await t.ensureVisible(review);
      await t.tap(review);
      await t.pumpAndSettle();
      expect(api.request?['question'], contains('不同进程在不同时间片运行'));
      expect(api.request?['question'], contains('Content 0'));
      expect(api.selection?['objects'], [card.id]);
      final aside = key.currentState!.document!.cards.singleWhere((c) => c.passageAside);
      expect(aside.sources.single.objectId, card.id);
      await key.currentState!.flush();
      final saved = StudyDocument.fromJson(api.doc).cards.singleWhere((c) => c.passageAside);
      final turn = (api.conversations[saved.conversationId]!['turns'] as List).single;
      expect(turn['question'], contains('为什么单核也能并发'));
      expect(turn['question'], contains('不同进程在不同时间片运行'));
      expect(card.responses['1'], '不同进程在不同时间片运行');
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'image opt-in restores an IME-obscured selection without losing the question',
    (t) async {
      final api = SelectionApi(document().json());
      await fixture.open(t, api);
      await enclose(t, const Rect.fromLTRB(180, 180, 620, 640));
      // The original rectangle extends below the resized viewport.
      t.view.viewInsets = const FakeViewPadding(bottom: 600);
      await t.pumpAndSettle();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.textInput, (
        call,
      ) async {
        if (call.method == 'TextInput.hide')
          t.view.viewInsets = const FakeViewPadding();
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.textInput, null);
        t.testTextInput.register();
      });
      await allowImages(t);
      expect(find.byKey(const ValueKey('study-quick-shot')), findsOneWidget);
      expect(
        t
            .widget<TextField>(
              find.byKey(const ValueKey('study-quick-question')),
            )
            .controller!
            .text,
        'Explain this page',
      );
      await send(t, api);
      expect(api.uploads, hasLength(1));
      expect(api.metadata.single['bounds'], [180.0, 180.0, 440.0, 460.0]);
      expect(api.request?['question'], 'Explain this page');
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );

  for (final images in [false, true]) {
    testWidgets('whole PDF card quick question sends with images=$images', (
      t,
    ) async {
      final d = StudyDocument()
        ..camera = Offset.zero
        ..zoom = 1
        ..cards.add(
          StudyCard(
            id: 'page',
            type: 'pdfdoc',
            layer: 'main',
            rect: const Rect.fromLTWH(200, 200, 400, 420),
            title: 'Sample PDF',
            text: 'Page text',
            page: 3,
            pageCount: 5,
          ),
        );
      final api = SelectionApi(d.json());
      final key = await fixture.open(t, api);
      await enclose(t, const Rect.fromLTRB(180, 180, 620, 640));
      if (images) {
        await allowImages(t);
        // The learner sees the exact pixels before they go.
        expect(find.byKey(const ValueKey('study-quick-shot')), findsOneWidget);
      }
      await send(t, api);
      expect(api.request?['question'], 'Explain this page');
      expect(api.request?['context_scope'], 'selected');
      expect(api.selection?['objects'], ['page']);
      expect(api.selection?['object_pages'], {'page': 3});
      expect(api.request!['visuals'], isEmpty);
      if (images) {
        expect(api.uploads, hasLength(1));
        expect(api.request!['attachments'], hasLength(1));
        expect(api.uploads.single.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
        final image = await decode(t, api.uploads.single);
        expect(image.width, greaterThan(400));
        image.dispose();
      } else {
        // With 「看图」 off no screenshot is taken at all.
        expect(api.uploads, isEmpty);
        expect(api.request!['attachments'], isEmpty);
      }
      final aside = key.currentState!.document!.cards.singleWhere((c) => c.passageAside);
      expect(aside.rect.overlaps(d.cards.first.rect), isFalse);
      expect(aside.sources.single.objectId, 'page');
      expect(api.conversations.keys, [aside.conversationId]);
      expect(find.byKey(const ValueKey('study-stage-idle')), findsNothing);
      expect(find.descendant(of: find.byKey(ValueKey('study-card/${aside.id}')), matching: find.byType(TextField)), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });
  }

  testWidgets('grazing an image binds its whole original without a screenshot', (t) async {
    final board = document()..cards.clear();
    board.cards.add(StudyCard(id: 'diagram', type: 'image', layer: 'main',
        rect: const Rect.fromLTWH(390, 310, 210, 200), title: 'Diagram'));
    final api = SelectionApi(board.json());
    await fixture.open(t, api);
    await enclose(t, const Rect.fromLTRB(335, 255, 390, 310));
    await send(t, api);
    final query = api.request!['selection'];
    expect(query['objects'], ['diagram']);
    expect(query['selection']['region'], isNull);
    expect(api.request!['allow_images'], isTrue);
    expect(api.uploads, isEmpty);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('a lasso inside a PDF binds the entire current page', (
    t,
  ) async {
    final d = StudyDocument()
      ..camera = Offset.zero
      ..zoom = 1;
    d.cards.add(
      StudyCard(
        id: 'page',
        type: 'pdfdoc',
        layer: 'main',
        rect: const Rect.fromLTWH(200, 200, 400, 420),
        pageAspect: .75,
        page: 3,
        pageCount: 5,
      ),
    );
    final api = SelectionApi(d.json());
    await fixture.open(t, api);
    await enclose(t, const Rect.fromLTRB(300, 300, 400, 400));
    await send(t, api);
    final query = api.request!['selection'];
    expect(query['objects'], ['page']);
    expect(query['object_pages'], {'page': 3});
    expect(query['selection']['object_id'], anyOf(isNull, isEmpty));
    expect(query['selection']['region'], isNull);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('an ink-only question stays beside the strokes when its sidecar arrives separately', (t) async {
    final d = StudyDocument()
      ..camera = Offset.zero
      ..zoom = 1
      ..strokes.add(StudyStroke(
        id: 'ink', layer: 'main', width: 3, color: 0xff222222,
        points: const [InkPoint(Offset(250, 240), .15), InkPoint(Offset(315, 330), .94)],
      ));
    final before = d.strokes.single.json();
    final api = SelectionApi(d.json());
    final key = await fixture.open(t, api);
    await enclose(t, const Rect.fromLTRB(210, 200, 360, 372));
    await send(t, api);
    final aside = key.currentState!.document!.cards.single;
    expect(aside.sources.single.strokeIds, ['ink']);
    expect(aside.sources.single.region, const Rect.fromLTRB(210, 200, 360, 372));
    expect(api.request?['selection']['selection']['stroke_ids'], ['ink']);
    expect(api.uploads, isEmpty);
    expect(await key.currentState!.flush(), isTrue);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    final history = api.conversations.remove(aside.conversationId)!;
    final restored = await fixture.open(t, api);
    expect(api.selection?['selection']['stroke_ids'], ['ink']);
    expect(api.selection?['selection']['region'], [210, 200, 150, 172]);
    expect(restored.currentState!.document!.strokes.single.json(), before);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    expect(api.conversations, isEmpty, reason: 'previewing the card must leave space for its synced conversation');
    api.conversations[aside.conversationId] = history;
    await fixture.open(t, api);
    expect(api.conversations[aside.conversationId]?['turns'], hasLength(1));
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets(
    'empty lasso dismisses without creating a question',
    (t) async {
      final api = SelectionApi(
        (StudyDocument()
              ..camera = Offset.zero
              ..zoom = 1)
            .json(),
      );
      await fixture.open(t, api);
      await selectRect(t, const Offset(200, 200), const Offset(450, 450));
      expect(find.byKey(const ValueKey('study-selection-bar')), findsNothing);
      expect(api.request, isNull);
      expect(api.conversations, isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'three sources produce one immutable screenshot sent with their text',
    (t) async {
      final api = SelectionApi(document().json());
      final key = await fixture.open(t, api);
      await enclose(t, const Rect.fromLTRB(180, 200, 840, 440));
      await allowImages(t);
      await send(t, api);
      expect(api.uploads, hasLength(1));
      expect(api.metadata.single['sources'], hasLength(3));
      expect(api.metadata.single['bounds'], [180.0, 200.0, 660.0, 240.0]);
      expect(api.selection?['objects'], ['p0', 'p1', 'p2']);
      expect(api.request?['attachments'], hasLength(1));
      expect(api.request?['visuals'], isEmpty);
      final saved = api.conversations.values.single;
      expect(saved['version'], 2);
      expect((saved['turns'] as List).single['attachments'], hasLength(1));
      expect(saved['draft_attachments'], isEmpty);
      // The sent pixels are fixed; later edits never re-upload.
      key.currentState!.document!.cards.first.text = 'changed after sending';
      await settleAsync(t);
      expect(api.uploads, hasLength(1));
      final image = await decode(t, api.uploads.single);
      expect(image.width / image.height, closeTo(660 / 240, .01));
      expect(image.width, greaterThan(660));
      image.dispose();
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'free lasso does not select a card outside its polygon but inside its bounding box',
    (t) async {
      final d = StudyDocument()
        ..camera = Offset.zero
        ..zoom = 1;
      d.cards.add(
        StudyCard(
          id: 'outside',
          type: 'text',
          layer: 'main',
          rect: const Rect.fromLTWH(500, 500, 180, 150),
          text: 'Outside triangle',
        ),
      );
      await fixture.open(t, SelectionApi(d.json()));
      await selectPolygon(t, const [
        Offset(150, 150),
        Offset(750, 150),
        Offset(150, 750),
        Offset(150, 150),
      ]);
      expect(find.byKey(const ValueKey('study-selection-bar')), findsNothing);
      expect(find.byKey(const ValueKey('study-selection-outline')), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'single-card selection captures the actual card edges',
    (t) async {
      final api = SelectionApi(document().json());
      await fixture.open(t, api);
      await selectRect(t, const Offset(180, 200), const Offset(400, 440));
      await attachShot(t);
      expect(api.metadata.single['bounds'], [200.0, 220.0, 180.0, 200.0]);
      expect(api.metadata.single['polygon'], [
        [200.0, 220.0],
        [380.0, 220.0],
        [380.0, 420.0],
        [200.0, 420.0],
      ]);
      final image = await decode(t, api.uploads.single);
      final rgba = (await t.runAsync(() => image.toByteData()))!.buffer
          .asUint8List();
      expect(rgba[3], 255);
      expect(rgba[rgba.length - 1], 255);
      expect(image.width / image.height, closeTo(180 / 200, .01));
      image.dispose();
      // Attaching starts a conversation with the shot, scope unchanged.
      final saved = api.conversations.values.single;
      expect(saved['draft_attachments'], hasLength(1));
      expect(saved['context_scope'] ?? 'selected', 'selected');
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );

  testWidgets('a partial single-card rectangle attaches the snapped card', (t) async {
    final api = SelectionApi(document().json());
    await fixture.open(t, api);
    await selectRect(t, const Offset(220, 260), const Offset(320, 360));
    await attachShot(t);
    expect(api.metadata.single['bounds'], [200.0, 220.0, 180.0, 200.0]);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets(
    'failed upload retries identical pixels after the original card changes',
    (t) async {
      final api = SelectionApi(document().json())..failUpload = true;
      final key = await fixture.open(t, api);
      await selectRect(t, const Offset(220, 260), const Offset(320, 360));
      await attachShot(t);
      await t.enterText(find.byType(TextField).last, 'keep draft');
      key.currentState!.document!.cards.first.text = 'different content';
      api.failUpload = false;
      await t.tap(find.byTooltip('重试上传'));
      await settleAsync(t);
      expect(api.uploads, hasLength(2));
      expect(api.uploads.first, api.uploads.last);
      expect(
        t.widget<TextField>(find.byType(TextField).last).controller!.text,
        'keep draft',
      );
      expect(
        api.conversations.values.single['draft_attachments'],
        hasLength(1),
      );
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'lasso masks pixels outside its contour and preserves actual rectangle',
    (t) async {
      final api = SelectionApi(document().json());
      await fixture.open(t, api);
      await selectPolygon(t, const [
        Offset(180, 180),
        Offset(580, 180),
        Offset(180, 580),
        Offset(180, 180),
      ]);
      await attachShot(t);
      final image = await decode(t, api.uploads.single);
      final rgba = (await t.runAsync(() => image.toByteData()))!.buffer
          .asUint8List();
      final outside =
          ((image.height - 10) * image.width + image.width - 10) * 4 + 3;
      expect(rgba[outside], 0);
      expect(rgba[(10 * image.width + 10) * 4 + 3], 255);
      image.dispose();
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );

  testWidgets('snapshot drag attaches without moving the selected material', (
    t,
  ) async {
    final api = SelectionApi(document().json());
    final key = await fixture.open(t, api);
    await selectPolygon(t, const [
      Offset(180, 180),
      Offset(400, 180),
      Offset(400, 440),
      Offset(180, 440),
      Offset(180, 180),
    ]);
    final before = key.currentState!.document!.cards.first.rect;
    final handle = find.byKey(const ValueKey('study-snapshot-attach'));
    final g = await t.startGesture(t.getCenter(handle));
    await g.moveBy(const Offset(20, 10));
    await settleAsync(t);
    expect(api.uploads, isEmpty);
    expect(api.conversations, isEmpty);
    await g.moveTo(t.getCenter(find.byKey(const ValueKey('study-new-aside-drop'))));
    await t.pump();
    await g.up();
    await settleAsync(t);
    expect(api.conversations.values.single['draft_attachments'], hasLength(1));
    final aside = key.currentState!.document!.cards.singleWhere((c) => c.passageAside);
    expect(api.conversations.keys, [aside.conversationId]);
    expect(aside.sources.single.objectId, 'p0');
    expect(key.currentState!.document!.cards.first.rect, before);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('dropping outside cancels and dropping on an existing aside attaches only there', (t) async {
    final d = document()..cards.add(StudyCard(
      id: 'aside', type: 'conversation', layer: 'main', conversationId: 'existing',
      title: 'Question', generation: 'markdown-aside',
      rect: const Rect.fromLTWH(780, 240, 440, 440),
      sources: [StudyAnchor(id:'object-p1', objectId:'p1', kind:'text')],
    ));
    final api = SelectionApi(d.json());
    final key = await fixture.open(t, api);
    await selectRect(t, const Offset(180, 200), const Offset(400, 440));
    final handle = find.byKey(const ValueKey('study-snapshot-attach'));
    Future<void> dropAt(Offset point) async {
      final drag = await t.startGesture(t.getCenter(handle));
      await drag.moveBy(const Offset(20, 0));
      await settleAsync(t);
      await drag.moveTo(point);
      await t.pump();
      await drag.up();
      await settleAsync(t);
    }
    await dropAt(const Offset(690, 550));
    expect(api.uploads, isEmpty);
    final input = find.descendant(
      of: find.byKey(const ValueKey('study-card/aside')), matching: find.byType(TextField));
    await dropAt(t.getCenter(input));
    expect(api.metadata.single['sources'].single['object_id'], 'p0');
    expect(api.conversations['existing']?['draft_attachments'], hasLength(1));
    expect(key.currentState!.document!.cards.where((c) => c.passageAside), hasLength(1));
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('「全课程」 is off by default and opts one conversation in', (
    t,
  ) async {
    final api = SelectionApi(document().json());
    await fixture.open(t, api);
    await enclose(t, const Rect.fromLTRB(180, 200, 400, 440));
    await send(t, api);
    expect(api.request?['context_scope'], 'selected');
    await settleAsync(t);
    final chip = find.byKey(const ValueKey('study-course-scope'));
    expect(t.widget<FilterChip>(chip).selected, isFalse);
    await t.tap(chip);
    await settleAsync(t);
    expect(t.widget<FilterChip>(chip).selected, isTrue);
    expect(api.conversations.values.single['context_scope'], 'course');
    api.request = null;
    await t.enterText(find.byType(TextField).last, 'And across the course?');
    await t.runAsync(() async {
      await t.tap(find.byTooltip('发送'));
      for (var i = 0; i < 80 && api.request == null; i++) {
        await t.pump();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await t.pumpAndSettle();
    expect(api.request?['context_scope'], 'course');
    final turns = api.conversations.values.single['turns'] as List;
    expect(turns.last['context_scope'], 'course');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
