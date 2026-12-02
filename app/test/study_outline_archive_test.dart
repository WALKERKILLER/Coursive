// Protocol fixtures for reviewing an outline proposal and saving it as a
// lecture note (spec 0028). They do not exercise a real model.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:coursive/widgets/md_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coursive/core/api.dart';
import 'package:coursive/features/study_canvas/outline_document.dart';
import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/features/study_canvas/study_document.dart';
import 'study_canvas_ui_test.dart' as fixture;
import 'study_grounded_answers_test.dart' as grounded;

const proposalId = '0f8c2d3e-1a2b-4c5d-8e9f-0a1b2c3d4e5f';

Map<String, dynamic> outlineTurn() => {
  'id': 'run-1',
  'task': 'propose_outline',
  'question': '整理为复习提纲',
  'answer': '提纲草案「缓存复习」：2 节，4 条。',
  'state': 'done',
  'context_key': 'scope',
  'result': {
    'schema_version': 2,
    'sources': [],
    'suggestions': [],
    'evidence': [
      grounded.evidence('e1', 'text'),
      grounded.evidence('e2', 'gone'),
    ],
    'outline_proposal': {
      'version': 1,
      'proposal_id': proposalId,
      'lecture_id': 'fixture',
      'conversation_id': 'chat',
      'turn_id': 'run-1',
      'source_revision': 1,
      'state': 'draft',
      'title': '缓存复习',
      'sections': [
        {
          'id': 's1',
          'heading': '概念',
          'level': 1,
          'items': [
            {
              'id': 'i1',
              'kind': 'fact',
              'text': '第一句足够长了。第二句补充说明。',
              'evidence_ids': ['e1'],
              'review': 'pending',
            },
            {
              'id': 'i2',
              'kind': 'fact',
              'text': '旧讲义里的结论',
              'evidence_ids': ['e2'],
              'review': 'pending',
            },
            {
              'id': 'i3',
              'kind': 'question',
              'text': '为什么这样？',
              'evidence_ids': [],
              'review': 'pending',
            },
          ],
        },
        {
          'id': 's2',
          'heading': '待确认的手写标记',
          'level': 1,
          'items': [
            {
              'id': 'i4',
              'kind': 'unresolved_mark',
              'text': '讲义旁的 ✓',
              'evidence_ids': [],
              'review': 'needs_interpretation',
              'source_id': 'selected-ink',
              'anchor': {
                'id': 'selected-ink',
                'object_id': '',
                'kind': 'ink',
                'stroke_ids': ['tick'],
              },
            },
          ],
        },
      ],
      'conflicts': [
        {
          'text': '两处说法不同',
          'evidence_ids': ['e1', 'e2'],
        },
      ],
    },
  },
};

StudyDocument canvas() => grounded.canvas()
  ..strokes.add(
    StudyStroke(
      id: 'tick',
      layer: 'main',
      points: const [
        InkPoint(Offset(420, 160), .5),
        InkPoint(Offset(430, 175), .5),
        InkPoint(Offset(455, 140), .5),
      ],
      color: 0xff1d2125,
      width: 3,
    ),
  );

/// Notes as the daemon keeps them: PUT with a stale base_body is a 409.
class NotesApi extends fixture.FixtureApi {
  NotesApi() : super(canvas().json());
  final notes = <String, Map>{};
  final puts = <Map>[];
  bool dropNextResponse = false;
  Uint8List? previewed;

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    if (path.startsWith('/api/notes/')) {
      final id = Uri.decodeComponent(path.substring('/api/notes/'.length));
      return notes[id] ?? (throw ApiError(404, 'sql: no rows in result set'));
    }
    return super.get(path, query);
  }

  @override
  Future<dynamic> put(String path, Object body) async {
    if (path != '/api/notes') return super.put(path, body);
    final n = Map<String, dynamic>.from(body as Map);
    puts.add(n);
    final old = notes[n['id']];
    if (old != null && (n['create_only'] == true ||
        (n.containsKey('base_body') && old['body'] != n['base_body']))) {
      throw ApiError(409, '其他设备已修改此笔记，请另存本机编辑');
    }
    notes['${n['id']}'] = {...n}..remove('base_body');
    if (dropNextResponse) {
      dropNextResponse = false;
      throw ApiError(502, 'connection closed');
    }
    return notes[n['id']];
  }

  final drafts = <Map>[];
  bool loseDraftReceipt = false;

  @override
  Future<dynamic> listCanvasDrafts(String id) async => drafts;
  @override
  Future<dynamic> createCanvasDraft(String id, Map<String, dynamic> data, {String? baseHash}) async {
    final draft = {...data, 'draft_id':'draft-1'};
    for (final op in draft['operations'] as List) {
      op['status'] = 'pending';
    }
    drafts.add(draft);
    if (loseDraftReceipt) {
      loseDraftReceipt = false;
      throw ApiError(503, 'response lost');
    }
    return draft;
  }

  @override
  Future<dynamic> previewExportPDF(Uint8List pdf, int page) async {
    previewed = pdf;
    return {
      'page': page,
      'count': 3,
      'width': 1,
      'height': 1,
      'text': '缓存复习',
      'png': base64Encode(_pixel),
    };
  }
}

// A 1×1 transparent PNG.
final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

Future<(GlobalKey<StudyCanvasState>, NotesApi)> openReview(
  WidgetTester t, {
  NotesApi? api,
  Map<String, dynamic>? turn,
}) async {
  final a = api ?? NotesApi();
  // Saved conversations arrive as decoded JSON.
  final key = await grounded.openWith(t, [
    jsonDecode(jsonEncode(turn ?? outlineTurn())) as Map,
  ], api: a);
  await t.tap(find.byKey(const ValueKey('study-outline-review-run-1')));
  await t.pumpAndSettle();
  return (key, a);
}

Map savedProposal(NotesApi api) =>
    ((api.conversations['chat']!['turns'] as List).first
            as Map)['result']['outline_proposal']
        as Map;

Future<void> action(WidgetTester t, String label, {bool settle=true}) async {
  await t.tap(find.byKey(const ValueKey('archived-outline-actions')));
  await t.pumpAndSettle();
  await t.tap(find.text(label).last);
  if (settle) {
    await t.pumpAndSettle();
  } else {
    await t.pump();
  }
}

void main() {
  testWidgets('an archived outline opens in the same reader without changing the saved proposal or camera', (t) async {
    final turn = outlineTurn();
    final (key, api) = await openReview(t, turn: turn);
    final state = key.currentState!, doc = state.document!;
    final original = turn['result']['outline_proposal'];
    final text = t.widget<MarkdownReader>(find.byType(MarkdownReader)).doc.sections.join('\n');
    expect(text, contains('第一句足够长了'));
    expect(text, contains('旧讲义里的结论'));
    expect(text, contains('依据已失效'));
    expect(text, contains('两处说法不同'));
    expect(text, contains('**未确认** 讲义旁的 ✓'));
    expect(savedProposal(api), original);
    final before = doc.json(), view = doc.camera;
    t.view.physicalSize = const Size(640,900);
    await t.pumpAndSettle();
    expect(find.byType(MarkdownReader),findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(doc.camera,view);
    expect(doc.json(),before);
    expect(savedProposal(api),original);
    expect(api.notes,isEmpty);
    expect(api.drafts,isEmpty);
    await grounded.close(t);
  });

  testWidgets('archive note save recovers a lost response and preserves a newer note', (t) async {
    final (key,api) = await openReview(t);
    final original = key.currentState!.document!.json();
    api.dropNextResponse = true;
    await action(t,l10n.outlineSave);
    expect(find.textContaining('无法保存笔记'), findsOneWidget);
    expect(savedProposal(api)['state'],'draft');
    final id = api.notes.keys.single;
    expect(api.puts.single['create_only'],true);
    final body = api.notes[id]!['body'] as String;
    await action(t,l10n.outlineSave);
    expect(api.puts,hasLength(1));
    expect(savedProposal(api)['note_id'], id);
    expect(savedProposal(api)['note_hash'], outlineNoteHash(body));
    expect(savedProposal(api)['state'],'accepted');
    api.notes[id]!['body'] = 'Edited elsewhere';
    await action(t,l10n.outlineSave);
    expect(find.text(l10n.outlineSaveConflict), findsOneWidget);
    await action(t,l10n.outlineSaveCopy);
    expect(api.notes[id]!['body'],'Edited elsewhere');
    expect(api.notes,hasLength(2));
    expect(api.notes[savedProposal(api)['note_id']]!['body'],body);
    expect(key.currentState!.document!.json(),original);
    await grounded.close(t);
  });

  testWidgets('proposing an archived outline keeps unconfirmed ink and recovers the same pending draft on retry', (t) async {
    final (key,api) = await openReview(t);
    final original = key.currentState!.document!.json();
    api.loseDraftReceipt = true;
    await action(t,l10n.outlineSuggestCard);
    await action(t,l10n.outlineSuggestCard);
    expect(find.text(l10n.outlineDraftSent), findsOneWidget);
    final op = (api.drafts.single['operations'] as List).single as Map;
    expect(op['card']['type'],'text');
    expect(op['evidence_ids'], ['e1']);
    expect(op['card']['text'],contains('依据已失效'));
    expect(op['card']['text'],contains('**未确认** 讲义旁的 ✓'));
    expect(key.currentState!.document!.json(),original);
    expect(savedProposal(api)['state'],'draft');
    await grounded.close(t);
  });

  testWidgets('the PDF preview shows the bytes that are saved', (t) async {
    final (_, api) = await openReview(t);
    await action(t, l10n.outlineExportPdf, settle:false);
    for (var i = 0; i < 40 && api.previewed == null; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await t.pump();
    }
    await t.pumpAndSettle();
    expect(api.previewed, isNotNull);
    expect(String.fromCharCodes(api.previewed!.take(5)), '%PDF-');
    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.textContaining('文字可选择复制'), findsOneWidget);
    final a4 = api.previewed;
    await t.tap(find.text('Letter'));
    for (var i = 0; i < 40 && identical(api.previewed, a4); i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await t.pump();
    }
    await t.pumpAndSettle();
    expect(api.previewed, isNot(equals(a4)));
    File? staged;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const bridge = MethodChannel('coursive/android');
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(bridge, (call) async {
      expect(call.method, 'saveAs');
      expect(call.arguments['mime'], 'application/pdf');
      staged = File(call.arguments['path'] as String);
      expect(staged!.readAsBytesSync(), api.previewed);
      return true;
    });
    try {
      await t.runAsync(() async {
        await t.tap(find.byKey(const ValueKey('outline-pdf-save')));
        for (var i=0; i<50 && (staged == null || staged!.existsSync()); i++) {
          await Future<void>.delayed(const Duration(milliseconds:20));
        }
      });
      expect(staged, isNotNull);
      expect(staged!.existsSync(), isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(bridge, null);
    }
    await grounded.close(t);
  });
}
