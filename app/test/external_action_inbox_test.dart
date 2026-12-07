import 'dart:async';

import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/features/home/external_action_inbox.dart';
import 'package:coursive/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/desk_capture.dart';

class _Actions extends Api {
  _Actions() : super('http://127.0.0.1:9', 'fixture');
  final pending = <Map>[];
  final decisions = <String>[];
  final bodies = <Object?>[];
  bool failOnce = false;
  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async =>
      List.of(pending);
  @override
  Future<dynamic> post(String path, [Object? body, Duration? timeout]) async {
    decisions.add(path);
    bodies.add(body);
    if (failOnce) {
      failOnce = false;
      throw StateError("下载队列不可用");
    }
    if (path.endsWith('/undo')) return {'undone': true};
    if (pending.first['action'] == 'propose_schedule' &&
        path.endsWith('/accept')) {
      pending.clear();
      return {
        'receipt': {'undo_id': 'schedule-receipt'},
      };
    }
    if (pending.first['action'] == 'create_canvas' &&
        path.endsWith('/accept')) {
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
    await loadDeskCaptureFonts(t);
    await t.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: Builder(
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
    expect(
      t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
    await t.tap(find.text('本次会话信任当前画布'));
    await t.pumpAndSettle();
    await captureDeskWidget(t, boundary, 'COURSIVE_GRANT_CAPTURE');
    await t.tap(find.text('确认执行'));
    await t.pumpAndSettle();
    expect(opened.single['id'], 'nb:test');
    await inbox.refresh();
    expect(opened, hasLength(1));
    expect(find.byType(MaterialBanner), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(app.api.decisions, ['/api/desk-actions/request-1/accept']);
    expect(app.api.bodies.single, {'trust_canvas': true});
    inbox.dispose();
    await app.stream.close();
  });
  testWidgets(
    'a cloud upload requires review of the specific file and resolved endpoint',
    (t) async {
      final app = _App();
      final boundary = GlobalKey();
      late BuildContext host;
      await loadDeskCaptureFonts(t);
      await t.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Builder(
              builder: (ctx) {
                host = ctx;
                return const Scaffold(body: SizedBox.expand());
              },
            ),
          ),
        ),
      );
      final inbox = ExternalActionInbox(app, host);
      const destination = 'https://storage.example.test/course/handout.pdf';
      const fingerprint =
          'b13f4f371063b92b3129d52806e819e98491ab2e14cd47938a32de13577cf411';
      final request = {
        'request_id': 'one-file',
        'action': 'request_material_prepare',
        'caller': 'MCP',
        'phase': 'upload',
        'input': {'path': '复习/讲义.pdf', 'action': 'mineru'},
        'preparation': {
          'size': 4096,
          'sha256': fingerprint,
          'provider': 'MinerU',
          'destination': 'https://mineru.net/api/v4/file-urls/batch',
        },
        'upload_destination': destination,
      };
      for (final approve in [false, true]) {
        final challenge = approve ? 'second' : 'first';
        app.api.pending.add({...request, 'challenge': challenge});
        app.stream.add({'type': 'desk_action'});
        await t.pump();
        await t.pumpAndSettle();
        expect(find.byType(CheckboxListTile), findsNothing);
        await t.tap(find.text('查看单文件授权'));
        await t.pumpAndSettle();
        final dialog = find.byType(AlertDialog);
        for (final expected in [
          '复习/讲义.pdf',
          '4096 B',
          fingerprint,
          'MinerU',
          destination,
          '请核对接收地址',
        ]) {
          expect(
            find.descendant(
              of: dialog,
              matching: find.textContaining(expected),
            ),
            findsOneWidget,
          );
        }
        expect(app.api.decisions.length, approve ? 1 : 0);
        if (!approve)
          await captureDeskWidget(t, boundary, 'COURSIVE_CLOUD_CAPTURE');
        final button = find.descendant(
          of: dialog,
          matching: find.widgetWithText(
            approve ? FilledButton : TextButton,
            approve ? '允许上传此文件' : '取消',
          ),
        );
        await t.tap(button);
        await t.pumpAndSettle();
        expect(
          app.api.decisions.last,
          endsWith(approve ? '/one-file/consent' : '/one-file/dismiss'),
        );
        expect(app.api.bodies.last, approve ? {'challenge': challenge} : null);
      }
      inbox.dispose();
      await app.stream.close();
    },
  );
  testWidgets('a confirmed schedule offers receipt undo above the page', (
    t,
  ) async {
    final app = _App();
    late BuildContext host;
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Builder(
          builder: (ctx) {
            host = ctx;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    );
    final inbox = ExternalActionInbox(app, host);
    app.api.pending.add({
      'request_id': 'schedule',
      'caller': 'MCP',
      'action': 'propose_schedule',
      'input': {'title': 'Review'},
    });
    await inbox.refresh();
    await t.pumpAndSettle();
    await t.tap(find.text('确认执行'));
    await t.pumpAndSettle();
    expect(find.text('已添加日程'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    await t.tap(find.text('撤销'));
    await t.pumpAndSettle();
    expect(app.api.decisions.last, '/api/desk-actions/schedule-receipt/undo');
    expect(find.byType(MaterialBanner), findsNothing);
    inbox.dispose();
    await app.stream.close();
  });
  testWidgets(
    'download confirmation errors replace stale feedback and allow retry',
    (t) async {
      final app = _App();
      late BuildContext host;
      await t.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: Builder(
            builder: (ctx) {
              host = ctx;
              return const Scaffold(body: SizedBox.expand());
            },
          ),
        ),
      );
      final inbox = ExternalActionInbox(app, host);
      app.api.pending.add({
        'request_id': 'download',
        'caller': 'MCP',
        'action': 'request_lecture_download',
        'input': {
          'lecture_ids': ['lesson'],
        },
      });
      app.api.failOnce = true;
      await inbox.refresh();
      await t.pumpAndSettle();
      ScaffoldMessenger.of(host)
          .showSnackBar(const SnackBar(content: Text('旧反馈')));
      await t.pumpAndSettle();
      await t.tap(find.text('确认执行'));
      await t.pumpAndSettle();
      expect(find.text('旧反馈'), findsNothing);
      expect(find.textContaining('下载队列不可用'), findsOneWidget);
      expect(find.byType(SnackBarAction), findsNothing);
      await t.tap(find.text('确认执行'));
      await t.pumpAndSettle();
      expect(find.byType(MaterialBanner), findsNothing);
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      inbox.dispose();
      await app.stream.close();
    },
  );
}
