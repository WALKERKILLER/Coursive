import 'dart:typed_data';

import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/core/models.dart';
import 'package:coursive/features/materials/materials_page.dart';
import 'package:coursive/features/courses/course_collection.dart';
import 'package:coursive/features/materials/unified_search.dart';
import 'package:coursive/features/library/canvas_folder_browser.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/shell_fixture.dart';

class _Api extends ShellFixtureApi {
  int? failure;
  int requests = 0;
  String? owner;
  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    if (path != '/api/spaces') return super.get(path, query);
    requests++;
    if (failure != null) throw ApiError(failure!, 'internal error');
    return [
      {
        'spaceId': 'space:personal',
        'title': '',
        'state': 'active',
        'materialRoots': ['space:personal'],
      },
      {
        'spaceId': 'course:os',
        'title': 'Operating systems',
        'state': 'active',
        'courseId': 'os',
        'materialRoots': ['course:os'],
      },
    ];
  }

  @override
  Future<Map> listCanvasFolder(
    String id, [
    String path = '',
    String query = '',
  ]) async => {'items': []};
  @override
  Future<dynamic> uploadCanvasFile(
    String id,
    String path,
    Stream<List<int>> data,
    int length,
  ) async {
    owner = id;
    await data.drain<void>();
    return {};
  }
}

class _Library extends AppState {
  _Library() : super(DaemonService()) {
    courses = [
      Course({'id': 'os', 'title': 'Operating systems', 'teacher': 'Lin'}),
    ];
  }
  @override
  final _Api api = _Api();
  @override
  bool connected = false;
  void connect() {
    connected = true;
    notifyListeners();
  }
}

Future<_Library> landing(WidgetTester t) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await UiPrefs.load()
    ..compactDensity = true;
  final app = _Library();
  await t.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider.value(value: prefs),
      ],
      child: MaterialApp(
        theme: ThemeData(
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        home: Scaffold(
          body: MaterialsPage(
            pickFiles: () async => [
              XFile.fromData(Uint8List(1), path: 'lecture.pdf'),
            ],
          ),
        ),
      ),
    ),
  );
  await t.pump();
  return app;
}

void main() {
  testWidgets(
    'reconnect distinguishes absent endpoint from damaged ownership and retries',
    (t) async {
      final app = await landing(t);
      expect(app.api.requests, 0);
      app.api.failure = 422;
      app.connect();
      await t.pumpAndSettle();
      expect(find.text(l10n.spaceDamaged), findsOneWidget);
      app.api.failure = 500;
      await t.tap(find.text(l10n.commonRetry));
      await t.pumpAndSettle();
      expect(find.text(l10n.spaceUnavailable), findsOneWidget);
      app.api.failure = 404;
      await t.tap(find.text(l10n.commonRetry));
      await t.pumpAndSettle();
      expect(find.text(l10n.spaceUnavailable), findsNothing);
      expect(
        t.widget<CourseCollection>(find.byType(CourseCollection)).visibleIds,
        isNull,
      );
      await t.enterText(find.byType(SearchBar), 'Lin');
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      expect(find.text('Operating systems'), findsWidgets);
      expect(t.widget<CourseRow>(find.byType(CourseRow)).course.teacher, 'Lin');
      expect(app.api.requests, 3);
    },
  );
  testWidgets(
    'compact landing filters, imports and persists the chosen space',
    (t) async {
      final app = await landing(t);
      app.connect();
      await t.pumpAndSettle();
      final all = find.widgetWithText(ChoiceChip, l10n.spaceAll),
          personal = find.widgetWithText(ChoiceChip, l10n.spacePersonal);
      expect(t.widget<ChoiceChip>(all).selected, isTrue);
      for (final action in [
        all,
        personal,
        find.widgetWithText(TextButton, l10n.spaceImport),
        find.byTooltip(l10n.spaceCourses),
      ]) {
        expect(t.getSize(action).height, greaterThanOrEqualTo(48));
        expect(t.getSize(action).width, greaterThanOrEqualTo(48));
      }
      await t.tap(personal);
      await t.pumpAndSettle();
      expect(t.widget<ChoiceChip>(personal).selected, isTrue);
      expect((await UiPrefs.load()).materialSpace, 'space:personal');
      await t.tap(find.text(l10n.spaceImport));
      await t.pumpAndSettle();
      expect(app.api.owner, 'space:personal');
      await t.tap(find.byTooltip(l10n.spaceCourses));
      await t.pumpAndSettle();
      await t.tap(find.text('Operating systems').last);
      await t.pumpAndSettle();
      expect(
        t.widget<CanvasFolderBrowser>(find.byType(CanvasFolderBrowser)).canvas,
        'course:os',
      );
      expect((await UiPrefs.load()).materialSpace, 'course:os');
      await t.tap(all);
      await t.pumpAndSettle();
      expect((await UiPrefs.load()).materialSpace, isNull);
    },
  );
  testWidgets('search presents the actual filename', (t) async {
    final api = _Api()
      ..searchHits = [
        {'kind': 'courseware', 'path': 'course/lesson.pdf', 'title': 'Reading'},
      ];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UnifiedResults(api: api, query: 'lesson'),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpAndSettle();
    expect(find.text('lesson.pdf'), findsOneWidget);
  });
}
