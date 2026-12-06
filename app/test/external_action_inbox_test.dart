import 'dart:async';

import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/features/home/external_action_inbox.dart';
import 'package:coursive/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Actions extends Api {
  _Actions() : super('http://127.0.0.1:9', 'fixture');
  final pending = <Map>[];
  final decisions = <String>[];
  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async =>
      List.of(pending);
  @override
  Future<dynamic> post(String path, [Object? body, Duration? timeout]) async {
    decisions.add(path);
    if (path.endsWith('/accept')) {
      pending.first['approved'] = true;
    } else {
      pending.clear();
    }
    return {'state': 'accepted', 'open': false};
  }
}

class _App extends AppState {
  _App() : super(DaemonService());
  @override
  final _Actions api = _Actions();
  @override
  bool get connected => true;
  final stream = StreamController<Map<String, dynamic>>.broadcast();
  @override
  Stream<Map<String, dynamic>> get events => stream.stream;
}

void main() {
  testWidgets('creation requires foreground approval before navigating once', (
    t,
  ) async {
    final app = _App();
    final boundary = GlobalKey();
    late BuildContext host;
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: RepaintBoundary(
          key: boundary,
          child: Builder(
            builder: (context) {
              host = context;
              return const Scaffold(body: SizedBox.expand());
            },
          ),
        ),
      ),
    );
    final opened = <Map>[];
    final inbox = ExternalActionInbox(
      app,
      host,
      navigate: (_, item) async {
        opened.add(item);
      },
    );
    final request = {
      'request_id': 'request-1',
      'caller': 'MCP · fixture',
      'action': 'create_canvas',
      'canvas_id': 'nb:test',
      'input': {'title': '线性代数复习'},
    };
    app.api.pending.add(request);
    app.stream.add({'type': 'desk_action'});
    await t.pump();
    await t.pumpAndSettle();
    expect(opened, isEmpty);
    expect(find.textContaining('线性代数复习'), findsOneWidget);
    await t.tap(find.text('确认执行'));
    await t.pumpAndSettle();
    expect(opened.single['id'], 'nb:test');
    await inbox.refresh();
    expect(opened, hasLength(1));
    expect(find.byType(MaterialBanner), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(app.api.decisions, ['/api/desk-actions/request-1/accept']);
    inbox.dispose();
    await app.stream.close();
  });
}
