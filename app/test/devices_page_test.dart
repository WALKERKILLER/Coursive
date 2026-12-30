import 'dart:async';

import 'package:coursive/core/api.dart';
import 'package:coursive/core/contracts.g.dart';
import 'package:coursive/features/settings/device_scan.dart';
import 'package:coursive/features/settings/devices_page.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _grants = {'sync': false, 'presence': true, 'approve': false, 'run': false};

Map<String, Object?> linked(
  String id,
  String name, {
  String state = 'online',
  bool shares = false,
  bool offers = false,
}) => {
  'id': id,
  'name': name,
  'platform': 'android',
  'grants': {..._grants, 'sync': shares},
  'offers': {..._grants, 'sync': offers},
  'state': state,
  'paired_at': 1,
  'last_seen': DateTime.now().millisecondsSinceEpoch,
  'addresses': ['192.0.2.7:7742'],
  'relay': '',
  'relayed': false,
};

class FakeDaemon {
  FakeDaemon({this.computer = true});
  final bool computer;
  var paired = <Map<String, Object?>>[], requests = <Map<String, Object?>>[];
  Map<String, Object?>? joining;
  Map<String, Object?> sync = {'configured': false};
  final calls = <(String, String, Object?)>[];
  final events = StreamController<Map<String, dynamic>>.broadcast();
  final switching = <Map<String, Object?>>[];
  Map<String, Object?> unsent = {'known': true, 'items': 0};
  Map<String, Object?> old = {'active': false, 'since': 1, 'clients': <Object?>[]};
  Object? failure;
  Map<String, Object?>? relay;

  Map<String, Object?> get devices => {
    'self': {'id': 'me', 'name': 'Study desk', 'platform': 'linux'},
    'can_invite': computer,
    'paired': paired,
    'requests': requests,
    'joining': ?joining,
    'relay': ?relay,
  };

  void changed() => events.add({'type': 'devices_changed'});

  Future<dynamic> call(String method, String path, [Object? body]) async {
    calls.add((method, path, body));
    if (failure case final failure? when method != 'GET') throw failure;
    switch ((method, path)) {
      case ('POST', '/api/devices/invitations'):
        return {
          'link': 'coursive://pair?v=1&k=key&c=code&a=192.0.2.1:7742',
          'expires_at': DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch,
        };
      case ('POST', '/api/devices/join'):
        joining = {'id': 'desk', 'state': 'waiting', 'name': '', 'error': ''};
      case ('POST', '/api/devices/claim'):
        break;
      case ('PUT', '/api/devices/relay'):
        relay = {'url': (body! as Map)['url'], 'state': 'ready', 'problem': ''};
      case ('DELETE', '/api/devices/relay'):
        relay = null;
      case ('DELETE', '/api/devices/join'):
        joining = null;
      case ('PUT', '/api/sync'):
        final result = switching.removeAt(0);
        if (result['state'] == 'connected') sync = {'configured': true, 'peer': 'desk', 'peer_name': 'Desk'};
        return {...sync, 'switching': result};
      case ('GET', '/api/sync') || ('POST', '/api/sync/run'):
        return sync;
      case ('DELETE', '/api/devices/shared-token'):
        return old = {'active': false, 'since': 2, 'clients': <Object?>[]};
      case ('GET', '/api/devices/shared-token'):
        return old;
      case ('GET', '/api/sync/unsent'):
        return unsent;
      case ('DELETE', _):
        paired.removeWhere((d) => path.endsWith(d['id']! as String));
      case ('POST', _):
        final request = requests.removeAt(0);
        final answer = body! as Map;
        if (answer['accept'] == true) {
          paired.add(
            linked(
              request['id']! as String,
              request['name']! as String,
              shares: (answer['grants'] as Map)['sync'] == true,
            ),
          );
        }
    }
    return devices;
  }

  List<(String, String, Object?)> get writes => [
    for (final c in calls)
      if (c.$1 != 'GET') c,
  ];
}

void main() {
  Future<void> open(
    WidgetTester tester,
    FakeDaemon daemon, {
    String? scanned,
    Size size = const Size(1000, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(daemon.events.close);
    await tester.pumpWidget(
      MaterialApp(
        home: DevicesPage(
          api: daemon.call,
          events: daemon.events.stream,
          scan: scanned == null ? null : (_) async => scanned,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a computer shows a code, then asks about the device that used it', (tester) async {
    final daemon = FakeDaemon();
    await open(tester, daemon);
    await tester.tap(find.text(l10n.devicesAdd));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(l10n.devicesCode), findsOneWidget);
    expect(daemon.writes.single.$3, {'usb': false});

    daemon.requests = [
      {'id': 'phone', 'name': 'Phone', 'platform': 'android'},
    ];
    daemon.changed();
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(find.descendant(of: dialog, matching: find.text(l10n.devicesRequest('Phone'))), findsOneWidget);
    await tester.tap(find.descendant(of: dialog, matching: find.byType(Switch)));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: dialog, matching: find.text(l10n.devicesAccept)));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    final (_, path, body) = daemon.writes.last;
    expect(path, '/api/devices/requests/phone');
    expect(body, {
      'accept': true,
      'grants': {'sync': false, 'presence': true, 'approve': false, 'run': false},
    });
    expect(find.text(l10n.devicesNotShared), findsOneWidget);
  });

  testWidgets('a request that cannot be accepted stays open with the reason', (tester) async {
    final daemon = FakeDaemon()
      ..requests = [
        {'id': 'phone', 'name': 'Phone', 'platform': 'android'},
      ];
    await open(tester, daemon);
    daemon.failure = StateError('busy elsewhere');
    await tester.tap(find.text(l10n.devicesAccept));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(l10n.devicesRequest('Phone')), findsOneWidget);
    expect(daemon.paired, isEmpty);
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('a scanned code pairs, waits for the library and asks before replacing this one', (tester) async {
    final daemon = FakeDaemon(computer: false);
    await open(tester, daemon, scanned: 'coursive://pair?v=1');
    expect(find.text(l10n.devicesAdd), findsNothing);
    await tester.tap(find.text(l10n.devicesScan));
    await tester.pump();
    await tester.pump();
    expect(find.text(l10n.devicesWaiting), findsOneWidget);

    daemon
      ..joining = {'id': 'desk', 'state': 'accepted', 'name': 'Desk', 'error': ''}
      ..paired = [linked('desk', 'Desk', offers: true)]
      ..switching.addAll([
        {'generation': 1, 'state': 'waiting', 'error': 'preparing'},
        {'generation': 2, 'state': 'confirm_join', 'error': 'two libraries'},
        {'generation': 3, 'state': 'connected'},
      ]);
    daemon.changed();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(l10n.devicesJoining), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('two libraries'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, l10n.syncAdopt));
    await tester.pumpAndSettle();
    final switches = [
      for (final c in daemon.writes)
        if (c.$1 == 'PUT') c.$3! as Map,
    ];
    expect(switches.map((s) => s['peer']), ['desk', 'desk', 'desk']);
    expect(switches.last['confirm_generation'], 2);
    expect(daemon.writes.last.$2, '/api/sync/run');
  });

  testWidgets('pairing never replaces another sync connection by itself', (tester) async {
    final daemon = FakeDaemon(computer: false)
      ..sync = {'configured': true, 'kind': 'webdav', 'url': 'https://dav.example/'}
      ..paired = [linked('desk', 'Desk', offers: true)];
    await open(tester, daemon);
    await tester.tap(find.text(l10n.devicesJoin));
    await tester.pumpAndSettle();
    expect(find.text(l10n.devicesReplaceTitle('Desk')), findsOneWidget);
    await tester.tap(find.text(l10n.commonCancel));
    await tester.pumpAndSettle();
    expect(daemon.writes, isEmpty);
  });

  testWidgets('each device shows one state', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final daemon = FakeDaemon()..paired = [linked('desk', 'Desk', offers: true)];
    await open(tester, daemon);
    Future<void> shows(String text, Map<String, Object?> sync, {String state = 'online'}) async {
      daemon
        ..sync = {'configured': true, 'peer': 'desk', ...sync}
        ..paired = [linked('desk', 'Desk', offers: true, state: state)];
      daemon.changed();
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
    }

    await shows(l10n.devicesSyncingLeft(3), {
      'running': true,
      'progress': {'done': 2, 'total': 5},
    });
    await shows(l10n.devicesUpToDate(l10n.timeJustNow), {
      'last': {'at': now, 'phase': 'complete'},
    });
    await shows('同步出错', {
      'last': {'at': now, 'error': '同步出错'},
    });
    expect(find.text(l10n.commonRetry), findsOneWidget);
    expect(daemon.calls.where((c) => c.$2 == '/api/sync/unsent'), isEmpty);
    await shows(l10n.devicesOffline(l10n.timeJustNow), {}, state: 'offline');
    daemon.unsent = {'known': true, 'items': 3};
    await shows(l10n.devicesOfflineUnsent(3, l10n.timeJustNow), {}, state: 'offline');
    await shows(l10n.devicesRemovedHere, {}, state: 'removed');
    await shows(l10n.devicesCopied, {}, state: 'replaced');
    await tester.tap(find.text(l10n.devicesUseCopy));
    await tester.pumpAndSettle();
    expect(daemon.calls.where((c) => c.$1 == 'POST').last.$2, '/api/devices/claim');
  });

  testWidgets('the old shared code goes only after naming who still uses it', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final daemon = FakeDaemon()
      ..sync = {'configured': true, 'embedded': true}
      ..old = {
        'active': true,
        'since': now,
        'clients': [
          {'name': 'Old tablet', 'address': '192.0.2.8', 'last_seen': now},
          {'name': '', 'address': '192.0.2.9', 'last_seen': now},
          {'name': '', 'address': '127.0.0.1', 'last_seen': now},
        ],
      };
    await open(tester, daemon);
    expect(find.text(l10n.devicesOldSeen('Old tablet', l10n.timeJustNow)), findsOneWidget);
    expect(find.text(l10n.devicesOldSeen('192.0.2.9', l10n.timeJustNow)), findsOneWidget);

    Future<void> retire(String choice) async {
      await tester.ensureVisible(find.text(l10n.devicesOldRetire));
      await tester.tap(find.text(l10n.devicesOldRetire));
      await tester.pumpAndSettle();
      expect(find.textContaining('Old tablet、192.0.2.9、${l10n.devicesOldUsb}'), findsOneWidget);
      await tester.tap(find.text(choice).last);
      await tester.pumpAndSettle();
    }

    await retire(l10n.commonCancel);
    expect(daemon.calls.where((c) => c.$1 == 'DELETE'), isEmpty);
    await retire(l10n.devicesOldRetire);
    expect(daemon.calls.where((c) => c.$1 == 'DELETE').single.$2, '/api/devices/shared-token');
    expect(find.text(l10n.devicesOldTitle), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('each permission changes alone', (tester) async {
    final daemon = FakeDaemon()..paired = [linked('phone', 'Phone', shares: true)];
    await open(tester, daemon);
    await tester.tap(find.text('Phone'));
    await tester.pumpAndSettle();
    for (final (label, grants) in [
      (l10n.devicesPresence, {'sync': true, 'presence': false, 'approve': false, 'run': false}),
      (l10n.devicesApprove, {'sync': true, 'presence': true, 'approve': true, 'run': false}),
      (l10n.devicesRun, {'sync': true, 'presence': true, 'approve': false, 'run': true}),
    ]) {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(daemon.writes.last.$1, 'PATCH');
      expect(daemon.writes.last.$3, grants);
    }
  });

  testWidgets('removing a device says that its copy stays', (tester) async {
    final daemon = FakeDaemon()..paired = [linked('phone', 'Phone', shares: true)];
    await open(tester, daemon);
    expect(find.textContaining('192.0.2.7'), findsNothing);
    await tester.tap(find.text('Phone'));
    await tester.pumpAndSettle();
    expect(find.textContaining('192.0.2.7'), findsOneWidget);
    await tester.tap(find.text(l10n.devicesRemove));
    await tester.pumpAndSettle();
    expect(find.text(l10n.devicesRemoveBody), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, l10n.commonRemove));
    await tester.pumpAndSettle();
    expect(daemon.writes.single.$2, '/api/devices/phone');
    expect(find.text('Phone'), findsNothing);
  });

  testWidgets('the code and a request fit a small dark window', (tester) async {
    final daemon = FakeDaemon();
    await open(tester, daemon, size: const Size(350, 530));
    await tester.tap(find.text(l10n.devicesAdd));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    daemon.requests = [
      {'id': 'phone', 'name': 'A phone with a rather long name', 'platform': 'android'},
    ];
    daemon.changed();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('the camera passes over codes that cannot pair', () {
    expect(DeviceScan.pairs('coursive://pair?v=1&a=x'), isTrue);
    expect(DeviceScan.pairs('{"url":"https://192.0.2.1:7742/","tls_pin":"a","code":"b"}'), isTrue);
    for (final other in [null, '', 'https://example.com', 'coursive://canvas/1', '{"a":1}']) {
      expect(DeviceScan.pairs(other), isFalse);
    }
    expect(const Grants(sync: true, presence: true, approve: false, run: false).toJson()['sync'], isTrue);
  });

  testWidgets('a computer uses a relay once it answers, and stops on request', (tester) async {
    final daemon = FakeDaemon()..paired = [linked('phone', 'Phone')..['relayed'] = true];
    await open(tester, daemon);
    await tester.ensureVisible(find.text(l10n.devicesRelayUse));
    await tester.tap(find.text(l10n.devicesRelayUse));
    await tester.pumpAndSettle();
    final fields = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(fields.first, ' https://relay.example.com ');
    await tester.enterText(fields.last, 'wrong');
    daemon.failure = ApiError(422, 'relay: key');
    await tester.tap(find.text(l10n.devicesConnect));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(AlertDialog), matching: find.text(l10n.devicesRelayRefused)),
      findsOneWidget,
    );
    daemon.failure = null;
    await tester.enterText(fields.last, 'k3y-4-tests');
    await tester.tap(find.text(l10n.devicesConnect));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    final (method, path, body) = daemon.writes.last;
    expect((method, path), ('PUT', '/api/devices/relay'));
    expect(body, {'url': 'https://relay.example.com', 'key': 'k3y-4-tests'});
    expect(find.text(l10n.devicesRelayReady), findsOneWidget);
    expect(find.textContaining('k3y-4-tests'), findsNothing, reason: 'the key is never shown');

    await tester.ensureVisible(find.text('Phone'));
    await tester.tap(find.text('Phone'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.devicesRelayed), findsOneWidget);

    await tester.ensureVisible(find.text(l10n.devicesRelayStop));
    await tester.tap(find.text(l10n.devicesRelayStop));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, l10n.devicesRelayStop));
    await tester.pumpAndSettle();
    expect(daemon.writes.last.$1, 'DELETE');
    expect(find.text(l10n.devicesRelayIntro), findsOneWidget);
  });

  testWidgets('a phone has no relay to set up, and a relay that fails says why', (tester) async {
    await open(tester, FakeDaemon(computer: false));
    expect(find.text(l10n.devicesRelay), findsNothing);
    final daemon = FakeDaemon()
      ..relay = {'url': 'https://relay.example.com', 'state': 'failed', 'problem': 'unreachable'};
    await tester.pumpWidget(const SizedBox());
    await open(tester, daemon);
    expect(find.text(l10n.devicesRelayUnreachable), findsOneWidget);
  });
}
