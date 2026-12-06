import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/features/settings/folder_sync_page.dart';

void main() {
  // The form polls and its text fields blink a cursor, so the tests step frames
  // by hand instead of waiting for the tree to settle.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  testWidgets('resuming sends only the app-level automatic request', (
    tester,
  ) async {
    final api = _ResumeSyncApi();
    final app = _ConnectedApp(api);
    final binding = tester.binding;
    binding.addObserver(app);
    addTearDown(() {
      binding.removeObserver(app);
      app.dispose();
    });
    tester.view.physicalSize = const Size(1000, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(home: FolderSyncPage(api: api.call)));
    await settle(tester);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(api.requests, ['POST /api/sync/folder/resume']);

    await tester.ensureVisible(find.text('立即检查'));
    await tester.tap(find.text('立即检查'));
    await settle(tester);
    expect(api.requests, [
      'POST /api/sync/folder/resume',
      'POST /api/sync/run',
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Android startup waits for the folder bridge before syncing', (
    tester,
  ) async {
    const channel = MethodChannel('coursive/android');
    const folder = 'content://provider/tree/current';
    final bridge = Completer<Map<String, dynamic>>();
    final bridgeCalls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) {
      bridgeCalls.add(call);
      return bridge.future;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final api = _ResumeSyncApi(folder: folder);
    final app = _ConnectedApp(api);
    app.daemon
      ..state = DaemonState.ready
      ..token = 'fixture';
    addTearDown(() async {
      app.dispose();
      await api.events.close();
    });

    final initializing = app.init();
    await tester.pump();
    expect(bridgeCalls.map((call) => call.method), ['syncFolderBridge']);
    expect(bridgeCalls.single.arguments, {'tree': folder});
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(api.requests, isEmpty);

    bridge.complete({'local_folder': folder});
    await tester.pump();
    await initializing;
    await tester.pump();
    expect(api.requests, ['PUT /api/sync', 'POST /api/sync/folder/resume']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a WebDAV account plus selected courses is all the sync needs', (
    tester,
  ) async {
    final calls = <String>[];
    Map? saved;
    Future<dynamic> call(String m, String p, [Object? body]) async {
      calls.add('$m $p');
      if (p == '/api/sync/folder/preview') {
        return {
          'courses': {'pilot': '操作系统期末速成', 'other': '另一门课'},
          'files': 165,
          'bytes': 433000000,
          'local_video_bytes':400000000,'local_document_bytes':33000000,'local_audio_bytes':0,
        };
      }
      if (m == 'PUT') {
        saved = body as Map;
        return {};
      }
      return {'kind': 'folder', 'configured': false};
    }

    tester.view.physicalSize = const Size(1000, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(home: FolderSyncPage(api: call)));
    await settle(tester);
    await tester.enterText(
      find.widgetWithText(TextField, '服务器地址'),
      'https://nas.example.com/dav/',
    );
    await tester.enterText(find.widgetWithText(TextField, '账号'), 'me');
    await tester.enterText(find.widgetWithText(TextField, '应用密码'), 'secret');
    await settle(tester);
    await tester.tap(find.text('刷新课程'));
    await settle(tester);
    expect(find.text('操作系统期末速成'), findsOneWidget);
    await tester.tap(find.text('操作系统期末速成'));
    await settle(tester);
    expect(find.text('所选课程在本机的占用'),findsOneWidget);
    await tester.ensureVisible(find.text('同步视频媒体文件'));
    expect(tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, '同步视频媒体文件')).value, isFalse);
    final password = find.widgetWithText(TextField, '应用密码');
    final connect = find.widgetWithText(FilledButton, '连接并同步');
    expect(tester.widget<TextField>(password).obscureText, isTrue);
    await tester.enterText(password, '');
    await tester.pump();
    expect(tester.widget<FilledButton>(connect).onPressed, isNull);
    await tester.enterText(password, 'secret');
    await tester.pump();
    expect(tester.widget<FilledButton>(connect).onPressed, isNotNull);
    await tester.ensureVisible(find.text('连接并同步'));
    await tester.tap(find.text('连接并同步'));
    await settle(tester);
    expect(find.text('连接课程同步'), findsOneWidget);
    expect(saved, isNull);
    expect(find.textContaining('包含录音、不含视频'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '连接并同步').last);
    await settle(tester);
    expect(saved?['course_ids'], ['pilot']);
    expect(saved?['kind'], 'folder');
    expect(saved?['video'],false);
    expect(saved?['url'], 'https://nas.example.com/dav/');
    expect(saved?['password'], 'secret');
    expect(calls, contains('POST /api/sync/run'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('first folder setup after WebDAV media sync keeps video off', (t) async {
    t.view.physicalSize = const Size(1000, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: FolderSyncPage(api: (m, path, [body]) async => {
      'kind': 'webdav', 'configured': true, 'media': true, 'video': true,
    })));
    await settle(t);
    final tile = find.widgetWithText(SwitchListTile, '同步视频媒体文件');
    await t.ensureVisible(tile);
    expect(t.widget<SwitchListTile>(tile).value, isFalse);
    await t.pumpWidget(const SizedBox());
  });

  for (final value in [true, false, null]) {
    testWidgets('saved folder video choice $value survives loading', (t) async {
      t.view.physicalSize = const Size(1000, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: FolderSyncPage(api: (m, path, [body]) async => {
        'kind': 'folder', 'configured': true, 'media': true, 'video': ?value,
      })));
      await settle(t);
      final tile = find.widgetWithText(SwitchListTile, '同步视频媒体文件');
      await t.ensureVisible(tile);
      expect(t.widget<SwitchListTile>(tile).value, value ?? true);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('course sync only shows progress and results from its configured mode', (t) async {
    t.view.physicalSize = const Size(1000, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var kind = 'webdav', running = true;
    await t.pumpWidget(MaterialApp(home: FolderSyncPage(api: (method, path, [body]) async => {
      'kind': kind, 'configured': true, 'running': running,
      'last': {'at': 10, 'uploaded': 8, 'error': 'last transfer failed'},
    })));
    await settle(t);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('last transfer failed'), findsNothing);
    kind = 'folder';
    await t.pump(const Duration(seconds: 5));
    await t.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    running = false;
    await t.pump(const Duration(seconds: 5));
    await t.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('last transfer failed'), findsOneWidget);
    expect(find.textContaining('已上传 8 项'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('shared folder reconnects without WebDAV credentials', (
    tester,
  ) async {
    Map? saved;
    Future<dynamic> call(String m, String p, [Object? body]) async {
      if (m == 'PUT') saved = body as Map;
      if (p.endsWith('/preview')) {
        return {
          'courses': {'pilot': '操作系统速成'},
        };
      }
      return {
        'kind': 'folder',
        'configured': true,
        'local_folder': '/sync/Coursive',
        'course_ids': ['pilot'],
        'media': true,
        'auto': true,
      };
    }

    tester.view.physicalSize = const Size(1000, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(home: FolderSyncPage(api: call)));
    await settle(tester);
    expect(find.text('/sync/Coursive'), findsOneWidget);
    expect(find.widgetWithText(TextField, '服务器地址'), findsNothing);
    expect(find.text('操作系统速成'), findsOneWidget);
    await tester.ensureVisible(find.text('连接并同步'));
    await tester.tap(find.text('连接并同步'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, '连接并同步').last);
    await settle(tester);
    expect(saved?['local_folder'], '/sync/Coursive');
    expect(saved?['course_ids'], ['pilot']);
    expect(saved?.containsKey('url'), false);
    expect(saved?.containsKey('password'), false);
    await tester.tap(find.text('使用 WebDAV'));
    await settle(tester);
    expect(find.widgetWithText(TextField, '服务器地址'), findsOneWidget);
    expect(find.text('已连接同步文件夹'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the form becomes editable only after loading the saved values', (
    tester,
  ) async {
    final first = Completer<Map>();
    await tester.pumpWidget(
      MaterialApp(
        home: FolderSyncPage(api: (m, p, [body]) async => first.future),
      ),
    );
    expect(find.byType(TextField), findsNothing);
    first.complete({
      'kind': 'folder',
      'configured': true,
      'url': 'https://old.example',
    });
    await settle(tester);
    final field = find.widgetWithText(TextField, '服务器地址');
    await tester.enterText(field, 'https://new.example');
    await tester.pump(const Duration(seconds: 6));
    expect(
      tester.widget<TextField>(field).controller!.text,
      'https://new.example',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Android reopens the configured tree and retains it while previewing another',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const channel = MethodChannel('coursive/android');
      const current = 'content://provider/tree/current';
      const candidate = 'content://provider/tree/candidate';
      final messenger = tester.binding.defaultBinaryMessenger;
      final events = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        events.add(call.method);
        final restore = call.method == 'syncFolderBridge';
        expect(call.arguments[restore ? 'tree' : 'configuredTree'], current);
        return {
          'local_folder': restore ? current : candidate,
          'bridge_url': 'http://127.0.0.1:12345',
          'bridge_token': 'fixture',
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final previews = <String>[];
      Future<dynamic> call(String method, String path, [Object? body]) async {
        expect(method, isNot('PUT'));
        if (path.endsWith('/preview')) {
          previews.add((body as Map)['local_folder'] as String);
          return {
            'courses': {'test': 'Test course'},
          };
        }
        return {
          'configured': true,
          'kind': 'folder',
          'local_folder': current,
          'course_ids': ['test'],
        };
      }

      try {
        await tester.pumpWidget(MaterialApp(home: FolderSyncPage(api: call)));
        await settle(tester);
        await tester.tap(find.text('选择 Syncthing 同步文件夹'));
        await settle(tester);
        expect(events, ['syncFolderBridge', 'pickSyncFolder']);
        expect(previews, [current, candidate]);
        expect(find.text('已连接同步文件夹'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets(
      'directory picker cancel, rejected preview and confirmed save on ${platform.name}',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        final android = platform == TargetPlatform.android;
        final channel = MethodChannel(
          android ? 'coursive/android' : 'plugins.flutter.io/file_selector',
        );
        final messenger = tester.binding.defaultBinaryMessenger;
        final path = android
            ? 'content://provider/tree/selected'
            : '/sync/Coursive';
        Object? choice;
        var picks = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, android ? 'pickSyncFolder' : 'getDirectoryPath');
          picks++;
          return choice;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        tester.view.physicalSize = const Size(1000, 2200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final previews = <Map>[];
        Map? saved;
        var reject = true;
        Future<dynamic> call(
          String method,
          String route, [
          Object? body,
        ]) async {
          if (route.endsWith('/preview')) {
            previews.add(body as Map);
            if (reject) throw StateError('folder unavailable');
            return {
              'courses': {'test': 'Test course'},
            };
          }
          if (method == 'PUT') saved = body as Map;
          return {
            'configured': true,
            'kind': 'folder',
            'url': 'https://saved.example',
            'user': 'local',
          };
        }

        try {
          await tester.pumpWidget(MaterialApp(home: FolderSyncPage(api: call)));
          await settle(tester);
          final pick = find.text('选择 Syncthing 同步文件夹');
          await tester.tap(pick);
          await settle(tester);
          expect(picks, 1);
          expect(previews, isEmpty);
          expect(saved, isNull);
          choice = android
              ? {
                  'local_folder': path,
                  'bridge_url': 'http://127.0.0.1:12345',
                  'bridge_token': 'fixture',
                }
              : path;
          await tester.tap(pick);
          await settle(tester);
          expect(find.textContaining('folder unavailable'), findsOneWidget);
          expect(saved, isNull);
          reject = false;
          await tester.tap(find.text('刷新课程'));
          await settle(tester);
          await tester.tap(find.text('Test course'));
          await settle(tester);
          await tester.ensureVisible(find.text('连接并同步'));
          await tester.tap(find.text('连接并同步'));
          await settle(tester);
          expect(saved, isNull);
          await tester.tap(find.widgetWithText(FilledButton, '连接并同步').last);
          await settle(tester);
          expect(saved, previews.last);
          expect(saved?['local_folder'], path);
          expect(saved?['course_ids'], ['test']);
          expect(saved!.keys, isNot(contains('url')));
          expect(saved!.keys, isNot(contains('password')));
          if (android) expect(saved?['bridge_token'], 'fixture');
        } finally {
          await tester.pumpWidget(const SizedBox());
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }
}

class _ConnectedApp extends AppState {
  _ConnectedApp(this.api) : super(DaemonService());

  @override
  final Api api;

  @override
  bool get connected => true;
}

class _ResumeSyncApi extends Api {
  _ResumeSyncApi({this.folder}) : super('http://localhost', '');

  final String? folder;
  final requests = <String>[];
  final events = StreamController<Map<String, dynamic>>.broadcast();

  Map<String, dynamic> get status => {
    'kind': 'folder',
    'configured': true,
    'auto': false,
    if (folder != null) 'local_folder': folder,
  };

  @override
  Future<dynamic> call(String method, String path, [Object? body]) async {
    if (method == 'POST') requests.add('$method $path');
    return status;
  }

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async =>
      switch (path) {
        '/api/sync' => status,
        '/api/courses' || '/api/jobs' => [],
        _ => <String, dynamic>{},
      };

  @override
  Future<dynamic> put(String path, Object body) async {
    requests.add('PUT $path');
    return status;
  }

  @override
  Stream<Map<String, dynamic>> sse(
    String path, {
    String method = 'GET',
    Object? body,
  }) => events.stream;
}
