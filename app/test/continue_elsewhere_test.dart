import 'dart:async';

import 'package:coursive/core/contracts.g.dart';
import 'package:coursive/core/study_reference.dart';
import 'package:coursive/features/home/continue_elsewhere.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/desk_capture.dart';

class _Daemon {
  var places = <Map<String, Object?>>[];
  final calls = <String>[];
  final events = StreamController<Map<String, dynamic>>.broadcast();
  Object? failure;

  Future<dynamic> call(String method, String path, [Object? body]) async {
    calls.add('$method $path');
    if (failure case final failure?) throw failure;
    return path == '/api/devices/places' ? {'places': places} : <String, Object?>{};
  }

  void say(String type) => events.add({'type': type});
}

Map<String, Object?> _place(String canvas, {String device = 'desk', String title = 'Proofs', bool arrived = true}) => {
  'device_id': device,
  'device_name': 'Desk',
  'platform': 'linux',
  'title': title,
  'canvas_id': canvas,
  'position_ms': 0,
  'viewport': [10, 20, 300, 200],
  'age_ms': 120000,
  'arrived': arrived,
};

void main() {
  final opened = <PlaceElsewhere>[];
  final boundary = GlobalKey();

  Future<_Daemon> show(
    WidgetTester tester,
    List<Map<String, Object?>> places, {
    Size size = const Size(1000, 500),
    Brightness brightness = Brightness.light,
  }) async {
    opened.clear();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final daemon = _Daemon()..places = places;
    addTearDown(daemon.events.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: RepaintBoundary(
          key: boundary,
          child: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: ContinueElsewhere(
                api: daemon.call,
                events: daemon.events.stream,
                open: (_, place) async => opened.add(place),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return daemon;
  }

  testWidgets('opens what the other device shows now', (tester) async {
    final daemon = await show(tester, [_place('first')]);
    expect(find.text('Proofs'), findsOneWidget);
    expect(find.text(l10n.continueFrom('Desk', l10n.timeMinutesAgo(2))), findsOneWidget);
    daemon.places = [_place('second', title: 'Later')];
    await tester.tap(find.text(l10n.continueHere));
    await tester.pumpAndSettle();
    expect(opened.single.canvasId, 'second');
    expect(opened.single.viewport, [10, 20, 300, 200]);
  });

  testWidgets('waits for the reported version and then opens it', (tester) async {
    final daemon = await show(tester, [_place('board', arrived: false)]);
    await tester.tap(find.text(l10n.continueHere));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(l10n.continueWait('Desk')), findsOneWidget);
    expect(daemon.calls, contains('POST /api/sync/run'));
    daemon.failure = StateError('away');
    await tester.pump(const Duration(seconds: 2));
    expect(opened, isEmpty);
    daemon
      ..failure = null
      ..places = [_place('board')]
      ..say('sync_done');
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(opened.single.arrived, isTrue);
  });

  testWidgets('opens the version here only if there is one', (tester) async {
    final daemon = await show(tester, [_place('board', arrived: false)]);
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await tap(l10n.continueHere);
    await tap(l10n.continueLocal);
    await tester.pumpAndSettle();
    expect(opened.single.canvasId, 'board');

    opened.clear();
    daemon
      ..places = [_place('new', title: '', arrived: false)]
      ..say('places_changed');
    await tester.pumpAndSettle();
    expect(find.text(l10n.continueUnknown), findsOneWidget);
    await tap(l10n.continueHere);
    expect(find.text(l10n.continueWaitNew), findsOneWidget);
    expect(find.text(l10n.continueLocal), findsNothing);
    await tap(l10n.commonCancel);
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
  });

  testWidgets('stays closed until that device shows something else', (tester) async {
    final daemon = await show(tester, [_place('closed')]);
    await tester.tap(find.byTooltip(l10n.commonClose));
    await tester.pumpAndSettle();
    expect(find.text('Proofs'), findsNothing);
    daemon.say('places_changed');
    await tester.pumpAndSettle();
    expect(find.text('Proofs'), findsNothing);
    daemon
      ..places = [_place('other')]
      ..say('places_changed');
    await tester.pumpAndSettle();
    expect(find.text('Proofs'), findsOneWidget);
    daemon
      ..places = []
      ..say('places_changed');
    await tester.pumpAndSettle();
    expect(find.text('Proofs'), findsNothing);
  });

  testWidgets('coming back from another page asks again', (tester) async {
    final daemon = await show(tester, [_place('board')]);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold())));
    await tester.pumpAndSettle();
    daemon.places = [];
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('Proofs'), findsNothing);
  });

  testWidgets('the card fits a narrow dark window with a long title', (tester) async {
    await loadDeskCaptureFonts(tester);
    for (final (size, brightness, name) in [
      (const Size(350, 260), Brightness.dark, 'COURSIVE_CONTINUE_NARROW'),
      (const Size(1000, 140), Brightness.light, 'COURSIVE_CONTINUE_WIDE'),
    ]) {
      await show(
        tester,
        [_place('long $name', title: '线性代数 第十二讲 特征值、特征向量与对角化的完整推导')],
        size: size,
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);
      await captureDeskWidget(tester, boundary, name);
      await tester.pumpWidget(const SizedBox());
    }
  });

  test('a region survives the trip to the canvas', () {
    expect(canvasRegion(canvasRegionId([-10.5, 20, 300, 200])), const Rect.fromLTWH(-10.5, 20, 300, 200));
    for (final bad in ['card', 'view/', 'view/1,2,3', 'view/1,2,0,4', 'view/a,b,c,d', 'view/1,2,Infinity,4']) {
      expect(canvasRegion(bad), isNull);
    }
  });
}
