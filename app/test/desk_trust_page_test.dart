import 'package:coursive/core/api.dart';
import 'package:coursive/features/settings/desk_trust_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/desk_capture.dart';

class _Policy extends Api {
  _Policy() : super('http://127.0.0.1:9', 'fixture');
  String mode = 'ask';
  final writes = <Object>[];
  Map get status => {
    'policy': {'mode': mode},
    'recent': [
      {
        'time': '2026-12-01T09:10:00Z',
        'action': 'propose',
        'target': 'nb:fixture',
        'result': 'pending',
        'summary': '2 项卡片或连线操作',
      },
    ],
  };
  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    if (path == '/api/desk-bridge/receipts' && query?['diagnostics'] == '1') {
      return {'receipts': <dynamic>[], 'unreadable_count': 2};
    }
    return status;
  }
  @override
  Future<dynamic> put(String path, Object body) async {
    writes.add(body);
    mode = (body as Map)['mode'] as String;
    return status;
  }
}

void main() {
  testWidgets(
    'shows effective trust, audit summaries and one-click revocation',
    (t) async {
      final api = _Policy();
      final capture = GlobalKey();
      await loadDeskCaptureFonts(t);
      t.view.physicalSize = const Size(980, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      Future<void> open() async {
        await t.pumpWidget(
          RepaintBoundary(
            key: capture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: DeskTrustPage(api: api),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      await open();
      expect(
        t
            .widget<RadioGroup<String>>(find.byType(RadioGroup<String>))
            .groupValue,
        'ask',
      );
      await t.tap(find.text('信任指定画布或课程'));
      await t.pumpAndSettle();
      await t.tap(find.text('完全信任已配对的本机助手'));
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
      await open();
      expect(
        t
            .widget<RadioGroup<String>>(find.byType(RadioGroup<String>))
            .groupValue,
        'full',
      );
      expect(find.text('有 2 份回执无法读取，已跳过。'), findsOneWidget);
      expect(find.text('propose · pending'), findsOneWidget);
      expect(find.textContaining('nb:fixture'), findsOneWidget);
      expect(find.textContaining('2 项卡片或连线操作'), findsOneWidget);
      expect(find.textContaining('离线转写'), findsOneWidget);
      expect(find.textContaining('凭据变化'), findsOneWidget);
      expect(find.textContaining('手写画面'), findsOneWidget);
      await captureDeskWidget(t, capture, 'COURSIVE_TRUST_CAPTURE');
      await t.tap(find.text('撤销已有授权，切回每次确认'));
      await t.pumpAndSettle();
      expect(
        t
            .widget<RadioGroup<String>>(find.byType(RadioGroup<String>))
            .groupValue,
        'ask',
      );
      expect(api.writes, [
        {'mode': 'canvas'},
        {'mode': 'full'},
        {'mode': 'ask'},
      ]);
    },
  );
}
