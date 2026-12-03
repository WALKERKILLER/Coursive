import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coursive/core/api.dart' show ApiError;
import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/l10n/l10n.dart';
import 'study_canvas_ui_test.dart' as fixture;
import 'study_handwriting_test.dart' show sheet, stroke;

class _LessonApi extends fixture.FixtureApi {
  _LessonApi(super.doc);

  static final noteId = 'lesson-${'a' * 32}';
  int lessonCalls = 0;
  bool missingNote = false;
  String body = '## Registers\n\nPreserve register state.';
  final edits = <List<String>>[];

  @override
  Future<dynamic> post(String path, [Object? input, Duration? timeout]) async {
    if (path.endsWith('/study')) {
      lessonCalls++;
      return {};
    }
    return super.post(path, input, timeout);
  }

  @override
  Future<Map> readCanvasCardNote(String id, String card) async {
    expect([id, card], ['lec:fixture', 'handout']);
    if (missingNote) throw ApiError(404, 'Note unavailable');
    return {'id': noteId, 'body': body};
  }

  @override
  Future<Map> saveCanvasCardNote(
    String id,
    String card,
    String documentId,
    String baseBody,
    String nextBody,
  ) async {
    expect(baseBody, body);
    edits.add([id, card, documentId]);
    body = nextBody;
    return {'id': documentId, 'body': body};
  }
}

void main() {
  testWidgets(
    'old lesson notes open and edit as Markdown without starting a lesson',
    (t) async {
      final doc = sheet();
      doc.cards.add(
        StudyCard(
          id: 'handout',
          type: 'markdown',
          generation: 'lesson-note',
          documentId: _LessonApi.noteId,
          layer: 'main',
          rect: const Rect.fromLTWH(240, 200, 530, 400),
          title: 'Handout',
        ),
      );
      final ink = StudyStroke(
        id: 'ink',
        layer: 'main',
        anchor: 'handout',
        color: 0xff26354a,
        width: 3,
        points: stroke('ink').points,
      );
      doc.strokes.add(ink);
      final api = _LessonApi(doc.json());
      final key = await fixture.open(t, api);
      expect(api.lessonCalls, 0);
      final card = key.currentState!.document!.cards.single;
      expect(card.text, api.body);
      expect(
        find.text('Preserve register state.', findRichText: true),
        findsWidgets,
      );

      await t.tap(find.byIcon(Icons.more_horiz_rounded).first);
      await t.pumpAndSettle();
      await t.tap(find.text(l10n.studyEditMarkdown));
      await t.pumpAndSettle();
      final editor = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(t.widget<TextField>(editor).controller!.text, api.body);
      await t.enterText(editor, 'Updated handout.');
      await t.tap(find.text(l10n.commonSave).last);
      await t.pumpAndSettle();
      expect(api.edits.single, ['lec:fixture', 'handout', _LessonApi.noteId]);
      expect(api.body, 'Updated handout.');
      expect(await key.currentState!.flush(), isTrue);
      final saved = StudyDocument.fromJson(api.doc);
      expect(saved.cards.single.documentId, _LessonApi.noteId);
      expect(saved.cards.single.lessonNote, isTrue);
      expect(saved.cards.single.text, api.body);
      expect(saved.strokes.single.json(), ink.json());
      expect(api.lessonCalls, 0);
    },
  );
  testWidgets(
    'a historical lesson keeps its embedded body when the external note is missing',
    (t) async {
      final doc = sheet();
      doc.cards.add(
        StudyCard(
          id: 'handout',
          type: 'markdown',
          generation: 'lesson-note',
          documentId: _LessonApi.noteId,
          layer: 'main',
          title: 'Handout',
          rect: const Rect.fromLTWH(240, 200, 530, 400),
          text: 'Archived body.',
        ),
      );
      final api = _LessonApi(doc.json())..missingNote = true;
      final key = await fixture.open(t, api);
      expect(key.currentState!.document!.cards.single.text, 'Archived body.');
      expect(find.text('Archived body.', findRichText: true), findsWidgets);
      expect(api.edits, isEmpty);
      expect(api.lessonCalls, 0);
    },
  );
}
