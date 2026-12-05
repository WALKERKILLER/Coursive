import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/study_canvas.dart' as fixture;
import 'support/study_citations.dart' as citations;

class DrawerApi extends fixture.FixtureApi {
  DrawerApi(super.doc);
  final signals = <Map>[], reads = <String>[], proposals = <Map>[];
  final actions = <String>[];
  Completer<Map>? pending;
  Completer<List<String>>? restoring;
  @override
  Future<List<String>> canvasSessions(String id) =>
      restoring?.future ?? super.canvasSessions(id);

  String answer = '页表记录虚拟页与物理页框的对应关系。';
  List<Map> evidence = [];
  bool reject = false;
  @override
  Future<Map> listCanvasFolder(
    String id, [
    String path = '',
    String query = '',
  ]) async {
    reads.add(query);
    return {
      'items': [
        {'path': '讲义/虚拟内存.md', 'directory': false},
      ],
    };
  }

  @override
  Future<dynamic> startCanvasRun(Map<String, dynamic> value) async {
    if (reject) throw StateError('queue full');
    request = value;
    expect(
      conversations[value['conversation_id']]!['turns'].last['id'],
      value['turn_id'],
    );
    return {'id': 'job', 'state': 'running'};
  }

  @override
  Future<dynamic> canvasRun(String id) async =>
      pending?.future ??
      Future.value({
        'id': id,
        'state': 'done',
        'answer': answer,
        'schema_version': 2,
        'evidence': evidence,
      });
  @override
  Future<Map> canvasSignal(String id, Map<String, dynamic> event) async {
    signals.add(event);
    return {'id': 'receipt', 'state': 'queued'};
  }

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    if (path.endsWith('/drafts')) return proposals;
    return super.get(path, query);
  }

  @override
  Future<dynamic> post(String path, [Object? body, Duration? timeout]) async {
    if (path.contains('/drafts/')) {
      final id = path.split('/drafts/').last.split('/').first;
      if (path.endsWith(id)) {
        proposals.add({
          ...body as Map,
          'id': id,
          'origin': 'built_in',
          'decision': {'state': 'pending'},
        });
      } else {
        final action = path.split('/').last;
        actions.add(action);
        proposals.single['decision'] = {'state': action};
      }
      return {'task': id, 'retained': []};
    }
    return super.post(path, body, timeout);
  }
}

Finder byKey(String k) => find.byKey(ValueKey(k));
Future<void> show(WidgetTester t) async {
  await t.tap(byKey('drawer-capsule'));
  await t.pumpAndSettle();
}

Future<void> query(WidgetTester t, String question) async {
  await t.enterText(byKey('drawer-input'), question);
  await t.tap(find.byTooltip('发送问题'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
  await t.pump();
}

Future<void> addFile(WidgetTester t) async {
  await t.enterText(byKey('drawer-input'), '@虚拟');
  await t.pump(const Duration(milliseconds: 200));
  await t.pump();
  await t.tap(find.text('讲义/虚拟内存.md'));
  await t.pump();
}

StudyDocument board() => StudyDocument()
  ..camera = Offset.zero
  ..zoom = 1
  ..cards.add(
    StudyCard(
      id: 'notes',
      type: 'text',
      layer: 'main',
      rect: const Rect.fromLTWH(150, 185, 420, 220),
      title: '操作系统 · 虚拟内存',
      text: '虚拟页由页表映射到物理页框。',
    ),
  );
void main() {
  testWidgets(
    'drawer overlays the unchanged viewport and keeps pinned paper interactive',
    (t) async {
      const fontPath = String.fromEnvironment('COURSIVE_SCREENSHOT_FONT');
      if (fontPath.isNotEmpty) {
        await t.runAsync(() async {
          final text = ByteData.sublistView(await File(fontPath).readAsBytes());
          for (final family in ['Roboto', 'HarmonyOS Sans SC', 'Ahem']) {
            await (FontLoader(family)..addFont(Future.value(text))).load();
          }
          await (FontLoader('MaterialIcons')
                ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
              .load();
        });
      }
      final capture = GlobalKey(), api = DrawerApi(board().json());
      SharedPreferences.setMockInitialValues({
        'study.viewport.v1:lec:fixture': jsonEncode({'x': 0, 'y': 0, 'z': 1}),
      });
      final key = await fixture.open(
        t,
        api,
        capture: capture,
        resetPreferences: false,
      );
      final doc = key.currentState!.document!;
      final paper = byKey('study-input'),
          rect = t.getRect(paper),
          camera = doc.camera,
          zoom = doc.zoom;
      final prefs = await SharedPreferences.getInstance();
      final before = {
        for (final k in prefs.getKeys().where(
          (k) => k.contains('study.viewport.v1'),
        ))
          k: prefs.get(k),
      };
      await show(t);
      expect(t.getSize(byKey('canvas-drawer')).width, 420);
      expect(t.getRect(paper), rect);
      await t.tapAt(const Offset(760, 540));
      await t.pumpAndSettle();
      expect(byKey('canvas-drawer'), findsNothing);
      await show(t);
      await t.tap(find.byTooltip('钉住抽屉'));
      await t.pumpAndSettle();
      await t.tapAt(const Offset(760, 540));
      await t.pumpAndSettle();
      expect(byKey('canvas-drawer'), findsOneWidget);
      await t.tap(byKey('study-tool-pen'));
      await t.pumpAndSettle();
      await t.dragFrom(
        const Offset(300, 680),
        const Offset(110, 18),
        kind: ui.PointerDeviceKind.stylus,
      );
      await t.pumpAndSettle();
      expect(doc.strokes, isNotEmpty);
      expect((t.getRect(paper), doc.camera, doc.zoom), (rect, camera, zoom));
      final after = {
        for (final k in prefs.getKeys().where(
          (k) => k.contains('study.viewport.v1'),
        ))
          k: prefs.get(k),
      };
      expect(after, before);
      await addFile(t);
      await query(t, '页表有什么作用？');
      await t.pumpAndSettle();
      expect(api.request!['drawer']['chips'].single['path'], '讲义/虚拟内存.md');
      const output = String.fromEnvironment('COURSIVE_DRAWER_SCREENSHOT');
      if (output.isNotEmpty) {
        await t.runAsync(() async {
          final image =
              await (capture.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 1);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(output).writeAsBytes(png!.buffer.asUint8List());
          image.dispose();
        });
      }
      t.view.physicalSize = const Size(350, 760);
      await t.pumpAndSettle();
      expect(t.getSize(byKey('canvas-drawer')).width, 350);
      expect(t.takeException(), isNull);
      await fixture.close(t);
    },
  );
  testWidgets(
    'turn chips survive rejection, archive on admission, and do not leak into the next question',
    (t) async {
      final api = DrawerApi(board().json());
      final key = await fixture.open(t, api);
      await show(t);
      expect(api.reads, isEmpty);
      await addFile(t);
      api.reject = true;
      await query(t, '先解释这个文件');
      await t.pumpAndSettle();
      expect(find.byType(InputChip), findsOneWidget);
      expect(
        t.widget<TextField>(byKey('drawer-input')).controller!.text,
        '先解释这个文件',
      );
      api.reject = false;
      api.pending = Completer();
      await query(t, '先解释这个文件');
      expect(find.byType(InputChip), findsNothing);
      expect(api.request!['drawer']['chips'], hasLength(1));
      await addFile(t);
      expect(find.byType(InputChip), findsOneWidget);
      api.pending!.complete({
        'id': 'job',
        'state': 'done',
        'answer': api.answer,
      });
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('移除此资料'));
      await t.pumpAndSettle();
      api.pending = null;
      await query(t, '另一件事');
      await t.pumpAndSettle();
      final turns = api.conversations.values.single['turns'] as List;
      expect(turns.last['chips'], isEmpty);
      expect(turns[turns.length - 2]['chips'], hasLength(1));
      expect(api.request!['drawer']['chips'], isEmpty);
      expect(api.signals, isEmpty);
      expect(
        key.currentState!.document!.cards.where(
          (c) => c.type == 'conversation',
        ),
        isEmpty,
      );
      await t.tap(find.byTooltip('贴到画布').last);
      await t.pumpAndSettle();
      final card = key.currentState!.document!.cards.last;
      expect(
        (card.type, card.text, card.documentId),
        ('text', api.answer, turns.last['id']),
      );
      expect(api.signals.single['kind'], 'answer_pasted');
      await t.tap(find.byTooltip('贴到画布').last);
      await t.pumpAndSettle();
      expect(api.signals, hasLength(1));
      expect(
        key.currentState!.document!.cards.where((c) => c.pinnedAnswer),
        hasLength(1),
      );
      await fixture.close(t);
    },
  );
  testWidgets(
    'a drawer citation locates a remote source and a pasted answer keeps its exact anchor',
    (t) async {
      final api = DrawerApi(citations.canvas().json())
        ..answer = '第一句 [[e:e1]]'
        ..evidence = [citations.evidence('e1', 'far', end: 4, quote: 'Far ')];
      final key = await fixture.open(t, api);
      final doc = key.currentState!.document!;
      final frame = find.byKey(const ValueKey('study-card/text'));
      final selectable = t.widget<SelectableText>(
        find.descendant(of: frame, matching: find.byType(SelectableText)).first,
      );
      selectable.onSelectionChanged!(
        const TextSelection(baseOffset: 0, extentOffset: 4),
        SelectionChangedCause.drag,
      );
      await t.tap(byKey('study-ai-tab'));
      await t.pumpAndSettle();
      await query(t, '解释这个词');
      await t.pumpAndSettle();
      expect(api.request!['drawer']['chips'].single['object_id'], 'text');
      final camera = doc.camera;
      await t.tap(find.widgetWithText(ActionChip, 'Card far'));
      await t.pumpAndSettle();
      expect(doc.camera, isNot(camera));
      expect(doc.canUndo, isFalse);
      await t.tap(find.byTooltip('贴到画布'));
      await t.pumpAndSettle();
      final card = doc.cards.singleWhere((c) => c.pinnedAnswer);
      expect(card.sources.single.objectId, 'text');
      expect(card.text, '第一句 ');
      expect(card.rect.left, greaterThan(doc.cards.first.rect.right));
      expect(api.signals.single['card_id'], card.id);
      await fixture.close(t);
    },
  );
  testWidgets(
    'multi-card answers are staged, accepted by the learner and undone as one batch',
    (t) async {
      final api = DrawerApi(board().json())
        ..answer = '## 页表\n记录页框号。\n## 缺页\n内核读取缺失页。';
      final key = await fixture.open(t, api);
      await show(t);
      await query(t, '用两张卡片整理');
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('预览待确认草稿'));
      await t.pumpAndSettle();
      expect(api.proposals.single['operations'], hasLength(2));
      expect(api.signals, isEmpty);
      expect(key.currentState!.document!.cards, hasLength(1));
      await t.tap(find.text('全部接受'));
      await t.pumpAndSettle();
      expect(api.actions, ['accepted']);
      expect(api.signals.single['kind'], 'proposal_accepted');
      expect(api.signals.single['source_id'], api.proposals.single['id']);
      await t.tap(find.widgetWithText(TextButton, '撤销'));
      await t.pumpAndSettle();
      expect(api.actions, ['accepted', 'undone']);
      expect(api.signals, hasLength(1));
      await fixture.close(t);
    },
  );
  testWidgets(
    'an explicit correction uses the learner question and requested scope',
    (t) async {
      final api = DrawerApi(board().json());
      await fixture.open(t, api);
      await show(t);
      await query(t, '今后请先给数学定义。');
      await t.pumpAndSettle();
      expect(api.signals, isEmpty);
      await t.tap(find.byTooltip('记住这条纠正'));
      await t.pumpAndSettle();
      await t.tap(find.text('记住这条纠正 · 我的讲解偏好'));
      await t.pumpAndSettle();
      expect(api.signals.single['kind'], 'explicit_correction');
      expect(api.signals.single['scope'], 'preferences');
      expect(api.signals.single['summary'], '今后请先给数学定义。');
      await fixture.close(t);
    },
  );
  testWidgets(
    'a restored job keeps control if another question is typed while loading',
    (t) async {
      final api = DrawerApi(board().json());
      await fixture.open(t, api);
      await show(t);
      await query(t, '原来的问题');
      await t.pumpAndSettle();
      final session = api.request!['conversation_id'] as String;
      await fixture.close(t);
      final turn = api.conversations[session]!['turns'].single as Map;
      turn['state'] = 'running';
      turn['result'] = {'run_id': 'saved-job'};
      api.restoring = Completer<List<String>>();
      api.pending = Completer<Map>();
      await fixture.open(t, api);
      await show(t);
      await t.enterText(byKey('drawer-input'), '下一轮的问题');
      await t.tap(find.byTooltip('发送问题'));
      await t.pump();
      api.restoring!.complete([session]);
      await t.pump();
      expect(find.byTooltip('停止'), findsOneWidget);
      api.pending!.complete({
        'id': 'saved-job',
        'state': 'done',
        'answer': '恢复后的回答',
      });
      await t.pumpAndSettle();
      expect(api.conversations[session]!['turns'].single['answer'], '恢复后的回答');
      expect(
        t.widget<TextField>(byKey('drawer-input')).controller!.text,
        '下一轮的问题',
      );
      await fixture.close(t);
    },
  );
  testWidgets(
    'historical aside is read-only and continuation leaves the original sidecar intact',
    (t) async {
      final boardDoc = board()
        ..cards.add(
          StudyCard(
            id: 'archive',
            type: 'conversation',
            layer: 'main',
            conversationId: 'old',
            rect: const Rect.fromLTWH(600, 300, 410, 230),
            generation: 'markdown-aside',
            title: '旧旁问',
            sources: [
              StudyAnchor(
                id: 'source',
                objectId: 'notes',
                kind: 'text',
                start: 0,
                end: 3,
                quote: '虚拟页',
              ),
            ],
          ),
        );
      final api = DrawerApi(boardDoc.json());
      api.conversations['old'] = {
        'id': 'old',
        'revision': 3,
        'draft': '未发出的旧草稿',
        'turns': [
          {
            'id': 'old-turn',
            'question': '原来的问题',
            'answer': '原来的答案',
            'state': 'done',
          },
        ],
      };
      final before = jsonEncode(api.conversations['old']);
      await fixture.open(t, api);
      final old = byKey('study-card/archive');
      expect(
        find.descendant(of: old, matching: find.byType(TextField)),
        findsNothing,
      );
      expect(
        find.descendant(of: old, matching: find.text('未发出的旧草稿')),
        findsOneWidget,
      );
      await t.tap(find.text('在右侧小 C 继续'));
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: byKey('canvas-drawer'),
          matching: find.text('原来的问题'),
        ),
        findsOneWidget,
      );
      expect(
        t.widget<TextField>(byKey('drawer-input')).controller!.text,
        '未发出的旧草稿',
      );
      await query(t, '继续解释');
      await t.pumpAndSettle();
      expect(api.request!['continued_turn_ids'], hasLength(1));
      expect(api.request!['drawer']['chips'].single['quote'], '虚拟页');
      expect(jsonEncode(api.conversations['old']), before);
      await fixture.close(t);
    },
  );
}
