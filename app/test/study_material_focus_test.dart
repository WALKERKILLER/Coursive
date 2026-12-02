import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/features/study_canvas/study_document.dart';
import '../lib/features/study_canvas/study_live_card.dart';
import '../lib/l10n/l10n.dart';
import '../lib/widgets/md_reader.dart';
import 'study_canvas_ui_test.dart' as fixture;
import 'study_handwriting_test.dart' show close, sheet;

StudyCard sample(String type) => StudyCard(
  id: 'sample',
  type: type,
  title: 'Sample',
  layer: 'main',
  rect: const Rect.fromLTWH(200, 200, 600, 440),
);

void main() {
  testWidgets(
    'a plain note opens as Markdown, edits and returns to the same camera',
    (t) async {
      final card = sample('text')..text = '# Title\n\nOld passage';
      final key = await fixture.open(
        t,
        fixture.FixtureApi((sheet()..cards.add(card)).json()),
      );
      final doc = key.currentState!.document!;
      final camera = (doc.camera, doc.zoom);
      await t.tap(find.byTooltip(l10n.studyOpenMaterial));
      await t.pumpAndSettle();
      expect(find.byType(MarkdownReader), findsOneWidget);
      await t.tap(find.byTooltip(l10n.studyEditText));
      await t.pumpAndSettle();
      await t.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        '# Replacement',
      );
      await t.tap(find.text(l10n.commonSave));
      await t.pumpAndSettle();
      expect(doc.cards.single.text, '# Replacement');
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect((doc.camera, doc.zoom), camera);
      expect(doc.cards.single.generation, isEmpty);
      expect(doc.cards.single.type, 'text');
      await close(t);
    },
  );

  testWidgets(
    'focused exercise retains its answers, escaped table cells and code on edit',
    (t) async {
      final card = sample('practice')
        ..blocks = [
          StudyBlock(type: 'exercise', text: 'What?', answer: 'Expected'),
          StudyBlock(
            type: 'table',
            columns: ['A', 'B'],
            rows: [
              ['a\tb', 'line\nnext'],
            ],
          ),
          StudyBlock(type: 'code', language: 'go', text: 'func run() {}'),
        ]
        ..responses = {'0': 'Old answer'};
      final key = await fixture.open(
        t,
        fixture.FixtureApi((sheet()..cards.add(card)).json()),
      );
      final doc = key.currentState!.document!;
      await t.tap(find.byTooltip(l10n.studyOpenMaterial));
      await t.pumpAndSettle();
      expect(find.byType(DataTable, skipOffstage: false), findsOneWidget);
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        'Old answer',
      );
      await t.enterText(find.byType(TextField), 'New answer');
      await t.tap(find.byTooltip(l10n.commonEdit));
      await t.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await t.enterText(fields.first, 'Changed question');
      await t.enterText(fields.at(3), 'First\tB\na\\tb\tline\\nnext');
      await t.tap(find.text(l10n.commonSave));
      await t.pumpAndSettle();
      final result = doc.cards.single;
      expect(result.responses, {'0': 'New answer'});
      expect(result.blocks.first.text, 'Changed question');
      expect(result.blocks[1].columns, ['First', 'B']);
      expect(result.blocks[1].rows, card.blocks[1].rows);
      expect(result.blocks.last.json(), card.blocks.last.json());
      expect(result.type, 'practice');
      await t.tap(find.byTooltip(l10n.commonEdit));
      await t.pumpAndSettle();
      await t.enterText(fields.first, 'Stale edit');
      result.blocks.first.text = 'Elsewhere';
      doc.changed();
      await t.pump();
      await t.tap(find.text(l10n.commonSave));
      await t.pumpAndSettle();
      expect(result.blocks.first.text, 'Elsewhere');
      expect(fields, findsWidgets);
      await close(t);
    },
  );

  testWidgets(
    'opening a disabled plugin card shows a single fallback without changing its data',
    (t) async {
      final card = StudyCard.fromJson({
        ...sample('widget').json(),
        'widget': {
          'plugin_id': 'uninstalled',
          'object_type': 'lesson',
          'state': {'view_id': 'v'},
          'fallback': {'summary': 'Saved lesson'},
          'version': 1,
        },
      });
      final key = await fixture.open(
        t,
        fixture.FixtureApi((sheet()..cards.add(card)).json()),
      );
      final doc = key.currentState!.document!;
      final before = doc.cards.single.json();
      await t.tap(find.byTooltip(l10n.studyOpenMaterial));
      await t.pumpAndSettle();
      expect(find.text('Saved lesson'), findsOneWidget);
      expect(find.byType(StudyLiveCard, skipOffstage: false), findsOneWidget);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(doc.cards.single.json(), before);
      await close(t);
    },
  );
}
