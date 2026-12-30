// A slide deck is drawn by the daemon, even where PDFs use the native viewer.
import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/features/study_canvas/study_canvas_surface.dart';
import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:coursive/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/study_ink.dart' show sheet;
import 'support/study_pdf.dart';

class _Api extends PDFApi {
  _Api(super.doc);
  final pages = <String>[];
  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    if (!path.endsWith('/pdf-page')) return super.get(path, query);
    expect(query!['source'], 'materials/进程.pptx');
    pages.add(query['page']!);
    return page(int.parse(query['page']!));
  }
}

void main() {
  test('only a real PDF is native', () {
    StudyCard card(String source, [String type = 'pdfdoc']) =>
        StudyCard(id: 'c', type: type, layer: 'main', rect: Rect.zero, source: source);
    expect(card('materials/a.PPTX').slides, isTrue);
    expect(card('materials/a.ppt').nativePdf, isFalse);
    expect(card('materials/a.ppt', 'pdf').slides, isTrue);
    expect(card('materials/a.pptx.pdf').nativePdf, isTrue);
    expect(card('materials/a.pptx', 'text').slides, isFalse);
  });

  testWidgets('a deck pages, and undo returns to the slide before', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await UiPrefs.load();
    t.view.physicalSize = const Size(1600, 1100);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final deck = StudyCard(
      id: 'deck',
      type: 'pdfdoc',
      layer: 'main',
      rect: const Rect.fromLTWH(40, 180, 600, 486),
      title: '进程.pptx',
      source: 'materials/进程.pptx',
      page: 1,
      pageCount: 3,
      pageAspect: 1.5,
      text: 'Page 1',
    );
    final api = _Api((sheet()..cards.add(deck)).json());
    final key = GlobalKey<StudyCanvasState>();
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(buildScheme(prefs, Brightness.light), prefs),
        home: Scaffold(
          body: StudyCanvasSurface(
            prefs: prefs,
            child: StudyCanvas.notebook(
              key: key,
              api: api,
              id: 'fixture',
              name: 'Canvas',
              pdfLibraryRoot: '/nonexistent',
              openCanvasPDF: (_, _) async => fail('a deck reached the native PDF viewer'),
              onBack: () {},
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    Finder shown(int n) => find.byWidgetPredicate((w) {
      final image = w is Image ? w.image : null;
      final source = image is ResizeImage ? image.imageProvider : image;
      return source is NetworkImage && source.url.contains('page-$n.png');
    });
    expect(shown(1), findsOneWidget);
    expect(api.pages, ['1']);
    await t.tap(find.byTooltip(l10n.pdfCardNext));
    await t.pumpAndSettle();
    expect(shown(2), findsOneWidget);
    final d = key.currentState!.document!;
    expect((d.cards.single.page, d.cards.single.text), (2, 'Page 2'));
    await d.undo();
    await t.pumpAndSettle();
    expect((d.cards.single.page, d.cards.single.text), (1, 'Page 1'));
    expect(shown(2), findsNothing);
    expect(shown(1), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
