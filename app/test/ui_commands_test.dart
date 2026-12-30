import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/core/shell_navigation.dart';
import 'package:coursive/core/ui_views.dart';
import 'package:coursive/features/assistant/bot_ops.dart';
import 'package:coursive/features/assistant/ui_command_inbox.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:coursive/theme/prefs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/study_canvas.dart';

class _Api extends FixtureApi {
  _Api() : super({});
  final acks = <(String, Map)>[];
  final deleted = <String>[];
  @override
  Future<dynamic> delete(String path) async => deleted.add(path);
  @override
  Future<dynamic> put(String path, Object body) async => {'epoch': 'e'};
  @override
  Future<dynamic> post(String path, [Object? body, Duration? timeout]) async {
    acks.add((path, body as Map));
    return {'ok': true};
  }
}

class _App extends AppState {
  _App(this.api) : super(DaemonService());
  @override
  final _Api api;
  @override
  bool get connected => true;
  final bus = StreamController<Map<String, dynamic>>.broadcast();
  @override
  Stream<Map<String, dynamic>> get events => bus.stream;
}

void main() {
  testWidgets('a command reports what happened, once, in its own window', (t) async {
    final api = _Api(), app = _App(api), screen = ScreenContext(), players = PlayerHub();
    final views = UiViews(app, screen, players);
    var tab = Tabs.home, busy = false;
    final detach = ShellNav.attach([], (i) => tab = i, () => tab);
    late UiCommandInbox inbox;
    await t.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: screen),
          ChangeNotifierProvider.value(value: players),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                inbox = UiCommandInbox(app, views, context);
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    Future<void> send(String id, Map op, {String? view, int after = 8000, String? caller}) async {
      app.bus.add({
        'type': 'ui_command',
        'data': {
          'id': id,
          'view': view ?? views.id,
          'op': op,
          'deadline_ms': DateTime.now().millisecondsSinceEpoch + after,
          'caller': ?caller,
        },
      });
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      await t.pump(const Duration(milliseconds: 50));
    }

    const schedule = {'op': 'open', 'target': 'tasks'};
    await send('other', schedule, view: 'ff');
    await send('late', schedule, after: -1);
    expect(tab, Tabs.home);
    expect(api.acks, isEmpty);

    await send('go', schedule);
    expect(tab, Tabs.tasks);
    expect(api.acks.single.$1, '/api/ui/commands/go/ack');
    expect(api.acks.single.$2, {'view': views.id, 'state': 'done'});
    expect(BotOps.canGoBackFrom({...schedule, 'label': 'Opened', 'ran': true}), isTrue);

    // A reconnected stream replays the event.
    tab = Tabs.home;
    await send('go', schedule);
    expect(tab, Tabs.home);
    expect(api.acks, hasLength(1));

    await send('unknown', const {'op': 'open', 'target': 'nowhere'});
    expect(api.acks.last.$2['state'], 'refused');
    await send('player', const {'op': 'player', 'action': 'play'});
    expect(api.acks.last.$2['state'], 'refused');
    expect(api.acks.last.$2['reason'], isNotEmpty);

    // The learner's pen comes first.
    screen
      ..attachCanvas(
        'owner',
        'board',
        () => (cards: const [], strokes: 0, document: null, viewport: null),
        busy: () => busy,
      )
      ..set(const {'page': 'canvas', 'canvas_id': 'board'});
    busy = true;
    await send('writing', schedule);
    expect(tab, Tabs.home);
    expect(api.acks.last.$2['state'], 'stale');
    busy = false;
    await send('written', schedule);
    expect(tab, Tabs.tasks);

    // An external assistant is named, and one tap withdraws its access.
    expect(find.text(l10n.commonStop), findsNothing);
    await send('external', schedule, caller: 'MCP · ABCDEFGH');
    await t.pump(const Duration(seconds: 1));
    expect(find.text(l10n.bridgeOperated('MCP · ABCDEFGH')), findsOneWidget);
    await t.tap(find.text(l10n.commonStop));
    await t.pump();
    expect(api.deleted, ['/api/desk-bridge/sessions/all']);

    inbox.dispose();
    views.dispose();
    detach();
    BotOps.back();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
    screen.dispose();
    players.dispose();
    await app.bus.close();
  });

  testWidgets('settings are read, replaced with their old values, and restored', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await UiPrefs.load();
    late BuildContext context;
    await t.pumpWidget(
      ChangeNotifierProvider.value(
        value: prefs,
        child: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    Future<OpOutcome> run(Map<String, dynamic> op) => BotOps.run(context, {'op': 'settings', ...op});

    // Every setting that assistants are told about exists here, with a value
    // that its own description allows.
    final registry = jsonDecode(File('../agent/src/tool-registry/capabilities.json').readAsStringSync()) as Map;
    final change = (registry['capabilities'] as List).firstWhere((c) => (c as Map)['id'] == 'settings.change') as Map;
    final properties = ((change['input'] as Map)['properties'] as Map).cast<String, Map>();
    final read = await run({'read': properties.keys.toList()});
    expect(read.state, 'done');
    for (final MapEntry(:key, value: schema) in properties.entries) {
      final value = read.values![key];
      expect(
        switch (schema['type']) {
          'boolean' => value is bool,
          'string' => (schema['enum'] as List).contains(value),
          _ => value is num && value >= (schema['minimum'] as num) && value <= (schema['maximum'] as num),
        },
        isTrue,
        reason: '$key: $value',
      );
    }

    // JSON has no separate type for whole numbers.
    final done = await run({
      'set': {'textScale': 1.2, 'defaultSpeed': 2, 'seekStepSec': 15, 'chatBubbles': true},
    });
    expect(done.state, 'done');
    expect(done.values, {'textScale': 1.0, 'defaultSpeed': 1.0, 'seekStepSec': 10});
    expect((prefs.textScale, prefs.defaultSpeed, prefs.seekStepSec), (1.2, 2.0, 15));
    final again = await run({
      'set': {'textScale': 1.2},
    });
    expect(again.state, 'unchanged');
    expect(again.values, isEmpty);

    // The learner has moved one of them since.
    prefs.update((p) => p.textScale = 1.3);
    final undone = await run({
      'set': done.values,
      'expected': {'textScale': 1.2, 'defaultSpeed': 2, 'seekStepSec': 15},
    });
    expect(undone.state, 'done');
    expect(undone.values, {'textScale': 1.3});
    expect((prefs.textScale, prefs.defaultSpeed, prefs.seekStepSec), (1.3, 1.0, 10));
    await t.pumpWidget(const SizedBox());
  });
}
