import 'dart:async';

import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/contracts.g.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/features/courses/download_sheet.dart';
import 'package:coursive/features/downloads/remote_work.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'support/desk_capture.dart';

const _none = {'sync': false, 'presence': true, 'approve': false, 'run': false};

Map<String, Object?> _device(String id, {String state = 'online', bool runs = true, bool dials = true}) => {
  'id': id,
  'name': id,
  'platform': 'linux',
  'grants': _none,
  'offers': {..._none, 'run': runs},
  'state': state,
  'paired_at': 1,
  'last_seen': 1,
  'addresses': [if (dials) '192.0.2.7:7742'],
  'relay': '',
  'relayed': false,
};

Map<String, Object?> _item(
  String id,
  String state, {
  String kind = 'slides',
  String reason = '',
  double progress = 0,
}) => {
  'id': id,
  'device_id': 'Desk',
  'device_name': 'Desk',
  'lecture_id': 'limits-$id',
  'title': '第 $id 讲 极限的定义',
  'kind': kind,
  'state': state,
  'reason': reason,
  'progress': progress,
  'expires_at': DateTime.now().add(const Duration(hours: 5, minutes: 30, seconds: 30)).millisecondsSinceEpoch,
};

class _Daemon {
  var devices = <Map<String, Object?>>[], work = <Map<String, Object?>>[];
  final calls = <(String, String, Object?)>[];
  final events = StreamController<Map<String, dynamic>>.broadcast();
  Object? failure;

  Future<dynamic> call(String method, String path, [Object? body]) async {
    calls.add((method, path, body));
    if (failure case final failure?) throw failure;
    if (path == '/api/devices') {
      return {
        'self': {'id': 'me', 'name': 'Phone', 'platform': 'android'},
        'can_invite': false,
        'paired': devices,
        'requests': <Object?>[],
      };
    }
    if (method == 'DELETE') work = [];
    return {'work': work};
  }
}

void main() {
  final boundary = GlobalKey();

  Future<void> show(WidgetTester tester, Widget child, Size size, {Brightness brightness = Brightness.light}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppState(DaemonService());
    app.health = {'ffmpeg': false};
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: app,
        child: RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(body: child),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('only a device in reach that takes work is offered', () async {
    final daemon = _Daemon()
      ..devices = [
        _device('Desk'),
        _device('Away', state: 'offline'),
        _device('Closed', runs: false),
        _device('Phone', dials: false),
        _device('Gone', state: 'removed'),
      ];
    expect([for (final d in await workDevices(daemon.call)) d.id], ['Desk', 'Away']);
    daemon.failure = StateError('off');
    expect(await workDevices(daemon.call), isEmpty);
  });

  testWidgets('the sheet sends what the other device can sync back', (tester) async {
    (LinkedDevice?, List<String>)? picked;
    await loadDeskCaptureFonts(tester);
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => picked = await showModalBottomSheet<(LinkedDevice?, List<String>)>(
            context: context,
            isScrollControlled: true,
            builder: (_) => DownloadSheet(
              count: 1,
              title: '第一讲 极限的定义',
              initial: const {'video', 'slides', 'transcript'},
              deleteVideo: true,
              devices: [
                LinkedDevice.fromJson(_device('书房电脑')),
                LinkedDevice.fromJson(_device('Mac', state: 'offline')),
              ],
            ),
          ),
          child: const Text('open'),
        ),
      ),
      const Size(420, 860),
    );
    Future<void> open() async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    await open();
    // Without ffmpeg this device cannot transcribe.
    expect(find.text(l10n.downloadNeedsFfmpeg), findsOneWidget);
    await tester.tap(find.text(l10n.downloadStart));
    await tester.pumpAndSettle();
    expect(picked!.$1, isNull);
    expect(picked!.$2, ['video', 'slides']);

    await open();
    await tester.tap(find.text(l10n.remoteWorkOn('书房电脑')).first);
    await tester.pumpAndSettle();
    expect(find.text(l10n.remoteWorkNoVideo), findsOneWidget);
    expect(find.text(l10n.downloadDeleteVideoAfterAsr), findsNothing);
    expect(tester.takeException(), isNull);
    await captureDeskWidget(tester, boundary, 'REMOTE_WORK_SHEET');
    // A phone on its side still reaches the button.
    tester.view.physicalSize = const Size(780, 360);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();
    expect(picked!.$1!.id, '书房电脑');
    expect(picked!.$2, ['slides', 'transcript']);
  });

  for (final (brightness, width) in [(Brightness.light, 420.0), (Brightness.dark, 900.0)]) {
    testWidgets('each request says where it stands ($width)', (tester) async {
      final daemon = _Daemon()
        ..work = [
          _item('1', 'waiting'),
          _item('2', 'unknown'),
          _item('3', 'accepted', kind: 'transcript', progress: 0.42),
          _item('4', 'arriving'),
          _item('5', 'done'),
          _item('6', 'failed', kind: 'transcript', reason: '没有可用的识别服务'),
          _item('7', 'expired'),
        ];
      addTearDown(daemon.events.close);
      final work = RemoteWork(daemon.call, daemon.events.stream);
      addTearDown(work.dispose);
      await loadDeskCaptureFonts(tester);
      await show(
        tester,
        CustomScrollView(slivers: [RemoteWorkSection(work: work, pad: 16)]),
        Size(width, 860),
        brightness: brightness,
      );
      for (final text in [
        l10n.remoteWorkWaiting('Desk', l10n.durationHoursMinutesShort(5, 30)),
        l10n.remoteWorkUnknown('Desk'),
        l10n.remoteWorkProgress('Desk', 42),
        l10n.remoteWorkArriving('Desk'),
        l10n.remoteWorkDone,
        '没有可用的识别服务',
        l10n.remoteWorkExpired('Desk'),
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(tester.takeException(), isNull);
      await captureDeskWidget(tester, boundary, 'REMOTE_WORK_${brightness.name.toUpperCase()}');

      // Only a request that was not sent can be canceled.
      expect(find.byTooltip(l10n.commonCancel), findsOneWidget);
      expect(find.byTooltip(l10n.commonRetry), findsNWidgets(2));
      daemon.calls.clear();
      await tester.tap(find.byTooltip(l10n.commonRetry).first);
      await tester.pumpAndSettle();
      expect(daemon.calls.first.$3, {
        'device_id': 'Desk',
        'capability': 'download.start',
        'args': [
          {'lecture_id': 'limits-6', 'kind': 'transcript'},
        ],
      });
      expect((daemon.calls[1].$1, daemon.calls[1].$2), ('DELETE', '/api/devices/work/6'));
      expect(find.byType(RemoteWorkTile), findsNothing);

      daemon.work = [_item('8', 'accepted')];
      daemon.events.add({'type': 'device_work'});
      await tester.pumpAndSettle();
      expect(find.text(l10n.remoteWorkRunning('Desk')), findsOneWidget);
      expect(find.text(l10n.remoteWorkClear), findsNothing);
    });
  }
}
