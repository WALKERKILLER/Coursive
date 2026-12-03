import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coursive/features/study_canvas/study_document.dart';
import 'study_canvas_ui_test.dart' as fixture;

Map<String, dynamic> evidence(int number) => {
  'id': 'file-$number',
  'path': 'course/lecture-$number/notes.txt',
  'lecture_id': 'lecture-$number',
  'label': 'notes.txt',
  'text': 'Original passage $number',
  'fingerprint': 'fingerprint-$number',
  'offset': 0,
  'end': 18,
  'offset_unit': 'rune',
  'representation': 'file_text',
  'kind': 'txt',
  'availability': 'readable',
};

class NavigationApi extends fixture.FixtureApi {
  NavigationApi()
    : super(
        (StudyDocument()
              ..camera = const Offset(80, 90)
              ..zoom = .8)
            .json(),
      ) {
    conversations['sidebar-saved'] = {
      'version': 2,
      'revision': 1,
      'id': 'sidebar-saved',
      'draft': 'still here',
      'query': {'objects': [], 'selection': {}},
      'context_scope': 'course',
      'draft_attachments': [],
      'turns': [
        {
          'id': 'turn',
          'question': 'question',
          'answer': 'Compare [1](coursive://citation/e1) and [2](coursive://citation/e2)',
          'state': 'done',
          'result': {
            'citations': [
              for (var i = 1; i <= 2; i++)
                {
                  'id': 'e$i',
                  'number': i,
                  'label': 'Lecture $i · notes.txt · 文本摘录',
                  'source': evidence(i),
                },
            ],
          },
        },
      ],
    };
  }
  int resolves = 0;
  Map? lastSource;
  final texts = <String, String>{
    for (var i = 1; i <= 2; i++) 'file-$i:0:18': 'Original passage $i',
  };
  bool unavailable = false;
  Completer<void>? gate;
  Completer<void>? saveGate;
  @override
  Future<dynamic> saveCanvasDocument(
    String id,
    Map document,
  ) async {
    if (saveGate != null) await saveGate!.future;
    return super.saveCanvasDocument(id, document);
  }

  @override
  Future<dynamic> resolveCanvasSource(String lecture, Map source) async {
    resolves++;
    lastSource = Map.of(source);
    if (gate != null) await gate!.future;
    if (unavailable) throw Exception('source changed');
    // Saved evidence omits text; the real resolve endpoint reads it again.
    return {
      ...jsonDecode(jsonEncode(source)) as Map,
      'text': texts['${source['id']}:${source['offset']}:${source['end']}'],
    };
  }
}

/// The numbered link shown to the reader for a saved course citation.
Finder mark(int n) => find.descendant(
  of: find.byWidgetPredicate((w) => '${w.runtimeType}' == '_CitationMark'),
  matching: find.text('$n'),
);

Future<void> follow(WidgetTester t, int n) =>
    t.tap(mark(n), kind: PointerDeviceKind.mouse);

void main() {
  testWidgets('continuing a historical answer preserves its saved citations', (t) async {
    final api = NavigationApi();
    final saved = jsonDecode(jsonEncode(api.conversations['sidebar-saved']!['turns']));
    await fixture.open(t, api);
    await fixture.openHistory(t, resume: true);
    await t.enterText(find.byType(TextField).last, 'edited draft');
    await t.pump(const Duration(milliseconds: 600));
    await t.pumpAndSettle();
    final conversation = api.conversations['sidebar-saved']!;
    expect(conversation['draft'], 'edited draft');
    expect(conversation['turns'], saved);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();

    await fixture.open(t, api);
    await fixture.openHistory(t);
    final reopenedMark = find.descendant(
      of: find.byKey(const ValueKey('study-conversation-archive')),
      matching: mark(1),
    );
    expect(reopenedMark, findsOneWidget);
    expect(find.byKey(const ValueKey('study-coverage')), findsNothing);
    await t.tap(reopenedMark, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(api.resolves, 1);
    expect(api.lastSource, Map.of(evidence(1))..remove('text'));
    expect(api.conversations['sidebar-saved']!['turns'], saved);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('pinning a historical answer keeps text without issuing evidence', (t) async {
    final api = NavigationApi();
    final saved = jsonDecode(jsonEncode(api.conversations['sidebar-saved']!['turns']));
    final key = await fixture.open(t, api);
    await fixture.openHistory(t);
    await t.tap(find.byKey(const ValueKey('study-pin-answer-turn')));
    await t.pumpAndSettle();
    final pinned = key.currentState!.document!.cards.singleWhere((c) => c.type == 'markdown');
    expect(pinned.text.trim(), 'Compare  and');
    expect(pinned.sources, isEmpty);
    expect(api.resolves, 0);
    expect(api.conversations['sidebar-saved']!['turns'], saved);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('course citations respect the status of each saved answer', (t) async {
    final api = NavigationApi();
    final turns = api.conversations['sidebar-saved']!['turns'] as List;
    turns.add({
      'id': 'recent',
      'question': 'Current question',
      'answer': 'Current answer [[e:e3]]',
      'state': 'done',
      'result': {
        'schema_version': 2,
        'evidence': [{
          'id': 'e3',
          'kind': 'exact_text',
          'status': 'stale',
          'label': 'Changed file',
          'anchor': {'id': 'file-1', 'kind': 'text'},
          'course_source': evidence(1),
        }],
      },
    });
    final key = await fixture.open(t, api);
    await fixture.openHistory(t);
    expect(find.byKey(const ValueKey('study-coverage')), findsOneWidget);
    final changed = find.bySemanticsLabel(RegExp('Changed file'));
    await t.tap(changed, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(api.resolves, 0);
    expect(key.currentState!.document!.cards, isEmpty);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  for (final concurrent in [false, true]) {
    testWidgets(
      'different excerpt lengths stay distinct (concurrent: $concurrent)',
      (t) async {
        final api = NavigationApi();
        final turns = api.conversations['sidebar-saved']!['turns'] as List;
        final citations = (turns.single['result'] as Map)['citations'] as List;
        final longer = '${evidence(1)['text']} with additional context';
        api.texts['file-1:0:${longer.runes.length}'] = longer;
        citations[1]['source'] = {
          ...evidence(1),
          'text': longer,
          'end': longer.runes.length,
        };
        final key = await fixture.open(t, api);
        if (!concurrent) {
          key.currentState!.document!.cards.add(
            StudyCard(
              id: 'legacy-excerpt',
              type: 'markdown',
              layer: 'main',
              rect: const Rect.fromLTWH(400, 400, 480, 360),
              text: evidence(1)['text'] as String,
              originalPath: evidence(1)['path'] as String,
              sourceLectureId: evidence(1)['lecture_id'] as String,
              documentId: 'excerpt:file-1:0:fingerprint-1',
            ),
          );
        }
        await fixture.openHistory(t);
        await t.pumpAndSettle();
        if (concurrent) api.gate = Completer<void>();
        await follow(t, 1);
        if (concurrent) {
          await t.pump();
        } else {
          await t.pumpAndSettle();
          final cards = key.currentState!.document!.cards;
          expect(cards.singleWhere((c) => c.id == 'legacy-excerpt').sources, isEmpty);
          expect(cards.singleWhere((c) => c.id != 'legacy-excerpt').documentId,
              'excerpt:file-1:0:18:fingerprint-1');
          expect(key.currentState!.returnFromSource(), isTrue);
          await t.pumpAndSettle();
        }
        await follow(t, 2);
        await t.pump();
        if (concurrent) {
          // Different ranges must both resolve; only identical clicks coalesce.
          final resolves = api.resolves;
          api.gate!.complete();
          await t.pumpAndSettle();
          expect(resolves, 2);
        } else {
          await t.pumpAndSettle();
        }
        final cards = key.currentState!.document!.cards.where(
          (c) => c.type == 'markdown' && c.id != 'legacy-excerpt',
        );
        expect(
          cards.map((c) => c.text),
          unorderedEquals([evidence(1)['text'], longer]),
        );
        expect(key.currentState!.returnFromSource(), isTrue);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      },
    );
  }

  testWidgets(
    'source navigation waits for the imported reference to be saved',
    (t) async {
      final api = NavigationApi();
      final key = await fixture.open(t, api);
      await fixture.openHistory(t);
      await t.pumpAndSettle();
      // Saved links load as numbered citations, never as raw links.
      expect(find.textContaining('coursive://citation'), findsNothing);
      expect(mark(2), findsOneWidget);
      api.saveGate = Completer<void>();
      final d = key.currentState!.document!,
          before = key.currentState!.document!.camera;
      await follow(t, 1);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(d.camera, before);
      expect(key.currentState!.returnFromSource(), isFalse);
      api.saveGate!.complete();
      await t.pumpAndSettle();
      final persisted = StudyDocument.fromJson(api.doc).cards.single;
      expect(persisted.originalPath, evidence(1)['path']);
      final anchor = persisted.sources.single;
      expect(anchor.objectId, persisted.id);
      expect(anchor.sourceLectureId, persisted.sourceLectureId);
      expect(anchor.quote, evidence(1)['text']);
      expect(key.currentState!.returnFromSource(), isTrue);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );

  testWidgets('a user pan interrupts citation navigation immediately', (
    t,
  ) async {
    final api = NavigationApi();
    final key = await fixture.open(t, api);
    await fixture.openHistory(t);
    await t.pumpAndSettle();
    await follow(t, 1);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 50));
    final d = key.currentState!.document!;
    final moving = d.camera;
    final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
    final gesture = await t.startGesture(origin + const Offset(40, 700));
    await gesture.moveBy(const Offset(40, 25));
    await gesture.up();
    await t.pump();
    final stopped = d.camera;
    expect((stopped - moving).distance, greaterThan(10));
    await t.pump(const Duration(seconds: 1));
    expect(d.camera, stopped);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets(
    'cross lecture citation reuses excerpt; returning to history preserves edits and the unsent draft',
    (t) async {
      final api = NavigationApi();
      final key = await fixture.open(t, api);
      await fixture.openHistory(t);
      await t.pumpAndSettle();
      final d = key.currentState!.document!;
      final start = d.camera;
      final zoom = d.zoom;
      await follow(t, 1);
      await t.pumpAndSettle();
      expect(
        d.cards.where((c) => c.originalPath == evidence(1)['path']),
        hasLength(1),
      );
      final first = d.cards.where((c) => c.type == 'markdown').single;
      expect(first.sourceLectureId, 'lecture-1');
      final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
      final screen = origin + first.rect.center * d.zoom + d.camera;
      expect(t.getRect(find.byKey(const ValueKey('study-input'))).contains(screen), isTrue);
      expect(key.currentState!.returnFromSource(), isTrue);
      await t.pumpAndSettle();
      await follow(t, 2);
      await t.pumpAndSettle();
      first.text = 'User edit while viewing another source';
      expect(key.currentState!.returnFromSource(), isTrue);
      await t.pumpAndSettle();
      expect((d.camera - start).distance, lessThan(1));
      expect(d.zoom, closeTo(zoom, .001));
      expect(d.cards.where((c) => c.type == 'markdown'), hasLength(2));
      expect(first.text, 'User edit while viewing another source');
      expect(
        find.widgetWithText(SelectableText, 'still here'),
        findsOneWidget,
      );
      await follow(t, 1);
      await t.pumpAndSettle();
      expect(
        d.cards.where((c) => c.originalPath == evidence(1)['path']),
        hasLength(1),
      );
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );
  testWidgets(
    'failed resolution keeps camera and duplicate clicks share one import',
    (t) async {
      final api = NavigationApi()..unavailable = true;
      final key = await fixture.open(t, api);
      await fixture.openHistory(t);
      await t.pumpAndSettle();
      final d = key.currentState!.document!,
          before = key.currentState!.document!.camera;
      await follow(t, 1);
      await t.pumpAndSettle();
      expect(d.camera, before);
      expect(d.cards, isEmpty);
      api.unavailable = false;
      api.gate = Completer<void>();
      await follow(t, 1);
      await t.pump();
      await follow(t, 1);
      await t.pump();
      expect(api.resolves, 2);
      api.gate!.complete();
      await t.pumpAndSettle();
      expect(d.cards.where((c) => c.type == 'markdown'), hasLength(1));
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );
}
