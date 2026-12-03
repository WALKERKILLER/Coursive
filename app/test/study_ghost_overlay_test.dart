import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/features/study_canvas/study_draft_controller.dart';
import 'package:coursive/l10n/l10n.dart';
import 'study_canvas_ui_test.dart' show FixtureApi, open;

class _DraftApi extends FixtureApi {
  _DraftApi({double x = 320}) : super(StudyDocument().json()) {
    card['x'] = x;
  }
  final card = <String, dynamic>{
    'id': 'ghost',
    'type': 'markdown',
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

class _DelayedDraftApi extends _DraftApi {
  Completer<List>? delayed;
  @override
  Future<dynamic> listCanvasDrafts(String id) {
    final read = delayed;
    delayed = null;
    return read?.future ?? super.listCanvasDrafts(id);
  }
}

void main() {
  test(
    'review ignores older reads and serializes decisions before writing',
    () async {
      final api = _DelayedDraftApi();
      final save = Completer<bool>();
      final controller = StudyDraftController(
        api: api,
        canvas: 'nb:review',
        flush: () => save.future,
        reloadDocument: () async => true,
        changed: () {},
        reportError: (e) => fail('$e'),
      );
      await controller.refresh();
      expect(controller.drafts.single['draft_id'], 'd');
      final old = Completer<List>();
      api.delayed = old;
      final stale = controller.refresh();
      final accept = controller.review('d', 'one', true);
      expect(await controller.review('d', 'one', false), isFalse);
      expect(await controller.revert('c'), isFalse);
      expect(api.pending, isTrue);
      save.complete(true);
      expect(await accept, isTrue);
      expect(controller.commits.single['commit_id'], 'c');
      old.complete([
        {'draft_id': 'old'},
      ]);
      await stale;
      expect(controller.drafts, isEmpty);
      expect(controller.commits.single['commit_id'], 'c');
      controller.dispose();
    },
  );

  test(
    'closing while flushing never starts a review or publishes late state',
    () async {
      final api = _DraftApi();
      final save = Completer<bool>();
      var changes = 0;
      final controller = StudyDraftController(
        api: api,
        canvas: 'nb:review',
        flush: () => save.future,
        reloadDocument: () async => true,
        changed: () => changes++,
        reportError: (e) => fail('$e'),
      );
      final accept = controller.review('d', 'one', true);
      controller.dispose();
      final before = changes;
      save.complete(true);
      expect(await accept, isFalse);
      expect(api.pending, isTrue);
      expect(changes, before);
    },
  );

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
  testWidgets(
    'a confirmed commit retires the ghost even when the document reload fails',
    (t) async {
      final api = _DraftApi(), key = await open(t, api);
      final read = Completer<Map<String, dynamic>>();
      api.nextRead = read;
      await t.tap(find.byTooltip(l10n.ghostAccept));
      await t.pump();
      expect(api.accepted, isTrue);
      read.completeError(StateError('offline after commit'));
      await t.pumpAndSettle();
      expect(find.byTooltip(l10n.ghostAccept), findsNothing);
      expect(find.byTooltip(l10n.ghostHistory), findsOneWidget);
      api.syncEvents.add({
        'type': 'sync_done',
        'data': {'downloaded': 1},
      });
      await t.pumpAndSettle();
      expect(key.currentState!.document!.cards.single.id, 'ghost');
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'library sync refreshes pending review without changing the open document',
    (t) async {
      final api = _DraftApi()..pending = false;
      final key = await open(t, api);
      final document = key.currentState!.document!;
      final original = jsonDecode(jsonEncode(document.json()));
      api.pending = true;
      api.syncEvents.add({
        'type': 'sync_done',
        'data': {'uploaded': 1, 'downloaded': 0},
      });
      await t.pumpAndSettle();
      expect(find.byTooltip(l10n.ghostAccept), findsNothing);

      const received = {
        'type': 'notes_changed',
        'data': {'reason': 'sync'},
      };
      api.syncEvents.add(received);
      await t.pumpAndSettle();
      expect(find.byTooltip(l10n.ghostAccept), findsOneWidget);
      expect(api.accepted, isFalse);
      expect(document.json(), original);

      api.pending = false;
      api.syncEvents.add(received);
      await t.pumpAndSettle();
      expect(find.byTooltip(l10n.ghostAccept), findsNothing);
      expect(key.currentState!.document, same(document));
      expect(document.json(), original);
      await t.pumpWidget(const SizedBox());
      await api.syncEvents.close();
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
