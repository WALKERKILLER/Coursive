import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/gpt_markdown.dart' show LinkTextSpan;

import 'package:coursive/core/api.dart' show ApiError;
import 'package:coursive/features/study_canvas/study_card_notes.dart';
import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/widgets/coursive_markdown.dart';
import 'package:coursive/l10n/l10n.dart';
import 'study_canvas_ui_test.dart' as fixture;
import 'study_handwriting_test.dart' show close, sheet;
import 'study_pdf_column_test.dart' as pdf;

const line = 'process and process';
StudyCard imported([String source = 'assets/source.MARKDOWN']) => StudyCard(
  id: 'md',
  type: 'text',
  layer: 'main',
  source: source,
  title: '复习资料',
  rect: const Rect.fromLTWH(240, 200, 530, 400),
  text:
      '# CPU\n\n**process** and process\n\n${List.filled(18, '阅读下一段').join('\n\n')}',
);

Future<void> selectWord(WidgetTester t, int from, int to, {int occurrence = 0}) async {
  final paragraph = t.renderObject<RenderParagraph>(
    find
        .byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == line)
        .at(occurrence),
  );
  final rect = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: from, extentOffset: to),
  );
  final start = paragraph.localToGlobal(
    rect.first.toRect().centerLeft + const Offset(.2, 0),
  );
  final end = paragraph.localToGlobal(
    rect.last.toRect().centerRight - const Offset(.2, 0),
  );
  final pointer = await t.startGesture(start, kind: ui.PointerDeviceKind.mouse);
  await pointer.moveTo(Offset.lerp(start, end, .5)!);
  await t.pump();
  await pointer.moveTo(end);
  await pointer.up();
  await t.pumpAndSettle();
}

class _AsideApi extends fixture.FixtureApi {
  _AsideApi(super.doc);
  Completer<Map>? pendingAnswer;
  @override
  Future<dynamic> studyContext(String id, Map<String, dynamic> query) async {
    final result = await super.studyContext(id, query) as Map;
    if ((query['objects'] as List?)?.contains('md') == true) {
      (result['sources'] as List).single['anchor'] = {'object_id': 'md'};
    }
    if ((query['objects'] as List?)?.contains('annotation') == true) {
      (result['sources'] as List).single['anchor'] = {
        'id': 'object-annotation', 'kind': 'text', 'object_id': 'annotation',
        'workspace_id': 'fixture', 'fingerprint': 'original-note',
      };
    }
    return result;
  }

  @override
  Future<dynamic> canvasRun(String id) async => pendingAnswer?.future ?? {
    'state': 'done',
    'answer': '旁问回答：${request!['question']}',
    'context_key': 'test',
  };
}

class _CardNoteApi extends fixture.FixtureApi {
  _CardNoteApi(super.doc);
  String body = imported().text;
  Completer<Map>? nextNoteRead;
  final edits = <List<String>>[];

  @override
  Future<Map> readCanvasCardNote(String id, String card) async {
    expect([id, card], ['lec:fixture', 'md']);
    final read = nextNoteRead;
    nextNoteRead = null;
    return read == null ? {'id':'source-note', 'body':body} : read.future;
  }

  @override
  Future<Map> saveCanvasCardNote(String id, String card, String documentId,
      String baseBody, String nextBody) async {
    expect(baseBody, body);
    edits.add([id, card, documentId, baseBody, nextBody]);
    body = nextBody;
    return {'id': documentId, 'body': body};
  }
}

Finder annotationInput() => find.descendant(
  of: find.byType(TextFormField),
  matching: find.byType(TextField),
);
void main() {
  test('text selection fingerprints match the UTF-8 FNV-1a representation', () {
    expect(studyTextFingerprint('a'), 'af63dc4c8601ec8c');
  });

  testWidgets('a folded aside finishes its pending answer without resizing or losing its sources', (t) async {
    final api = _AsideApi((sheet()..cards.add(imported())).json());
    final key = await fixture.open(t, api);
    await selectWord(t, 0, 7);
    await t.tap(find.text(l10n.studyHandoutAside));
    await t.pumpAndSettle();
    final card = key.currentState!.document!.cards.singleWhere((c) => c.passageAside);
    final frame = find.byKey(ValueKey('study-card/${card.id}'));
    Finder within(Finder f) => find.descendant(of: frame, matching: f);
    final answer = api.pendingAnswer = Completer<Map>();
    await t.enterText(within(find.byType(TextField)), 'Explain this process');
    await t.tap(within(find.byTooltip('发送')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 800));
    expect(api.request?['question'], 'Explain this process');
    await t.tap(within(find.byTooltip(l10n.studyCardCollapse)));
    await t.pump();
    final folded = card.rect;
    expect(folded.height, 40);
    expect(within(find.byType(TextField)), findsNothing);
    final raw = card.json();
    answer.complete({'state': 'done', 'answer': List.filled(45, 'Long answer.').join('\n'), 'context_key': 'ready'});
    await t.pumpAndSettle();
    expect(card.rect, folded);
    expect(card.json(), raw);
    expect(api.conversations[card.conversationId]?['turns'].single['state'], 'done');
    await t.tap(within(find.byTooltip(l10n.studyCardExpand)));
    await t.pumpAndSettle();
    expect(card.rect.height, inInclusiveRange(300, 440));
    expect(card.sources.single.quote, 'process');
    expect(within(find.byType(TextField)), findsOneWidget);
    await close(t);
  });

  for (final legacyFold in [false, true]) {
    testWidgets('folding and fitting short annotations preserve shared geometry (legacy fold $legacyFold)', (t) async {
      final note = StudyCard(
        id: 'short-note', type: 'text', generation: 'markdown-annotation',
        title: 'Memo', layer: 'main', text: 'One line',
        rect: Rect.fromLTWH(190, 180, 410, legacyFold ? 60 : 350),
        collapsed: legacyFold, expandedH: legacyFold ? 350 : 0,
      );
      final board = sheet()..cards.add(note);
      final raw = note.json();
      final api = _AsideApi(board.json());
      final state = (await fixture.open(t, api)).currentState!;
      final doc = state.document!;
      final card = doc.cards.singleWhere((c) => c.id == note.id);
      final frame = find.byKey(ValueKey('study-card/${note.id}'));
      Finder action(String name) => find.descendant(of: frame, matching: find.byTooltip(name));
      if (legacyFold) {
        expect(card.rect.size.height, 40);
        await t.tap(action(l10n.studyCardExpand));
        await t.pumpAndSettle();
        expect(card.rect.size, const Size(410, 350));
      } else {
        expect(card.rect.height, inInclusiveRange(60, 119));
      }
      expect(card.rect.topLeft, note.rect.topLeft);
      expect(card.json(), raw);
      await t.tap(action(l10n.studyCardCollapse));
      await t.pumpAndSettle();
      expect(card.rect.width, lessThan(300));
      expect(card.rect.height, 40);
      expect(card.rect.topLeft, note.rect.topLeft);
      expect(await state.flush(), isTrue);
      expect(api.viewport!['collapsed_ids'], contains(note.id));
      expect(doc.edit, 0);
      doc.cards.add(StudyCard(id:'unrelated', type:'text', layer:'main', rect:const Rect.fromLTWH(80, 500, 220, 100)));
      doc.changed();
      expect(await state.flush(), isTrue);
      expect((api.doc['objects'] as List).singleWhere((c) => c['id'] == note.id), raw);
      await close(t);
      final reopened = (await fixture.open(t, api)).currentState!.document!;
      final restored = reopened.cards.singleWhere((c) => c.id == note.id);
      expect(restored.collapsed, isTrue);
      expect(restored.rect, card.rect);
      await t.tap(action(l10n.studyCardExpand));
      await t.pumpAndSettle();
      expect(restored.rect.width, note.rect.width);
      expect(restored.json(), raw);
      await close(t);
    });
  }

  testWidgets('an expanded handout anchors the aside to the selected heading occurrence', (t) async {
    final card = imported()..text = '# First\n\n$line\n\n## Second\n\n$line';
    final api = _AsideApi((sheet()..cards.add(card)).json());
    final key = await fixture.open(t, api);
    await t.tap(find.byTooltip(l10n.studyOpenMaterial));
    await t.pumpAndSettle();
    await selectWord(t, 12, 19, occurrence: 1);
    await t.tap(find.text(l10n.studyHandoutAside));
    await t.pumpAndSettle();
    final aside = key.currentState!.document!.cards.singleWhere((c) => c.passageAside);
    final anchor = aside.sources.single;
    expect(anchor.start, card.text.lastIndexOf('process'));
    expect(anchor.end, anchor.start + 7);
    expect(anchor.fingerprint, 'source-${studyTextFingerprint(card.text)}');
    expect(find.widgetWithText(AppBar, card.title), findsOneWidget);
    await close(t);
  });

  for (final remoteEdit in [false, true]) {
    testWidgets('linked Markdown checks its original body after a canvas reload (remote edit $remoteEdit)', (t) async {
      final card = imported('')..generation = 'linked-note'..documentId = 'source-note';
      final api = _CardNoteApi((sheet()..cards.add(card)).json());
      final key = await fixture.open(t, api);
      final before = key.currentState!.document!.cards.single;
      await t.tap(find.byIcon(Icons.more_horiz_rounded).first);
      await t.pumpAndSettle();
      await t.tap(find.text(l10n.studyEditMarkdown));
      await t.pumpAndSettle();
      final input = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
      await t.enterText(input, 'local changes');
      if (remoteEdit) api.body = 'remote changes';
      api.doc = {...api.doc, 'revision': 7, 'base_hash': 'remote-7'};
      api.syncEvents.add({'type': 'sync_done', 'data': {'downloaded': 1}});
      await t.pumpAndSettle();
      final live = key.currentState!.document!.cards.single;
      expect(live, isNot(same(before)));
      await t.tap(find.text(l10n.commonSave).last);
      await t.pumpAndSettle();
      expect(api.edits.length, remoteEdit ? 0 : 1);
      expect(live.text, remoteEdit ? 'remote changes' : 'local changes');
      expect(api.body, live.text);
      await close(t);
    });
  }

  testWidgets('a standalone notebook keeps a selected passage and its answer on the same canvas', (t) async {
    const notebook = '0123456789abcdef0123456789abcdef';
    final api = _AsideApi((sheet()..cards.add(imported())).json());
    final key = await fixture.open(t, api, notebook: notebook);
    await t.tap(find.byKey(const ValueKey('study-tool-select')));
    await t.pumpAndSettle();
    await selectWord(t, 12, 19);
    await t.tap(find.text(l10n.studyHandoutAside));
    await t.pumpAndSettle();
    final card = key.currentState!.document!.cards.singleWhere((c) => c.passageAside);
    final anchor = card.sources.single;
    expect(anchor.workspaceId, 'nb:$notebook');
    expect(anchor.objectId, 'md');
    expect(anchor.start, imported().text.lastIndexOf('process'));
    expect(api.request, isNull);
    final frame = find.byKey(ValueKey('study-card/${card.id}'));
    await t.enterText(find.descendant(of: frame, matching: find.byType(TextField)), 'Explain this occurrence');
    await t.tap(find.descendant(of: frame, matching: find.byTooltip(l10n.studySend)));
    await t.pumpAndSettle();
    expect(api.request?['canvas_id'], 'nb:$notebook');
    expect(api.request?.containsKey('lecture_id'), isFalse);
    expect(api.request?['selection']['selection'], {'object_id': 'md', 'start': anchor.start, 'end': anchor.end});
    expect(await key.currentState!.flush(), isTrue);
    await close(t);
    await fixture.open(t, api, notebook: notebook);
    expect(find.descendant(of: frame, matching: find.textContaining('旁问回答', findRichText: true)), findsWidgets);
    expect(api.conversations[card.conversationId]?['turns'], hasLength(1));
    await close(t);
  });

  testWidgets('linked Markdown reads and edits the scoped note and ignores late refreshes', (t) async {
    final card = imported('')..generation = 'linked-note'..documentId = 'source-note';
    final api = _CardNoteApi((sheet()..cards.add(card)).json());
    final pending = Completer<Map>();
    api.nextNoteRead = pending;
    final key = await fixture.open(t, api);
    final current = key.currentState!.document!.cards.single;
    expect(current.text, isEmpty);
    void changed() => api.syncEvents.add({
      'type': 'notes_changed', 'data': {'id':'source-note'},
    });
    changed();
    await t.pumpAndSettle();
    expect(current.text, api.body);
    pending.complete({'id':'source-note', 'body':'stale'});
    await t.pumpAndSettle();
    expect(current.text, api.body);
    await t.tap(find.byIcon(Icons.more_horiz_rounded).first);
    await t.pumpAndSettle();
    await t.tap(find.text(l10n.studyEditMarkdown));
    await t.pumpAndSettle();
    final editor = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    final original = api.body;
    expect(t.widget<TextField>(editor).controller!.text, original);
    await t.enterText(editor, 'new body');
    await t.tap(find.text('保存').last);
    await t.pumpAndSettle();
    expect(api.edits.single, ['lec:fixture','md','source-note',original,'new body']);
    expect(current.text, 'new body');
    expect(await key.currentState!.flush(), isTrue);
    expect(StudyDocument.fromJson(api.doc).cards.single.text, isEmpty);
    api.body = '';
    changed();
    await t.pumpAndSettle();
    expect(current.text, isEmpty);
    await close(t);
  });

  testWidgets('a late editor read cannot replace the newer linked note body', (t) async {
    final card = imported('')..generation = 'linked-note'..documentId = 'source-note';
    final api = _CardNoteApi((sheet()..cards.add(card)).json());
    final key = await fixture.open(t, api);
    final current = key.currentState!.document!.cards.single;
    await t.tap(find.byIcon(Icons.more_horiz_rounded).first);
    await t.pumpAndSettle();
    final old = Completer<Map>();
    api.nextNoteRead = old;
    await t.tap(find.text(l10n.studyEditMarkdown));
    await t.pumpAndSettle();
    expect(api.nextNoteRead, isNull);
    api.body = 'changed on another device';
    api.syncEvents.add({'type': 'notes_changed', 'data': {'id': 'source-note'}});
    await t.pumpAndSettle();
    expect(current.text, api.body);
    old.complete({'id': 'source-note', 'body': 'old editor response'});
    await t.pumpAndSettle();
    expect(current.text, api.body);
    expect(find.byType(AlertDialog), findsNothing);
    expect(api.edits, isEmpty);
    await close(t);
  });

  test('only a current background 404 clears a linked note', () async {
    final card = imported()..generation = 'linked-note'..documentId = 'source-note';
    final doc = sheet()..cards.add(card);
    final api = _CardNoteApi(doc.json());
    final notes = StudyCardNotes(api, 'lec:fixture', (d) => d == doc,
        (card, body) => card.text = body);
    final cached = card.text;
    final old = Completer<Map>();
    api.nextNoteRead = old;
    final stale = notes.refresh(doc);
    card.documentId = 'different-note';
    old.completeError(ApiError(404, 'not found'));
    await stale;
    expect(card.text, cached);

    card.documentId = 'source-note';
    final missing = Completer<Map>();
    api.nextNoteRead = missing;
    final editing = expectLater(notes.openEditor(doc, card), throwsA(isA<ApiError>()));
    missing.completeError(ApiError(404, 'not found'));
    await editing;
    expect(card.text, cached);
    final removed = Completer<Map>();
    api.nextNoteRead = removed;
    final refreshed = notes.refresh(doc);
    removed.completeError(ApiError(404, 'not found'));
    await refreshed;
    expect(card.text, isEmpty);
  });

  test('recognizes daemon asset suffix even after a title change', () {
    expect(imported('assets/source.md').readerCard, isTrue);
    expect(StudyCard.fromJson(imported().json()).markdownReader, isTrue);
    expect(imported('assets/source.txt').markdownReader, isFalse);
  });

  testWidgets(
    'the selected Markdown corner reflows text and independently grows the viewport',
    (t) async {
      final card = imported()..text = List.filled(70, 'lecture').join(' ');
      final api = fixture.FixtureApi((sheet()..cards.add(card)).json());
      final key = await fixture.open(t, api);
      final current = key.currentState!.document!.cards.single;
      final input = t.getTopLeft(find.byKey(const ValueKey('study-input')));
      await t.tapAt(input + current.rect.topLeft + const Offset(90, 18));
      await t.pumpAndSettle();
      final grip = find.byKey(const ValueKey('study-resize-handle-2'));
      RenderParagraph paragraph() => t.renderObject<RenderParagraph>(
        find
            .byWidgetPredicate(
              (w) =>
                  w is RichText &&
                  w.text.toPlainText().contains('lecture lecture'),
            )
            .first,
      );
      final previousHeight = paragraph().size.height, original = current.rect;
      await t.drag(grip, const Offset(160, 0));
      await t.pumpAndSettle();
      expect(current.rect.width, closeTo(original.width + 160, .01));
      expect(current.rect.height, original.height);
      expect(paragraph().size.height, lessThan(previousHeight));
      await t.drag(grip, const Offset(0, 80));
      await t.pumpAndSettle();
      expect(current.rect.height, closeTo(original.height + 80, .01));
      expect(current.rect.width, closeTo(original.width + 160, .01));
      expect(current.contentScale, 1);
      await key.currentState!.flush();
      expect(StudyDocument.fromJson(api.doc).cards.single.rect, current.rect);
      await close(t);
    },
  );

  testWidgets('a different annotation on each occurrence survives reopening', (
    t,
  ) async {
    final api = _AsideApi((sheet()..cards.add(imported())).json());
    final key = await fixture.open(t, api);
    final d = key.currentState!.document!;
    expect(find.byType(CoursiveMarkdown), findsOneWidget);
    Future<void> annotate(int from, String value) async {
      await selectWord(t, from, from + 7);
      await t.tap(find.text('加注释'));
      await t.pumpAndSettle();
      await t.enterText(annotationInput(), value);
      await t.tap(find.byTooltip('保存'));
      await t.pumpAndSettle();
    }

    await annotate(0, '进程');
    await annotate(12, '处理');
    final notes = d.cards.where((c) => c.generation == 'markdown-annotation');
    expect(notes.map((n) => n.text), ['进程', '处理']);
    expect(notes.map((n) => n.sources.single.id).toSet(), hasLength(2));
    expect(notes.every((n) => n.sources.single.quote == 'process'), isTrue);
    final raw = d.cards.first.text;
    expect(notes.map((n) => n.sources.single.start), [
      raw.indexOf('process'),
      raw.lastIndexOf('process'),
    ]);
    expect(raw, imported().text);
    await selectWord(t, 12, 19);
    await t.tap(find.text(l10n.studyEditMarkdown));
    await t.pumpAndSettle();
    final editor = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    final control = t.widget<TextField>(editor).controller!;
    expect(control.selection.textInside(control.text), 'process');
    await t.enterText(editor, '# 新标题\n\n$raw');
    await t.tap(find.text('保存').last);
    await t.pumpAndSettle();
    expect(d.cards.first.text, startsWith('# 新标题'));
    expect(
      notes.last.sources.single.start,
      d.cards.first.text.lastIndexOf('process'),
    );
    expect(await key.currentState!.flush(), isTrue);
    await close(t);
    final reopened = await fixture.open(t, api);
    await selectWord(t, 12, 19);
    await t.tap(find.text('编辑注释 · 处理'));
    await t.pumpAndSettle();
    final field = t.widget<TextField>(annotationInput());
    expect(field.controller!.text, '处理');
    await t.tap(find.byTooltip('保存'));
    await t.pumpAndSettle();
    await selectWord(t, 0, 7);
    await t.tap(find.text('旁问'));
    await t.pumpAndSettle();
    expect(
      t.widget<TextField>(find.byType(TextField).last).controller!.text,
      isEmpty,
    );
    expect(
      api.request,
      isNull,
      reason: 'opening an aside must not send a draft',
    );
    final aside = reopened.currentState!.document!.cards.last;
    expect(aside.passageAside, isTrue);
    expect(
      aside.sources.single.start,
      raw.indexOf('process') + '# 新标题\n\n'.length,
    );
    final frame = find.byKey(ValueKey('study-card/${aside.id}'));
    expect(frame, findsOneWidget);
    expect(
      find.descendant(of: frame, matching: find.text('所选原文')),
      findsNothing,
    );
    expect(
      find.descendant(of: frame, matching: find.text('全课程')),
      findsNothing,
    );
    expect(
      find.descendant(of: frame, matching: find.byTooltip('选择参考资料')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('study-ai-close')).hitTestable(),
      findsNothing,
    );
    final input = find.descendant(of: frame, matching: find.byType(TextField));
    await t.enterText(input, '进程是什么？');
    await t.tap(find.descendant(of: frame, matching: find.byTooltip('发送')));
    await t.pumpAndSettle();
    expect(api.request?['conversation_id'], aside.conversationId);
    expect(api.request?['question'], '进程是什么？');
    expect(api.request?['selection']['selection'], {
      'object_id': 'md',
      'start': aside.sources.single.start,
      'end': aside.sources.single.end,
    });
    expect(
      api.conversations[aside.conversationId]?['turns'].single['answer'],
      '旁问回答：进程是什么？',
    );
    await t.enterText(input, '我的旁问草稿');
    await t.pump(const Duration(seconds: 1));
    final before = aside.rect;
    await t.dragFrom(
      t.getTopLeft(frame) + const Offset(90, 18),
      const Offset(36, 42),
    );
    await t.pumpAndSettle();
    expect(aside.rect, before.shift(const Offset(36, 42)));
    expect(await reopened.currentState!.flush(), isTrue);
    await close(t);
    api.conversations[aside.conversationId]!['query'] = {
      'objects': <String>[],
      'selection': <String, dynamic>{},
    };
    final again = await fixture.open(t, api);
    final restored = again.currentState!.document!.cards.last;
    expect(restored.rect, aside.rect);
    expect(restored.conversationId, aside.conversationId);
    expect(t.widget<TextField>(input).controller!.text, '我的旁问草稿');
    await t.tap(find.descendant(of: frame, matching: find.byTooltip('返回原文')));
    await t.pumpAndSettle();
    await selectWord(t, 0, 7);
    await t.tap(find.text('打开旁问 1'));
    await t.pumpAndSettle();
    expect(
      again.currentState!.document!.cards.where((c) => c.passageAside),
      hasLength(1),
    );
    await t.tap(find.descendant(of: frame, matching: find.byTooltip('发送')));
    await t.pumpAndSettle();
    expect(api.request?['question'], '我的旁问草稿');
    expect(
      api.request?['selection']['selection']['start'],
      aside.sources.single.start,
    );
    expect(api.conversations[aside.conversationId]?['turns'], hasLength(2));
    await close(t);
  });

  testWidgets(
    'annotation header opens an unsent aside bound to the annotation',
    (t) async {
      final handout = imported();
      final firstWord = handout.text.indexOf('process');
      final note = StudyCard(
        id: 'annotation',
        type: 'text',
        layer: 'main',
        generation: 'markdown-annotation',
        title: '进程笔记',
        text: '进程',
        rect: const Rect.fromLTWH(240, 100, 410, 84),
        sources: [
          StudyAnchor(
            id: 'source-range',
            objectId: handout.id,
            kind: 'text',
            start: firstWord,
            end: firstWord + 7,
            quote: 'process',
          ),
        ],
      );
      final api = _AsideApi((sheet()..cards.addAll([handout, note])).json());
      final key = await fixture.open(t, api);
      final frame = find.byKey(const ValueKey('study-card/annotation'));
      Finder inCard(Finder matching) =>
          find.descendant(of: frame, matching: matching);
      for (final label in ['返回原文', '编辑注释', l10n.studyCardAsk, '更多']) {
        expect(inCard(find.byTooltip(label)), findsOneWidget);
      }
      expect(inCard(find.byIcon(Icons.notes_rounded)), findsNothing);
      expect(inCard(find.byIcon(Icons.drag_indicator_rounded)), findsNothing);

      final d = key.currentState!.document!;
      await t.tap(inCard(find.byTooltip(l10n.studyCardAsk)));
      await t.pumpAndSettle();
      final aside = d.cards.singleWhere((c) => c.passageAside);
      expect(aside.sources.single.objectId, 'annotation');
      expect(aside.sources.single.fingerprint, 'original-note');
      expect(api.conversations.keys, [aside.conversationId]);
      expect(find.byKey(const ValueKey('study-ai-close')), findsNothing);
      await key.currentState!.flush();
      final saved = StudyDocument.fromJson(api.doc).cards.singleWhere((c) => c.passageAside);
      expect(saved.sources.single.json(), aside.sources.single.json());
      expect(api.request, isNull);
      await close(t);
    },
  );

  testWidgets(
    'dashed Markdown links keep their action and ordinary strike-through',
    (t) async {
      final handout = imported()..text = '~~删去~~ [资料](https://example.test/)';
      await fixture.open(
        t,
        fixture.FixtureApi((sheet()..cards.add(handout)).json()),
      );
      final paragraph = t.renderObject<RenderParagraph>(
        find
            .byWidgetPredicate(
              (w) => w is RichText && w.text.toPlainText() == '删去 资料',
            )
            .first,
      );
      final spans = <TextSpan>[];
      paragraph.text.visitChildren((span) {
        if (span is TextSpan) spans.add(span);
        return true;
      });
      final strike = spans.firstWhere((span) => span.text == '删去');
      expect(strike.style?.decoration, TextDecoration.lineThrough);
      expect(strike.style?.decorationStyle, isNot(TextDecorationStyle.dashed));
      // The link container can own the decoration while the leaf owns text.
      LinkTextSpan? link;
      void findLink(InlineSpan span) {
        if (span is! TextSpan) return;
        if (span is LinkTextSpan) link = span;
        for (final child in span.children ?? const <InlineSpan>[]) {
          findLink(child);
        }
      }

      findLink(paragraph.text);
      expect(link?.style?.decorationStyle, TextDecorationStyle.dashed);
      expect(link?.onTap, isNotNull);
      await close(t);
    },
  );

  testWidgets(
    'saved marks follow each occurrence when Markdown wraps and a note is removed',
    (t) async {
      final handout = imported();
      final rawStart = handout.text.indexOf('process');
      final fingerprint = studyTextFingerprint(handout.text);
      StudyCard mark(String id, int offset, bool note) => StudyCard(
        id: id,
        type: note ? 'text' : 'conversation',
        layer: 'main',
        generation: note ? 'markdown-annotation' : 'markdown-aside',
        conversationId: note ? '' : id,
        rect: Rect.fromLTWH(note ? 800 : 1150, 200, 320, 200),
        sources: [
          StudyAnchor(
            id: 'md-0-$offset-${offset + 7}',
            objectId: handout.id,
            kind: 'text',
            fingerprint: note ? 'source-$fingerprint' : fingerprint,
            start: note ? rawStart : 0,
            end: note ? rawStart + 7 : 0,
            quote: 'process',
          ),
        ],
      );
      // The renderer includes the heading and its following newline and space
      // in the selectable offsets.
      final api = _AsideApi(
        (sheet()
              ..cards.addAll([
                handout,
                mark('n', 5, true),
                mark('a', 17, false),
              ]))
            .json(),
      );
      final key = await fixture.open(t, api);
      final source = find.byKey(const ValueKey('markdown/md/-1'));
      final overlay = find
          .descendant(
            of: source,
            matching: find.byWidgetPredicate(
              (w) => w is CustomPaint && w.foregroundPainter != null,
            ),
          )
          .first;
      final words = find
          .descendant(
            of: source,
            matching: find.byWidgetPredicate(
              (w) => w is RichText && w.text.toPlainText() == line,
            ),
          )
          .first;
      List<Rect> boxes(int start, int end) {
        final paragraph = t.renderObject<RenderParagraph>(words);
        final transform = paragraph.getTransformTo(t.renderObject(overlay));
        return paragraph
            .getBoxesForSelection(
              TextSelection(baseOffset: start, extentOffset: end),
            )
            .map((box) => MatrixUtils.transformRect(transform, box.toRect()))
            .toList();
      }

      (ui.Path, ui.Path) paths() {
        final canvas = TestRecordingCanvas();
        final box = t.renderObject<RenderBox>(overlay);
        t
            .widget<CustomPaint>(overlay)
            .foregroundPainter!
            .paint(canvas, box.size);
        final paths = canvas.invocations
            .where((call) => call.invocation.memberName == #drawPath)
            .map((call) => call.invocation.positionalArguments.first as ui.Path)
            .toList();
        return (paths[0], paths[1]);
      }

      void verifyMarks({required bool hasNote}) {
        final (highlight, dash) = paths();
        final annotation = boxes(0, 7).first;
        final aside = boxes(12, 19).first;
        expect(highlight.contains(annotation.center), hasNote);
        expect(highlight.contains(aside.center), isFalse);
        expect(dash.getBounds().left, closeTo(aside.left, .01));
        expect(dash.getBounds().top, closeTo(aside.bottom + 1, .01));
        expect(dash.computeMetrics().length, greaterThan(1));
      }

      verifyMarks(hasNote: true);
      final d = key.currentState!.document!;
      final sourceCard = d.cards.first;
      sourceCard.rect = Rect.fromLTWH(240, 200, 170, 400);
      d.changed();
      await t.pumpAndSettle();
      expect(boxes(12, 19).first.top, greaterThan(boxes(0, 7).first.top));
      verifyMarks(hasNote: true);
      await t.tap(find.byKey(const ValueKey('study-tool-pan')));
      await t.pumpAndSettle();
      verifyMarks(hasNote: true);
      d.cards.removeWhere((c) => c.id == 'n');
      d.changed();
      await t.pumpAndSettle();
      verifyMarks(hasNote: false);
      await close(t);
    },
  );

  testWidgets(
    'returning from a note centers and highlights its specific Markdown occurrence',
    (t) async {
      final source = imported()
        ..text = [
          line,
          ...List.filled(26, '阅读下一段'),
          line,
          ...List.filled(26, '继续阅读'),
        ].join('\n\n');
      final key = await fixture.open(
        t,
        fixture.FixtureApi((sheet()..cards.add(source)).json()),
      );
      final card = find.byKey(const ValueKey('study-card/md'));
      final scrollable = find
          .descendant(of: card, matching: find.byType(Scrollable))
          .first;
      ScrollPosition position() =>
          t.state<ScrollableState>(scrollable).position;
      final passages = find.byWidgetPredicate(
        (widget) => widget is RichText && widget.text.toPlainText() == line,
      );
      final paragraph = t.renderObject<RenderParagraph>(passages.last);
      final word = paragraph
          .getBoxesForSelection(
            const TextSelection(baseOffset: 12, extentOffset: 19),
          )
          .single
          .toRect();
      position().jumpTo(position().maxScrollExtent / 2);
      await t.pump();
      final start = paragraph.localToGlobal(
        word.centerLeft + const Offset(.2, 0),
      );
      final end = paragraph.localToGlobal(
        word.centerRight - const Offset(.2, 0),
      );
      final pointer = await t.startGesture(
        start,
        kind: ui.PointerDeviceKind.mouse,
      );
      await pointer.moveTo(Offset.lerp(start, end, .5)!);
      await t.pump();
      await pointer.moveTo(end);
      await pointer.up();
      await t.pumpAndSettle();
      await t.tap(find.text('加注释'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('保存'));
      await t.pumpAndSettle();
      final anchor = key.currentState!.document!.cards.last.sources.single;
      expect(anchor.start, source.text.lastIndexOf('process'));
      position().jumpTo(0);
      await t.tap(find.byKey(const ValueKey('study-tool-pan')));
      await t.pumpAndSettle();

      await t.tap(find.byTooltip('返回原文'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      expect(position().pixels, greaterThan(0));
      expect(find.text('返回原处'), findsNothing);
      final paint = find
          .descendant(
            of: find.byKey(const ValueKey('markdown/md/-1')),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is CustomPaint && widget.foregroundPainter != null,
            ),
          )
          .first;
      final layer = t.renderObject<RenderBox>(paint);
      final target = t.renderObject<RenderParagraph>(passages.last);
      final viewport = RenderAbstractViewport.of(target) as RenderBox;
      expect(
        target.localToGlobal(word.center, ancestor: viewport).dy,
        closeTo(viewport.size.height / 2, .75),
      );
      final targetRect = MatrixUtils.transformRect(
        target.getTransformTo(layer),
        word,
      );
      expect(
        paint,
        paints..rrect(
          rrect: RRect.fromRectAndRadius(
            targetRect.inflate(2),
            const Radius.circular(4),
          ),
        ),
      );
      await t.pumpAndSettle();
      await close(t);
    },
  );

  testWidgets(
    'passage selection offers only app actions and standard text actions',
    (t) async {
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.processText, (
        call,
      ) async {
        expect(call.method, 'ProcessText.queryTextActions');
        return {'com.example.search': '外部搜索', 'com.example.ask': '外部问答'};
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SystemChannels.processText,
          null,
        ),
      );
      final key = await fixture.open(
        t,
        fixture.FixtureApi((sheet()..cards.add(imported())).json()),
      );
      final paragraph = t.renderObject<RenderParagraph>(
        find
            .byWidgetPredicate(
              (w) => w is RichText && w.text.toPlainText() == line,
            )
            .first,
      );
      final word = paragraph.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 7),
      );
      if (defaultTargetPlatform == TargetPlatform.android) {
        await t.longPressAt(
          paragraph.localToGlobal(word.first.toRect().center),
        );
        await t.pumpAndSettle();
      } else {
        await selectWord(t, 0, 7);
      }
      final region = t.state<SelectableRegionState>(
        find.byType(SelectableRegion),
      );
      expect(
        region.contextMenuButtonItems.map((item) => item.label),
        containsAll(['外部搜索', '外部问答']),
      );
      final menu = t.widget<AdaptiveTextSelectionToolbar>(
        find.byType(AdaptiveTextSelectionToolbar),
      );
      expect(
        menu.buttonItems!
            .where((item) => item.type == ContextMenuButtonType.custom)
            .map((item) => item.label),
        ['加注释', '旁问', '编辑 Markdown'],
      );
      final expected = [
        ContextMenuButtonType.copy,
        ContextMenuButtonType.selectAll,
        if (defaultTargetPlatform == TargetPlatform.android)
          ContextMenuButtonType.share,
      ];
      expect(menu.buttonItems!.map((item) => item.type), containsAll(expected));
      await t.tap(find.text('加注释'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(annotationInput(), findsOneWidget);
      expect(
        key.currentState!.document!.cards.last.sources.single.quote,
        'process',
      );
      await t.tap(find.byTooltip('保存'));
      await t.pumpAndSettle();
      await close(t);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'a cross-format quotation stays readable without inventing a source offset',
    (t) async {
      final api = _AsideApi((sheet()..cards.add(imported())).json());
      final key = await fixture.open(t, api);
      await selectWord(t, 0, 11);
      await t.tap(find.text('加注释'));
      await t.pumpAndSettle();
      await t.enterText(annotationInput(), '跨格式的摘句');
      await t.tap(find.byTooltip('保存'));
      await t.pumpAndSettle();
      final a = key.currentState!.document!.cards.last.sources.single;
      expect(a.quote, 'process and');
      expect(a.start, 0);
      expect(a.end, 0);
      await selectWord(t, 0, 11);
      expect(find.text('编辑注释 · 跨格式的摘句'), findsOneWidget);
      await t.tap(find.text('旁问'));
      await t.pumpAndSettle();
      final aside = key.currentState!.document!.cards.last;
      final frame = find.byKey(ValueKey('study-card/${aside.id}'));
      final input = find.descendant(
        of: frame,
        matching: find.byType(TextField),
      );
      expect(t.widget<TextField>(input).controller!.text, isEmpty);
      expect(await key.currentState!.flush(), isTrue);
      await close(t);

      // The old generated draft is the only text we clear during migration.
      api.conversations[aside.conversationId]!['draft'] =
          '「process and」\n这段话在原文里是什么意思？';
      await fixture.open(t, api);
      expect(t.widget<TextField>(input).controller!.text, isEmpty);
      await t.enterText(input, '这是什么意思？');
      await t.tap(find.descendant(of: frame, matching: find.byTooltip('发送')));
      await t.pumpAndSettle();
      expect(api.request?['question'], '「process and」\n这是什么意思？');
      expect(
        api.conversations[aside.conversationId]?['turns'].single['question'],
        '这是什么意思？',
      );
      await close(t);
    },
  );

  for (final doc in ['markdown', 'pdf']) {
    testWidgets(
      'hand pans across $doc and arrow returns ownership to the reader',
      (t) async {
        final card = doc == 'pdf' ? pdf.pdf() : imported();
        final key = await fixture.open(
          t,
          pdf.PDFApi((sheet()..cards.add(card)).json()),
        );
        final d = key.currentState!.document!;
        final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
        final original = d.cards.single.rect;
        await t.tap(find.byKey(const ValueKey('study-tool-pan')));
        await t.pumpAndSettle();
        await t.dragFrom(origin + original.center, const Offset(65, 45));
        await t.pumpAndSettle();
        expect(d.camera, const Offset(65, 45));
        expect(d.cards.single.rect, original);
        await t.tap(find.byKey(const ValueKey('study-tool-select')));
        await t.pumpAndSettle();
        final where = origin + original.center + d.camera;
        await t.dragFrom(where, const Offset(0, -55));
        await t.pumpAndSettle();
        expect(d.camera, const Offset(65, 45));
        if (doc == 'markdown') {
          final scroller = find
              .descendant(
                of: find.byKey(const PageStorageKey('study-reader/md')),
                matching: find.byType(Scrollable),
              )
              .first;
          expect(
            t.state<ScrollableState>(scroller).position.pixels,
            greaterThan(0),
          );
        } else {
          await t.tap(find.byTooltip('下一页'));
          await t.pumpAndSettle();
          expect(d.cards.single.page, greaterThan(card.page));
        }
        expect(d.strokes, isEmpty);
        await close(t);
      },
    );
  }
}
