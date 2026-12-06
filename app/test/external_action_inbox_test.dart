import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/features/home/external_action_inbox.dart';
import 'package:coursive/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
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
    pending.clear();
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
  testWidgets(
    'foreground banner displays the requested effect and waits for a learner decision',
    (t) async {
      final font = Platform.environment['COURSIVE_BRIDGE_CAPTURE_FONT'];
      if (font != null) {
        t.view.physicalSize = const Size(880, 180);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        await t.runAsync(() async {
          final bytes = await File(font).readAsBytes();
          final icons = await rootBundle.load(
            'fonts/MaterialIcons-Regular.otf',
          );
          await (FontLoader(
            'MaterialIcons',
          )..addFont(Future.value(icons))).load();
          await (FontLoader(
            'Bridge Capture',
          )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
        });
      }
      final app = _App();
      final boundary = GlobalKey();
      late BuildContext host;
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: font == null ? null : 'Bridge Capture'),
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
      final inbox = ExternalActionInbox(app, host);
      final request = {
        'request_id': 'request-1',
        'caller': 'MCP · fixture',
        'action': 'create_canvas',
        'input': {'title': '线性代数复习', 'open_in_app': false},
      };
      app.api.pending.add(request);
      app.stream.add({'type': 'desk_action'});
      await t.pump();
      await t.pumpAndSettle();
      expect(find.textContaining('线性代数复习'), findsOneWidget);
      expect(app.api.decisions, isEmpty);
      final target = Platform.environment['COURSIVE_BRIDGE_BANNER_CAPTURE'];
      if (target != null) {
        await t.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final im = await render.toImage(pixelRatio: 1.5);
          final bytes = await im.toByteData(format: ui.ImageByteFormat.png);
          await File(target).writeAsBytes(bytes!.buffer.asUint8List());
          im.dispose();
        });
      }
      await t.tap(find.text('忽略'));
      await t.pumpAndSettle();
      expect(app.api.decisions.single, endsWith('/dismiss'));
      app.api.pending.add({...request, 'request_id': 'request-2'});
      app.stream.add({'type': 'desk_action'});
      await t.pump();
      await t.pumpAndSettle();
      await t.tap(find.text('确认执行'));
      await t.pumpAndSettle();
      expect(app.api.decisions.last, endsWith('/request-2/accept'));
      inbox.dispose();
      await app.stream.close();
    },
  );
}
