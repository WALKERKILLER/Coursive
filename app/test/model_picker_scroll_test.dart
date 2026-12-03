import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:coursive/features/settings/models_page.dart';
import 'package:coursive/features/settings/provider_setup_page.dart';
import 'package:coursive/features/assistant/assistant_controller.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/plugins.dart';
import 'package:coursive/core/profile.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'study_canvas_ui_test.dart' as canvas;

import 'package:coursive/features/study_canvas/study_document.dart';

import 'assistant_preferences_test.dart' show FakeApi, FakeApp;

class _ModelApi extends FakeApi {
  final patches = <Object>[];
  @override
  Future<dynamic> put(String path, Object body) {
    patches.add(body);
    return super.put(path, body);
  }
}

class _DiscoveryApi extends FakeApi {
  final requests = <Completer<dynamic>>[];

  @override
  Future<dynamic> post(String path, [Object? body, Duration? timeout]) {
    expect(path, '/agent/discover');
    final reply = Completer<dynamic>();
    requests.add(reply);
    return reply.future;
  }
}

void main() {
  testWidgets('changing the endpoint discards late model lists and leaving discards errors', (t) async {
    final api = _DiscoveryApi();
    final app = FakeApp(api);
    final controller = AssistantController(app, ScreenContext(), PlayerHub());
    t.view.physicalSize = const Size(1000, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(value: controller,
      child: MaterialApp(home: ProviderSetupPage.existing(provider: const {
        'id': 'fixture', 'name': 'Fixture', 'custom': true, 'base_url': 'https://one.invalid',
      })),
    ));
    expect(find.text(l10n.providerFromCatalog), findsNothing);
    final fetch = find.text(l10n.providerFetchModels);
    await t.tap(fetch);
    await t.pump();
    await t.enterText(find.widgetWithText(TextField, 'Base URL'), 'https://two.invalid');
    await t.pump();
    await t.tap(fetch);
    await t.pump();
    expect(api.requests, hasLength(2));
    api.requests[1].complete({'models': [{'id': 'second-model'}]});
    await t.pumpAndSettle();
    api.requests.first.complete({'models': [{'id': 'stale-model'}]});
    await t.pumpAndSettle();
    expect(find.text('second-model'), findsOneWidget);
    expect(find.text('stale-model'), findsNothing);
    await t.tap(fetch);
    await t.pump();
    await t.pumpWidget(const SizedBox());
    api.requests.last.completeError(StateError('late response'));
    await t.pump();
    expect(t.takeException(), isNull);
    controller.dispose();
    app.dispose();
  });

  testWidgets('vision picker filters models and retries and clears only the image preference', (t) async {
    final api = _ModelApi();
    final app = FakeApp(api);
    final controller = AssistantController(app, ScreenContext(), PlayerHub());
    final catalog = {
      'providers': [
        {'id': 'demo', 'name': 'Demo', 'configured': true, 'models': [
          {'id': 'chat', 'name': 'Chat only', 'available': true},
          {'id': 'org/reader', 'name': 'Image reader', 'available': true, 'vision': true},
          {'id': 'retired', 'name': 'Offline reader', 'available': false, 'vision': true},
        ]},
      ],
      'selected': {'provider': 'demo', 'model': 'chat'},
      'prefs': {'vision': ''},
    };
    controller.models = catalog;
    await t.pumpWidget(ChangeNotifierProvider.value(
      value: controller,
      child: MaterialApp(home: Builder(builder: (c) => Scaffold(body: TextButton(
        onPressed: () => showModelPicker(c, vision: true),
        child: const Text('Images'),
      )))),
    ));
    await t.tap(find.text('Images'));
    await t.pumpAndSettle();
    expect(find.text('Chat only'), findsNothing);
    expect(find.text('Offline reader'), findsNothing);
    await t.enterText(find.byType(SearchBar), 'org/reader');
    await t.pumpAndSettle();
    await t.tap(find.text('Image reader'));
    await t.pump();
    expect(api.patches.single, {'vision': 'demo/org/reader'});
    api.writes.single.completeError(StateError('offline'));
    await t.pumpAndSettle();
    expect(find.textContaining('offline'), findsOneWidget);
    await t.tap(find.text('Image reader'));
    await t.pump();
    api.writes.last.complete({...catalog, 'prefs': {'vision': 'demo/org/reader'}});
    await t.pumpAndSettle();
    expect(find.byType(SearchBar), findsNothing);
    await t.tap(find.text('Images'));
    await t.pumpAndSettle();
    expect(t.widget<ListTile>(find.widgetWithText(ListTile, 'Image reader')).selected, isTrue);
    await t.tap(find.text(l10n.visionNone));
    await t.pump();
    expect(api.patches.last, {'vision': ''});
    api.writes.last.complete(catalog);
    await t.pumpAndSettle();
    expect(controller.selected?['model'], 'chat');
    await t.pumpWidget(const SizedBox());
    controller.dispose();
    app.dispose();
  });

  testWidgets(
    'the resident capsule opens the shared model picker without overflow',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await UiPrefs.load();
      final profile = await UserProfile.load();
      final api = FakeApi();
      final owner = FakeApp(api);
      final a = AssistantController(owner, ScreenContext(), PlayerHub());
      a.messages = [ChatMessage.user('Recent question')];
      a.models = {
        'providers': [],
        'selected': {'provider': 'demo', 'model': 'demo-model'},
      };
      await canvas.open(
        t,
        canvas.FixtureApi(StudyDocument().json()),
        wrap: (child) => MultiProvider(providers: [
          ChangeNotifierProvider<AssistantController>.value(value:a),
          ChangeNotifierProvider<AppState>.value(value:owner),
          ChangeNotifierProvider<ScreenContext>.value(value:a.screen),
          ChangeNotifierProvider<PlayerHub>.value(value:a.players),
          ChangeNotifierProvider<UiPrefs>.value(value:prefs),
          ChangeNotifierProvider<UserProfile>.value(value:profile),
          ChangeNotifierProvider(create: (_) => PluginStore(owner)),
        ],child:child),
      );
      await t.tap(find.byKey(const ValueKey('study-assistant-capsule')));
      await t.pump();
      await t.pump(const Duration(milliseconds:400));
      await t.tap(find.text('demo-model'));
      await t.pump();
      await t.pump(const Duration(milliseconds:400));
      await t.tap(find.text(l10n.modelsSearchAll));
      await t.pump();
      api.read!.complete(a.models);
      await t.pump();
      await t.pump(const Duration(milliseconds:400));
      expect(find.byType(SearchBar), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump();
      await t.pump(const Duration(milliseconds:400));
      a.dispose();
      owner.dispose();
    },
  );

  testWidgets(
    'finger scroll reaches every model and selection waits for persistence',
    (t) async {
      final api = FakeApi(), app = FakeApp(FakeApi());
      final owner = FakeApp(api);
      final a = AssistantController(owner, ScreenContext(), PlayerHub());
      a.models = {
        'providers': [
          {
            'id': 'demo',
            'name': 'Demo',
            'configured': true,
            'models': [
              for (var i = 0; i < 52; i++)
                {'id': 'model-$i', 'name': 'Model $i', 'available': true},
            ],
          },
        ],
        'selected': {'provider': 'demo', 'model': 'model-0'},
      };
      await t.pumpWidget(
        ChangeNotifierProvider.value(
          value: a,
          child: MaterialApp(
            home: Builder(
              builder: (c) => Scaffold(
                body: TextButton(
                  onPressed: () => showModelPicker(c),
                  child: const Text('choose'),
                ),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('choose'));
      await t.pumpAndSettle();
      expect(
        t.testTextInput.isVisible,
        isFalse,
        reason: 'search does not obscure the initial list',
      );
      final list = find.byKey(const ValueKey('model-picker-list'));
      await t.dragUntilVisible(
        find.text('Model 51'),
        list,
        const Offset(0, -450),
      );
      await t.tap(find.text('Model 51'));
      await t.pump();
      expect(
        find.byType(SearchBar),
        findsOneWidget,
        reason: 'do not dismiss before the write succeeds',
      );
      api.writes.single.complete({
        'selected': {'provider': 'demo', 'model': 'model-51'},
      });
      await t.pumpAndSettle();
      expect(find.byType(SearchBar), findsNothing);
      expect(a.selected?['model'], 'model-51');
      await t.pumpWidget(const SizedBox());
      a.dispose();
      owner.dispose();
      app.dispose();
    },
  );
}
