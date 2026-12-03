import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/features/study_canvas/study_pdf_column.dart';
import 'package:coursive/l10n/l10n.dart';
import 'study_canvas_ui_test.dart' as fixture;

StudyCard pdf() => StudyCard(
  id: 'pdf',
  type: 'pdf',
  layer: 'main',
  rect: const Rect.fromLTWH(40, 180, 600, 472),
  title: '操作系统课件.pdf',
  page: 2,
  pageCount: 3,
  pageAspect: 1.5,
  source: 'study-assets/book/source.pdf',
  path: 'study-assets/book/page-2.png',
);
Map page(int n) => {
  'file': 'study-assets/book/page-$n.png',
  'width': 1200,
  'height': 800,
  'text': 'Page $n',
  'boxes': [],
};
StudyStroke ink(String anchor, int page, Offset point) => StudyStroke(
  id: studyId(),
  layer: 'main',
  anchor: anchor,
  page: page,
  points: [InkPoint(point, .7)],
  color: 0xff000000,
  width: 3,
);

class PDFApi extends fixture.FixtureApi {
  PDFApi(super.doc);
  int? fail;
  @override
  Future<dynamic> canvasPdfPage(String id, String source, int number) async {
    if (number == fail) throw StateError('temporary renderer failure');
    return page(number);
  }
}

void main() {
  testWidgets('a stroke keeps the PDF page and layer where the pen landed', (t) async {
    final original = StudyDocument()
      ..cards.add(pdf())
      ..layers.add(StudyLayer('other', 'Other'));
    final key = await fixture.open(t, PDFApi(original.json()));
    await t.tap(find.byKey(const ValueKey('study-tool-pen')));
    await t.pumpAndSettle();
    final doc = key.currentState!.document!, card = doc.cards.single;
    final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
    final start = origin + doc.camera + card.rect.center * doc.zoom;
    final pen = await t.startGesture(start, kind: ui.PointerDeviceKind.stylus);
    await pen.moveBy(const Offset(35, 0));
    card.page = 3;
    doc.activeLayer = 'other';
    await pen.moveBy(const Offset(70, 5));
    await pen.up();
    await t.pumpAndSettle();
    final stored = StudyDocument.fromJson(doc.json()).strokes;
    expect(stored, isNotEmpty);
    expect(stored.every((s) => s.anchor == card.id && s.page == 2 && s.layer == 'main'), isTrue);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  test(
    'erasing legacy PDF ink keeps pressure after rotation, save and undo',
    () {
      final doc = StudyDocument(), card = pdf()..rotation = .6;
      doc.cards.add(card);
      final paper = StudyPDFPaper(card, 1.5).rect;
      Offset world(double x) => card.mapWorld(
        Offset(paper.left + x * paper.width, paper.center.dy),
        card.rotation,
      );
      final source = StudyStroke(
        id: 'pressure-ramp',
        layer: 'main',
        anchor: card.id,
        page: 2,
        color: 0xff000000,
        width: 3,
        points: [InkPoint(world(.1), .1), InkPoint(world(.9), .9)],
      );
      doc.strokes.add(source);
      doc.erasePDFInk(
        card,
        2,
        1.5,
        [const Offset(.5, .5)],
        const Size(600, 400),
        12,
        'partial',
      );
      final restored = StudyDocument.fromJson(doc.json()).strokes;
      expect(restored, hasLength(2));
      for (final fragment in restored) {
        expect(fragment.anchor, card.id);
        expect(fragment.page, 2);
        for (final sample in fragment.points) {
          final x = (card.contentPoint(sample.p).dx - paper.left) / paper.width;
          expect(sample.pressure, closeTo(x, .000001));
        }
      }
      doc.undo();
      expect(doc.strokes.single.json(), source.json());
    },
  );
  test('rotated PDF pages keep ink on the same printed point through a split and fold', () {
    final doc = StudyDocument(), root = pdf();
    doc.cards.add(root);
    final original = ink(root.id, 2, const Offset(190, 316));
    doc.strokes.add(original);
    doc.rotateSelection({root.id}, {}, root.rect.center);
    doc.rotateSelection({root.id}, {}, root.rect.center, radians: .42);
    final rotated = doc.strokes.single;
    doc.beginPDFColumn(root);
    doc.appendPDFPage(root, 2, page(2));
    final split = doc.pdfPages(root.id).single;
    final expected = split.rect.topLeft +
        Offset(split.rect.width * .25, 36 + (split.rect.height - 36) * .25);
    expect((doc.strokes.single.points.single.p - expected).distance, lessThan(.000001));
    doc.rotateSelection({split.id}, {}, split.rect.center, radians: -.61);
    final reopened = StudyDocument.fromJson(doc.json());
    reopened.collapsePDFColumn(root.id);
    final restored = StudyDocument.fromJson(reopened.json()).strokes.single;
    expect((restored.points.single.p - rotated.points.single.p).distance, lessThan(.000001));
    expect(restored.points.single.pressure, rotated.points.single.pressure);
    expect(restored.width, closeTo(rotated.width, .000001));
    expect((restored.id, restored.anchor, restored.page), (original.id, root.id, 2));
  });

  test('folding a PDF retargets page links and preserves styles and proposal IDs', () {
    final doc = StudyDocument(), root = pdf();
    doc.cards.add(root);
    doc.beginPDFColumn(root);
    doc.appendPDFPage(root, 2, page(2));
    final split = doc.pdfPages(root.id).single;
    for (final id in ['a', 'b']) {
      doc.cards.add(StudyCard(id: id, type: 'markdown', layer: 'main', rect: root.rect));
    }
    final link = StudyConnection('outside', 'a', 'b', 'related',
        commitId: 'proposal', fromEdge: StudyCardEdge.right, toEdge: StudyCardEdge.bottom,
        color: 0xff125688, direction: 'both', showLabel: true);
    final fromPage = StudyConnection.fromJson({...link.json(), 'id': 'page-link', 'from': split.id});
    doc.connections.addAll([link, fromPage, StudyConnection('within', split.id, root.id, '')]);
    doc.collapsePDFColumn(root.id);
    final saved = StudyDocument.fromJson(doc.json()).connections;
    expect(saved.map((link) => link.json()), [link.json(), {...fromPage.json(), 'from': root.id}]);
  });

  test('page ink survives column expansion, new writing, movement, collapse and reopening', () {
    final d = StudyDocument();
    final root = pdf();
    d.cards.add(root);
    final original = ink(root.id, 2, const Offset(140, 316));
    d.strokes.add(original);
    d.beginPDFColumn(root);
    for (var n = 1; n <= 3; n++) {
      d.appendPDFPage(root, n, page(n));
    }
    final pages = d.pdfPages(root.id);
    expect(pages.map((c) => c.page), [1, 2, 3]);
    expect(pages.every((c) => c.rect.left == root.rect.left), true);
    expect(pages[1].rect.top, greaterThan(pages[0].rect.bottom));
    expect(d.strokes.single.anchor, pages[1].id);
    expect(d.strokes.single.id, original.id);
    final added = ink(
      pages[2].id,
      0,
      pages[2].rect.topLeft + const Offset(100, 120),
    );
    d.addStroke(added);
    d.transformCards(
      {pages[2].id},
      pages[2].rect,
      pages[2].rect.shift(const Offset(100, 50)),
    );
    final reopened = StudyDocument.fromJson(d.json());
    reopened.collapsePDFColumn(root.id);
    expect(reopened.cards.length, 1);
    expect(reopened.strokes.map((s) => s.page), [2, 3]);
    expect(reopened.strokes.every((s) => s.anchor == root.id), true);
    expect(
      (reopened.strokes.first.points.first.p - original.points.first.p)
          .distance,
      lessThan(.001),
    );
    final saved = StudyDocument.fromJson(reopened.json());
    final again = saved.cards.single;
    saved.beginPDFColumn(again);
    for (var n = 1; n <= 3; n++) {
      saved.appendPDFPage(again, n, page(n));
    }
    expect(saved.strokes.map((s) => s.id), [original.id, added.id]);
    expect(saved.strokes.every(saved.strokeVisible), true);
  });

  test(
    'partial expansion resumes without duplicate pages and respects locked ink',
    () {
      final d = StudyDocument();
      final root = pdf();
      d.cards.add(root);
      d.beginPDFColumn(root);
      d.appendPDFPage(root, 1, page(1));
      final reopened = StudyDocument.fromJson(d.json());
      final r = reopened.cards.first;
      reopened.beginPDFColumn(r);
      reopened.appendPDFPage(r, 1, page(1));
      reopened.appendPDFPage(r, 2, page(2));
      reopened.appendPDFPage(r, 3, page(3));
      expect(reopened.pdfPages(r.id).length, 3);
      reopened.layers.add(StudyLayer('locked', '锁定批注', locked: true));
      final s = ink(
        reopened.pdfPages(r.id).first.id,
        1,
        const Offset(100, 350),
      );
      reopened.strokes.add(
        StudyStroke(
          id: s.id,
          layer: 'locked',
          anchor: s.anchor,
          page: 1,
          points: s.points,
          color: s.color,
          width: s.width,
        ),
      );
      final before = reopened.json();
      expect(() => reopened.collapsePDFColumn(r.id), throwsFormatException);
      expect(reopened.json(), before);
    },
  );

  testWidgets(
    'expand directly on canvas, write on a later page and save its binding',
    (t) async {
      final d = StudyDocument()..cards.add(pdf());
      final api = PDFApi(d.json());
      final key = await fixture.open(t, api);
      await t.tap(find.byTooltip('在画布展开为一列'));
      await t.pumpAndSettle();
      final state = key.currentState!;
      final doc = state.document!;
      expect(find.byType(Dialog), findsNothing);
      expect(doc.pdfPages('pdf').length, 3);
      await t.tap(find.byKey(const ValueKey('study-tool-pen')));
      await t.pumpAndSettle();
      final target = doc.pdfPages('pdf')[1];
      final point =
          t.getTopLeft(find.byKey(const ValueKey('study-input'))) +
          doc.camera +
          (target.rect.topLeft + const Offset(120, 130)) * doc.zoom;
      await t.dragFrom(
        point,
        const Offset(50, 25),
        kind: ui.PointerDeviceKind.stylus,
      );
      await t.pumpAndSettle();
      await state.flush();
      final saved = StudyDocument.fromJson(api.doc);
      expect(saved.strokes.where((s) => s.anchor == target.id), isNotEmpty);
      expect(saved.pdfPages('pdf').length, 3);
      final written = saved.strokes.where((s) => s.anchor == target.id).map((s) => s.json()).toList();
      final rootMenu = find.descendant(
        of: find.byKey(const ValueKey('study-card/pdf')),
        matching: find.byIcon(Icons.more_horiz_rounded),
      );
      await t.tap(rootMenu);
      await t.pumpAndSettle();
      await t.tap(find.text(l10n.studyCardDelete));
      await t.pumpAndSettle();
      expect(await state.flush(), isTrue);
      final detached = StudyDocument.fromJson(api.doc);
      expect(detached.cards, hasLength(3));
      expect(detached.cards.every((c) => c.pageOnly && c.pdfColumn.isEmpty), isTrue);
      expect(detached.cards.singleWhere((c) => c.id == target.id).page, 2);
      expect(detached.strokes.where((s) => s.anchor == target.id).map((s) => s.json()), written);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'failed conversion retains saved pages and retries missing pages',
    (t) async {
      final api = PDFApi((StudyDocument()..cards.add(pdf())).json())..fail = 2;
      final key = await fixture.open(t, api);
      await t.tap(find.byTooltip('在画布展开为一列'));
      await t.pumpAndSettle();
      expect(StudyDocument.fromJson(api.doc).pdfPages('pdf').length, 1);
      api.fail = null;
      await t.tap(find.byTooltip('继续展开整列'));
      await t.pumpAndSettle();
      expect(key.currentState!.document!.pdfPages('pdf').length, 3);
      expect(StudyDocument.fromJson(api.doc).pdfPages('pdf').length, 3);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );
}
