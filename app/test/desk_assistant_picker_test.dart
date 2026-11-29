import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:coursive/core/api.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/features/study_canvas/study_canvas_surface.dart';
import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:coursive/theme/theme.dart';
import 'support/study_canvas.dart' show FixtureApi;

class RestartedDeskApi extends FixtureApi {
  RestartedDeskApi(super.doc);
  int lookups = 0;

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    if (path.startsWith('/agent/desk/runs/')) {
      lookups++;
      throw ApiError(404, '这次整理已结束');
    }
    return super.get(path, query);
  }

  @override
  Future<dynamic> delete(String path) async => {};
}

class LostDeskReceiptApi extends RestartedDeskApi {
  LostDeskReceiptApi(super.doc);
  int starts = 0;
  int releases = 0;
  @override
  Future<dynamic> post(String path, [Object? body, Duration? timeout]) async {
    if (path.endsWith('/sessions')) return {'task': 'desk-task', 'key': 'test'};
    if (path == '/agent/desk/runs') {
      starts++;
      throw TimeoutException('response lost');
    }
    return super.post(path, body, timeout);
  }

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    if (path.startsWith('/agent/desk/runs/') && lookups > 0)
      return {'state': 'running'};
    return super.get(path, query);
  }

  @override
  Future<dynamic> delete(String path) async {
    releases++;
    return {};
  }
}

void main() {
  testWidgets(
    'in-app organizing always uses little C regardless of a previously chosen assistant',
    (t) async {
      SharedPreferences.setMockInitialValues({
        'desk.preferred-assistant': 'offline-fixture',
      });
      final api = FixtureApi(StudyDocument().json());
      const id = '0123456789abcdef0123456789abcdef';
      api.responses['/api/notebooks/$id/canvas'] = api.doc;
      api.responses['/api/desk/notebook/$id/drafts'] = [];
      final prefs = await UiPrefs.load();
      t.view.physicalSize = const Size(1000, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(buildScheme(prefs, Brightness.light), prefs),
          home: Scaffold(
            body: StudyCanvasSurface(
              prefs: prefs,
              child: StudyCanvas.notebook(
                api: api,
                id: id,
                name: '验收',
                onBack: () {},
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('画布菜单'));
      await t.pumpAndSettle();
      await t.tap(find.text('整理当前画布'));
      await t.pumpAndSettle();
      expect(find.byTooltip('选择助手'), findsNothing);
      expect(find.text('本机 Codex'), findsNothing);
      final field = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await t.enterText(field, '按章节整理');
      await t.pump();
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, '生成草稿'))
            .onPressed,
        isNotNull,
      );
      await t.tap(find.text('关闭'));
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
      await api.syncEvents.close();
    },
  );
  testWidgets(
    'after losing a host task the original instruction survives and is not resubmitted',
    (t) async {
      const id = '0123456789abcdef0123456789abcdef';
      const key = 'desk-task:/api/desk/notebook/$id';
      const prompt = '把三张例题卡放到讲义旁';
      SharedPreferences.setMockInitialValues({
        key: jsonEncode({'task': 'old-task', 'prompt': prompt}),
      });
      final api = RestartedDeskApi(StudyDocument().json());
      api.responses['/api/notebooks/$id/canvas'] = api.doc;
      api.responses['/api/desk/notebook/$id/drafts'] = [];
      final prefs = await UiPrefs.load();
      t.view.physicalSize = const Size(1000, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(buildScheme(prefs, Brightness.light), prefs),
          home: Scaffold(
            body: StudyCanvasSurface(
              prefs: prefs,
              child: StudyCanvas.notebook(
                api: api,
                id: id,
                name: '验收',
                onBack: () {},
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(api.lookups, 1);
      final storage = await SharedPreferences.getInstance();
      expect(jsonDecode(storage.getString(key)!), {'prompt': prompt});
      await t.tap(find.byTooltip('画布菜单'));
      await t.pumpAndSettle();
      await t.tap(find.text('整理当前画布'));
      await t.pumpAndSettle();
      final input = t.widget<TextField>(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
      );
      expect(input.controller!.text, prompt);
      await t.tap(find.text('关闭'));
      await t.pumpAndSettle();
      expect(storage.containsKey(key), false);
      await t.pumpWidget(const SizedBox());
      await api.syncEvents.close();
    },
  );
  testWidgets(
    'a lost start response keeps the grant and polls the original task',
    (t) async {
      const id = '0123456789abcdef0123456789abcdef';
      const key = 'desk-task:/api/desk/notebook/$id';
      SharedPreferences.setMockInitialValues({});
      final api = LostDeskReceiptApi(StudyDocument().json());
      api.responses['/api/notebooks/$id/canvas'] = api.doc;
      api.responses['/api/desk/notebook/$id/drafts'] = [];
      final prefs = await UiPrefs.load();
      t.view.physicalSize = const Size(1000, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(buildScheme(prefs, Brightness.light), prefs),
          home: Scaffold(
            body: StudyCanvasSurface(
              prefs: prefs,
              child: StudyCanvas.notebook(
                api: api,
                id: id,
                name: '验收',
                onBack: () {},
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('画布菜单'));
      await t.pumpAndSettle();
      await t.tap(find.text('整理当前画布'));
      await t.pumpAndSettle();
      await t.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        '整理例题',
      );
      await t.pump();
      await t.tap(find.text('生成草稿'));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      expect(api.starts, 1);
      expect(api.lookups, 1);
      expect(api.releases, 0);
      final storage = await SharedPreferences.getInstance();
      expect(jsonDecode(storage.getString(key)!)['task'], 'desk-task');
      expect(find.byType(AlertDialog), findsNothing);
      await t.pumpWidget(const SizedBox());
      await api.syncEvents.close();
    },
  );
}
