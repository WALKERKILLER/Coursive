import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/features/settings/knowledge_settings.dart';
import 'package:coursive/features/settings/notion_page.dart';
import 'package:coursive/features/settings/obsidian_settings.dart';
import 'package:coursive/features/settings/settings_common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _SettingsApi extends Api {
  _SettingsApi() : super('http://localhost', 'fixture');

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) =>
      call('GET', path);

  @override
  Future<dynamic> call(String method, String path, [Object? body]) async {
    expect((method, path), ('GET', '/api/notion'));
    return {'connected': false};
  }
}

class _SettingsApp extends AppState {
  _SettingsApp(super.daemon);
  @override
  final Api api = _SettingsApi();
}

void main() {
  testWidgets(
    'Obsidian and Notion open from knowledge settings and return there',
    (t) async {
      final daemon = DaemonService();
      final app = _SettingsApp(daemon);
      final settings = ServerSettings(app.api);
      addTearDown(() {
        settings.dispose();
        app.dispose();
        daemon.dispose();
      });
      await t.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<DaemonService>.value(value: daemon),
            ChangeNotifierProvider<AppState>.value(value: app),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: KnowledgeSettings(settings: settings),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      for (final (title, page) in [
        ('Obsidian', ObsidianPage),
        ('Notion', NotionPage),
      ]) {
        await t.tap(find.text(title));
        await t.pumpAndSettle();
        expect(find.byType(page), findsOneWidget);
        await t.pageBack();
        await t.pumpAndSettle();
        expect(find.byType(KnowledgeSettings), findsOneWidget);
      }
    },
  );
}
