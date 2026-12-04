import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/l10n/l10n.dart';

import 'support/study_canvas.dart' as fixture;
import 'support/study_ink.dart' show sheet;

class _PaperApi extends fixture.FixtureApi {
  _PaperApi(super.doc, {required this.stale});
  final bool stale;
  final calls = <int>[];
  @override
  Future<dynamic> studyPDFPage(String id, String source, int page) async {
    calls.add(page);
    return {
      'text': page == 2 ? 'Needle' : 'Intro',
      'file': 'page-$page.png',
      'width': 600,
      'height': 800,
      'boxes': [],
    };
  }

  @override
  Future<dynamic> studyContext(String id, Map<String, dynamic> query) async {
    expect(query['object_pages'], {'book': 2});
    expect(query['selection'], {'object_id': 'book', 'start': 0, 'end': 6});
    return {
      'sources': [
        {
          'anchor': {
            'id': 'object-book',
            'object_id': 'book',
            'kind': 'pdf',
            'page': 2,
            'start': 0,
            'end': 6,
            'quote': stale ? 'Edited' : 'Needle',
            'document_id': 'source.pdf',
          },
        },
      ],
    };
  }
}

void main() {
  for (final stale in [false, true]) {
    testWidgets(
      'PDF search opens the matching page and checks the selected excerpt against its source (stale $stale)',
      (t) async {
        final book = StudyCard(
          id: 'book',
          type: 'pdfdoc',
          layer: 'main',
          title: 'Lecture.pdf',
          source: 'source.pdf',
          pageCount: 2,
          page: 1,
          path: 'page-1.png',
          text: 'Intro',
          rect: const Rect.fromLTWH(280, 190, 570, 470),
        );
        final api = _PaperApi((sheet()..cards.add(book)).json(), stale: stale);
        final state = (await fixture.open(t, api)).currentState!;
        final doc = state.document!;
        await t.tap(find.byTooltip(l10n.studyOpenMaterial));
        await t.pumpAndSettle();
        expect(api.calls, isEmpty);
        await t.tap(find.byTooltip(l10n.studySearchPaper));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField), 'needle');
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
        expect(api.calls, [1, 2]);
        await t.tap(find.text('Needle'));
        await t.pumpAndSettle();
        expect(doc.cards.first.page, 2);
        await t.tap(find.byTooltip(l10n.studyPaperText));
        await t.pumpAndSettle();
        final text = find.byKey(const ValueKey('study-paper-text/2'));
        await t.longPress(text);
        await t.pumpAndSettle();
        await t.tap(find.widgetWithText(TextButton, l10n.studyExcerpt));
        await t.pumpAndSettle();
        if (stale) {
          expect(doc.cards.length, 1);
          expect(
            find.textContaining(l10n.studySelectionChanged),
            findsOneWidget,
          );
        } else {
          final excerpt = doc.cards.last;
          expect(excerpt.text, 'Needle');
          expect(excerpt.sources.single.page, 2);
          expect(excerpt.sources.single.documentId, 'source.pdf');
          doc.undo();
          expect(doc.cards, hasLength(1));
        }
        await fixture.close(t);
      },
    );
  }
}
