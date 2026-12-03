import 'dart:convert';
import 'dart:typed_data';

import 'package:coursive/core/api.dart';
import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'study_canvas.dart' as fixture;
import 'study_citations.dart' as grounded;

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
    if (old != null &&
        n.containsKey('base_body') &&
        old['body'] != n['base_body']) {
      throw ApiError(409, '其他设备已修改此笔记，请另存本机编辑');
    }
    notes['${n['id']}'] = {...n}..remove('base_body');
    if (dropNextResponse) {
      dropNextResponse = false;
      throw ApiError(502, 'connection closed');
    }
    return notes[n['id']];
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

Finder row(String id) => find.byKey(ValueKey('outline-row-$id'));
