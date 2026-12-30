import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/core/study_reference.dart' show canvasRegionId;
import 'package:coursive/core/ui_views.dart';
import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:coursive/features/study_canvas/selection/study_widget_card.dart';
import 'package:coursive/widgets/report_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'support/study_canvas.dart';

class _Api extends FixtureApi {
  _Api(super.doc);
  final reports = <Map>[];
  bool offline = false;
  @override
  Future<dynamic> put(String path, Object body) async {
    if (!path.startsWith('/api/ui/views/')) return super.put(path, body);
    if (offline) throw StateError('offline');
    reports.add(body as Map);
    return {'epoch': 'epoch-${reports.length}'};
  }
}

class _App extends AppState {
  _App(this.api) : super(DaemonService());
  @override
  final _Api api;
  @override
  bool get connected => true;
}

void main() {
  testWidgets('the leased view names the selection and page without their content', (t) async {
    final doc = StudyDocument()
      ..cards.addAll([
        StudyCard(
          id: 'note',
          type: 'text',
          layer: 'main',
          text: 'private words',
          rect: const Rect.fromLTWH(-600, 0, 200, 100),
        ),
        StudyCard(
          id: 'paper',
          type: 'pdf',
          layer: 'main',
          title: 'Slides',
          page: 3,
          pageCount: 9,
          rect: const Rect.fromLTWH(0, 0, 300, 200),
        ),
      ]);
    final api = _Api(doc.json());
    doc.dispose();
    final screen = ScreenContext(), players = PlayerHub(), views = UiViews(_App(api), screen, players);
    addTearDown(() {
      screen.dispose();
      players.dispose();
    });
    await open(
      t,
      api,
      notebookId: 'board',
      wrap: (app) => ChangeNotifierProvider.value(
        value: screen,
        child: ReportScreen(value: const {'screen': 'Canvas', 'page': 'canvas', 'canvas_id': 'board'}, child: app),
      ),
    );
    final owner = t.widget<WidgetWorkbench>(find.byType(WidgetWorkbench)).owner;

    owner.update(() => owner.edits.selection.add('paper'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(api.reports.last, containsPair('selected_cards', ['paper']));
    expect(api.reports.last, containsPair('canvas_id', 'board'));
    expect(api.reports.last['document'], {'card_id': 'paper', 'page': 3});
    expect(api.reports.last.toString(), isNot(contains('private words')));
    expect(api.reports.last.toString(), isNot(contains('Slides')));

    final d = owner.document!;
    d.cards.firstWhere((c) => c.id == 'paper').page = 4;
    d.changed();
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(api.reports.last['document'], {'card_id': 'paper', 'page': 4});

    // The canvas stays mounted under another page, which is what counts.
    final sent = api.reports.length;
    screen.set(const {'screen': 'Schedule', 'page': 'schedule'});
    expect(await views.flush(), 'epoch-${sent + 1}');
    expect(api.reports.last, {'page': 'schedule', 'foreground': true});
    expect(await views.flush(), 'epoch-${sent + 1}', reason: 'nothing changed');
    expect(api.reports, hasLength(sent + 1));

    api.offline = true;
    screen.set(const {'screen': 'Home', 'page': 'home'});
    expect(await views.flush(), isNull);

    views.dispose();
    await close(t);
  });

  testWidgets('a canvas opens where another device left it', (t) async {
    final doc = StudyDocument()
      ..cards.add(StudyCard(id: 'a', type: 'text', layer: 'main', rect: const Rect.fromLTWH(0, 0, 200, 100)));
    final api = _Api(doc.json());
    doc.dispose();
    const left = Rect.fromLTWH(4000, -900, 600, 300);
    await open(
      t,
      api,
      notebookId: 'board',
      initialCardId: canvasRegionId([left.left, left.top, left.width, left.height]),
    );
    final seen = t.widget<WidgetWorkbench>(find.byType(WidgetWorkbench)).owner.viewport.visibleWorld;
    expect(seen.center.dx, moreOrLessEquals(left.center.dx, epsilon: 1));
    expect(seen.center.dy, moreOrLessEquals(left.center.dy, epsilon: 1));
    expect(seen.inflate(1).contains(left.topLeft) && seen.inflate(1).contains(left.bottomRight), isTrue);
    expect(seen.width < left.width * 3, isTrue, reason: 'the region fills the window: $seen');
    await close(t);
  });
}
