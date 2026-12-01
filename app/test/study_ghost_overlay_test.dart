import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/features/study_canvas/study_document.dart';
import '../lib/l10n/l10n.dart';
import 'study_canvas_ui_test.dart' show FixtureApi, open;

class _DraftApi extends FixtureApi {
  _DraftApi({double x = 320}) : super(StudyDocument().json()) {
    card['x'] = x;
  }
  final card = <String, dynamic>{
    'id': 'ghost',
    'type': 'text',
    'layer': 'main',
    'x': 320.0,
    'y': 240.0,
    'w': 320.0,
    'h': 200.0,
    'title': 'Material',
    'text': 'Review me',
  };
  bool pending = true, accepted = false;
  Completer<void>? delay;
  @override
  Future<dynamic> listCanvasDrafts(String id) async => pending
      ? [
          {
            'draft_id': 'd',
            'author': {'label': 'External'},
            'title': 'Review',
            'operations': [
              {'op': 'add', 'op_id': 'one', 'status': 'pending', 'card': card},
            ],
          },
        ]
      : [];
  @override
  Future<dynamic> canvasCommits(String id) async => accepted
      ? [
          {
            'commit_id': 'c',
            'title': 'Review',
            'author': {'label': 'External'},
          },
        ]
      : [];
  @override
  Future<dynamic> applyCanvasDraft(
    String id,
    String draft, {
    List<String>? operations,
  }) async {
    expect(operations, anyOf(isNull, ['one']));
    if (delay != null) await delay!.future;
    pending = false;
    accepted = true;
    doc = {
      ...doc,
      'objects': [
        ...(doc['objects'] as List),
        {...card, 'commit_id': 'c'},
      ],
      'revision': 1,
      'base_hash': 'accepted',
    };
    return {
      'commit': {'commit_id': 'c'},
    };
  }

  @override
  Future<dynamic> rejectCanvasDraft(
    String id,
    String draft, {
    List<String>? operations,
  }) async {
    expect(operations, ['one']);
    pending = false;
    return {};
  }

  @override
  Future<dynamic> revertCanvasCommit(String id, String commit) async {
    final ink = jsonDecode(jsonEncode(doc['strokes'])) as List;
    for (final stroke in ink) {
      if (stroke['anchor'] == 'ghost') {
        stroke['anchor'] = '';
        stroke['page'] = 0;
      }
    }
    doc = {
      ...doc,
      'objects': (doc['objects'] as List)
          .where((c) => c['id'] != 'ghost')
          .toList(),
      'strokes': ink,
      'revision': doc['revision'] + 1,
      'base_hash': 'reverted',
    };
    accepted = false;
    return {};
  }
}

void main() {
  testWidgets(
    'single accept and reject are separate from the editable document',
    (t) async {
      final api = _DraftApi(), key = await open(t, api);
      expect(
        key.currentState!.document!.cards.where((c) => c.id == 'ghost'),
        isEmpty,
      );
      await t.tap(find.byTooltip(l10n.ghostReject));
      await t.pumpAndSettle();
      expect(api.pending, isFalse);
      expect(api.doc['revision'], 0);
    },
  );
  testWidgets('a remote offscreen draft waits for user navigation', (t) async {
    final api = _DraftApi(x: 9000), key = await open(t, api);
    final camera = key.currentState!.document!.camera;
    expect(find.text(l10n.ghostOffscreen(1)), findsOneWidget);
    expect(key.currentState!.document!.camera, camera);
    await t.tap(find.text(l10n.ghostOffscreen(1)));
    await t.pumpAndSettle();
    expect(key.currentState!.document!.camera, isNot(camera));
    await t.tap(find.byTooltip(l10n.ghostAccept));
    await t.pumpAndSettle();
    expect(
      key.currentState!.document!.cards.any((c) => c.id == 'ghost'),
      isTrue,
    );
  });
  testWidgets(
    'stylus keeps first, middle and last samples during asynchronous single-card acceptance',
    (t) async {
      final api = _DraftApi()..delay = Completer<void>();
      final key = await open(t, api);
      final start = t.getCenter(find.byKey(const ValueKey('ghost-one')));
      final gesture = await t.startGesture(
        start,
        kind: PointerDeviceKind.stylus,
      );
      await gesture.moveBy(const Offset(8, 3));
      await gesture.moveBy(const Offset(6, 5));
      await gesture.up();
      expect(key.currentState!.document!.strokes, isEmpty);
      api.delay!.complete();
      await t.pumpAndSettle();
      final stroke = key.currentState!.document!.strokes.single;
      expect(stroke.anchor, 'ghost');
      expect(stroke.points.length, 3);
      final before = stroke.points
          .map((p) => [p.p.dx, p.p.dy, p.pressure])
          .toList();
      await t.tap(find.byTooltip(l10n.ghostHistory));
      await t.pumpAndSettle();
      await t.tap(find.text(l10n.ghostRevert));
      await t.pumpAndSettle();
      final kept = key.currentState!.document!.strokes.single;
      expect(kept.anchor, isEmpty);
      expect(
        kept.points.map((p) => [p.p.dx, p.p.dy, p.pressure]).toList(),
        before,
      );
    },
  );
}
