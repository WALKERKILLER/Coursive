import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:coursive/features/study_canvas/readers/pdf_selection.dart';
import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/study_canvas.dart' as fixture;
import 'support/study_ink.dart' show sheet;
import 'support/study_pdf.dart' as pdf;

const _boxes = [
  {'start': 0, 'end': 4, 'x': .2, 'y': .3, 'w': .2, 'h': .1},
  {'start': 5, 'end': 6, 'x': .5, 'y': .3, 'w': .1, 'h': .1},
];

class _Api extends pdf.PDFApi {
  _Api() : super((sheet()..cards.add(pdf.pdf())).json());
  bool stale = false, scan = false;
  String? replacement;
  int? returnedCount;
  @override
  Future<dynamic> studyPDFPage(String id, String source, int page) async => {
    ...pdf.page(page),
    'boxes': scan ? <dynamic>[] : _boxes,
    'count': returnedCount ?? 3,
    'text': scan ? '' : replacement ?? 'Page $page',
  };
  @override
  Future<dynamic> studyContext(String id, Map<String, dynamic> query) async {
    selection = query;
    return {
      'sources': [
        {
          'anchor': {
            'id': 'object-pdf',
            'kind': 'pdf',
            'objectId': 'pdf',
            'document_id': 'study-assets/book/source.pdf',
            'fingerprint': sha256.convert(utf8.encode('Page 2')).toString(),
            'page': 2,
            'start': 0,
            'end': 6,
            'quote': stale ? 'Edited' : 'Page 2',
          },
        },
      ],
    };
  }
}

Future<void> _select(WidgetTester t, {PointerDeviceKind kind=PointerDeviceKind.mouse}) async {
  final surface = find.byKey(const ValueKey('pdf-selection/pdf/2'));
  final box = t.renderObject<RenderBox>(surface);
  Offset at(double x) =>
      box.localToGlobal(Offset(x * box.size.width, .35 * box.size.height));
  final g = await t.startGesture(at(.25), kind: kind);
  await g.moveTo(at(.4));
  await t.pump();
  await g.moveTo(at(.55));
  await g.up();
  await t.pumpAndSettle();
}

/// Asks about the selection and returns what the question is bound to.
Future<Map> _asked(WidgetTester t, _Api api) async {
  api.selection = null;
  await t.tap(find.text(l10n.studyAskAI).last);
  await t.pumpAndSettle();
  return api.selection!;
}

/// The framed part, relative to the page.
Rect? _region(Map query) {
  final region = (query['selection'] as Map)['region'] as List?;
  if (region == null) return null;
  final [x, y, w, h] = region.cast<double>();
  return Rect.fromLTWH(x, y, w, h);
}

void main() {
  test('native glyphs preserve occurrence and UTF-16 offsets, drift rejects the alignment', () {
    final boxes = alignPdfBoxes('🌱 go go', [
      for (final word in ['🌱', 'go', 'go']) {'text': word},
    ]);
    expect(boxes.map((b) => b['start']), [0, 3, 6]);
    expect(
      alignPdfBoxes('go now', [
        {'text': 'go'},
      ]),
      isEmpty,
    );
  });
  testWidgets('backwards drag excludes the extra paper margin', (t) async {
    const key = ValueKey('pdf-selection/pdf/2');
    await t.pumpWidget(MaterialApp(home: SizedBox.expand(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(80, 60, 120, 140),
        child: PdfTextSurface(
          key: key, cardId: 'pdf', page: 2,
          load: () async => PdfTextGeometry('Page 2', _boxes),
          toolbar: (value, at, close) => Center(child: Text(value.quote)),
          unavailable: (_) => fail('page unavailable'),
        ),
      ),
    )));
    expect(t.getRect(find.byKey(key)), const Rect.fromLTWH(80, 60, 600, 400));
    Future<void> dragTo(double x) async {
      final g = await t.startGesture(const Offset(410, 200), kind: PointerDeviceKind.mouse);
      await g.moveTo(const Offset(340, 200));
      await t.pump();
      await g.moveTo(Offset(x, 200));
      await g.up();
      await t.pumpAndSettle();
    }
    await dragTo(60);
    expect(find.text('Page 2'), findsNothing);
    await dragTo(220);
    expect(find.text('Page 2'), findsOneWidget);
  });
  test('drag endpoints stay on the sheet at every zoom', () {
    final geometry = PdfTextGeometry('Page 2', _boxes);
    for (final scale in [.25, 1.0, 3.5]) {
      final paper = const Size(600, 400) * scale;
      for (final to in const [Offset(-1, 0), Offset(600, 140), Offset(330, 400)]) {
        expect(geometry.select('book', 14, paper, const Offset(330, 140) * scale, to * scale), isNull);
      }
      expect(
        geometry
            .select(
              'book',
              14,
              paper,
              const Offset(330, 140) * scale,
              const Offset(140, 140) * scale,
            )
            ?.quote,
        'Page 2',
      );
      expect(
        geometry.select(
          'book',
          14,
          paper,
          const Offset(630, 140) * scale,
          const Offset(150, 140) * scale,
        ),
        isNull,
      );
    }
  });
  testWidgets(
    'rotated, scaled sheet selects directly with mouse and arrow pen',
    (t) async {
      var loads = 0;
      for (final turns in [0, 1, 2, 3]) {
        await t.pumpWidget(
          MaterialApp(
            home: Center(
              child: Transform.scale(
                scale: 1.25,
                child: RotatedBox(
                  quarterTurns: turns,
                  child: SizedBox(
                    width: 300,
                    height: 200,
                    child: PdfTextSurface(
                      key: const ValueKey('pdf-selection/pdf/2'),
                      cardId: 'pdf',
                      page: 2,
                      load: () async {
                        loads++;
                        return PdfTextGeometry('Page 2', _boxes);
                      },
                      toolbar: (value, at, close) => Center(
                        child: TextButton(
                          onPressed: close,
                          child: Text(value.quote),
                        ),
                      ),
                      unavailable: (_) => fail('page unavailable'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await _select(t,kind:PointerDeviceKind.stylus);
        expect(loads, greaterThan(0));
        expect(find.text('Page 2'), findsOneWidget);
        await t.tap(find.text('Page 2'));
        await t.pumpAndSettle();
        await _select(t);
        expect(find.text('Page 2'), findsOneWidget);
        await t.tap(find.text('Page 2'));
        await t.pumpAndSettle();
      }
    },
  );
  testWidgets(
    'verified PDF aside persists with its source and jumps back after reopen',
    (t) async {
      final api = _Api();
      final key = await fixture.open(t, api);
      await _select(t);
      await t.tap(find.text(l10n.studyPdfAnnotate));
      await t.pumpAndSettle();
      final d = key.currentState!.document!;
      expect(d.cards.last.passageNote, isTrue);
      expect(d.cards.last.sources.single.page, 2);
      expect(d.cards.last.sources.single.quote, 'Page 2');
      expect(api.selection?['object_pages'], {'pdf': 2});
      await t.enterText(find.byType(TextField).last, 'my annotation');
      await t.pump();
      await key.currentState!.flush();
      await fixture.close(t);
      final saved = StudyDocument.fromJson(api.doc);
      expect(saved.cards.last.text, 'my annotation');
      saved.cards.first.page = 1;
      api.doc = saved.json();
      final reopened = await fixture.open(t, api);
      await t.tap(find.byTooltip(l10n.studyBackToPassage).first);
      await t.pumpAndSettle();
      expect(reopened.currentState!.document!.cards.first.page, 2);
      await fixture.close(t);
    },
  );
  for (final damage in ['changed quote', 'shifted text', 'missing page', 'removed sheet']) {
    testWidgets('stale PDF anchor refuses $damage without navigating', (t) async {
      final api = _Api();
      final key = await fixture.open(t, api);
      await _select(t);
      await t.tap(find.text(l10n.studyPdfAnnotate));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, 'keep me');
      await t.pump();
      await key.currentState!.flush();
      await fixture.close(t);
      final saved = StudyDocument.fromJson(api.doc);
      final card = saved.cards.first;
      card.page = damage == 'changed quote' ? 2 : 1;
      card.textBoxes = [];
      card.text = 'Old text';
      if (damage == 'changed quote') api.replacement = 'Edited';
      if (damage == 'shifted text') api.replacement = 'Page 2 on a different sheet';
      if (damage == 'missing page') card.pageCount = 1;
      if (damage == 'removed sheet') api.returnedCount = 2;
      api.doc = saved.json();
      final reopened = await fixture.open(t, api);
      await t.tap(find.byTooltip(l10n.studyBackToPassage).first);
      await t.pumpAndSettle();
      expect(find.textContaining(l10n.studyEvidenceStale), findsWidgets);
      final current = reopened.currentState!.document!.cards.first;
      expect(current.page, card.page);
      expect(current.text, isNot(api.replacement));
      await fixture.close(t);
    });
  }
  testWidgets(
    'linked excerpt and its edge undo together, stale quotes do not write',
    (t) async {
      final api = _Api()..stale = true;
      final key = await fixture.open(t, api);
      final d = key.currentState!.document!;
      await _select(t);
      await t.tap(find.text(l10n.studyPdfLink));
      await t.pumpAndSettle();
      expect(d.cards, hasLength(1));
      api.stale = false;
      await _select(t);
      await t.tap(find.text(l10n.studyPdfLink));
      await t.pumpAndSettle();
      expect(d.cards.last.text, 'Page 2');
      expect(d.connections, hasLength(1));
      d.undo();
      expect(d.cards, hasLength(1));
      expect(d.connections, isEmpty);
      await fixture.close(t);
    },
  );
  testWidgets('ask attaches the selected page and quote without a screenshot', (
    t,
  ) async {
    final api = _Api();
    await fixture.open(t, api);
    await _select(t);
    await t.tap(find.text(l10n.studyPdfAsk));
    await t.pumpAndSettle();
    expect(api.selection?['object_pages'], {'pdf': 2});
    expect(api.selection?['selection'], {
      'object_id': 'pdf',
      'start': 0,
      'end': 6,
    });
    expect(
      find.descendant(
        of: find.byType(InputChip),
        matching: find.textContaining('Page 2'),
      ),
      findsOneWidget,
    );
    expect(api.uploadedSnapshot, isNull);
    await fixture.close(t);
  });
  testWidgets('dragging on a scan frames that part of the page', (t) async {
    for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.stylus, PointerDeviceKind.touch]) {
      final api = _Api()..scan = true;
      final key = await fixture.open(t, api);
      final d = key.currentState!.document!, before = d.cards.single.rect;
      final page = t.getRect(find.byKey(const ValueKey('pdf-selection/pdf/2')));
      Offset at(double x, double y) => page.topLeft + Offset(x * page.width, y * page.height);
      final g = await t.startGesture(at(.2, .3), kind: kind);
      if (kind == PointerDeviceKind.touch) await t.pump(kLongPressTimeout + kPressTimeout);
      await g.moveTo(at(.4, .4));
      await t.pump();
      await g.moveTo(at(.6, .7));
      await t.pump();
      await g.up();
      await t.pumpAndSettle();
      final query = await _asked(t, api);
      expect(query['objects'], ['pdf'], reason: 'the question names its source');
      expect(_region(query), rectMoreOrLessEquals(const Rect.fromLTWH(.2, .3, .4, .4), epsilon: .01), reason: '$kind');
      expect(d.cards.single.rect, before);
      await fixture.close(t);
    }
  });
  testWidgets('the header of a scan still moves the card', (t) async {
    final key = await fixture.open(t, _Api()..scan = true);
    final d = key.currentState!.document!, before = d.cards.single.rect;
    final page = t.getRect(find.byKey(const ValueKey('pdf-selection/pdf/2')));
    final g = await t.startGesture(
      Offset(page.left + page.width * .4, t.getTopLeft(find.byKey(const ValueKey('study-input'))).dy +
          (before.top + 12) * d.zoom + d.camera.dy),
      kind: PointerDeviceKind.mouse,
    );
    await g.moveBy(const Offset(30, 0));
    await t.pump();
    await g.moveBy(const Offset(30, 0));
    await g.up();
    await t.pumpAndSettle();
    expect(d.cards.single.rect.left, greaterThan(before.left));
    expect(find.byKey(const ValueKey('study-selection-bar')), findsNothing);
    await fixture.close(t);
  });
  testWidgets('a lasso inside a page keeps its area, one across the edge picks the card', (t) async {
    final api = _Api();
    final key = await fixture.open(t, api);
    final d = key.currentState!.document!, card = d.cards.single;
    await t.tap(find.byKey(const ValueKey('study-tool-region')));
    await t.pumpAndSettle();
    final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
    Future<void> frame(Rect world) async {
      final a = origin + world.topLeft * d.zoom + d.camera, b = origin + world.bottomRight * d.zoom + d.camera;
      final g = await t.startGesture(a, kind: PointerDeviceKind.stylus);
      for (final p in [Offset(b.dx, a.dy), b, Offset(a.dx, b.dy)]) {
        await g.moveTo(p);
        await t.pump();
      }
      await g.up();
      await t.pumpAndSettle();
    }

    final inside = Rect.fromCenter(center: card.rect.center, width: 160, height: 90);
    await frame(inside);
    final part = await _asked(t, api);
    expect(part['objects'], ['pdf']);
    expect(_region(part)!.width, closeTo(160 / card.rect.width, .01));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await frame(Rect.fromLTRB(card.rect.right - 60, card.rect.center.dy - 40, card.rect.right + 40, card.rect.center.dy));
    final whole = await _asked(t, api);
    expect(whole['objects'], ['pdf']);
    expect(_region(whole), isNull);
    await fixture.close(t);
  });
  testWidgets('the ink tool removes the selection layer', (t) async {
    await fixture.open(t, _Api());
    expect(find.byType(PdfTextSurface), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('study-tool-pen')));
    await t.pumpAndSettle();
    expect(find.byType(PdfTextSurface), findsNothing);
    await fixture.close(t);
  });
}
