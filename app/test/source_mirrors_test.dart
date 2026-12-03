import 'package:coursive/features/sources/source_mirrors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Plays the daemon's 下载线路 routes: the PUT and the speed test answer
/// with the new state, as the daemon does.
class MirrorsApi {
  final requests = <String>[];
  String mode = 'auto';
  List<Map<String, dynamic>> custom = [];
  bool tested = false;

  Map<String, dynamic> get state => {
    'mode': mode,
    'using': tested ? 'ghfast' : '',
    'mirrors': [
      {
        'id': 'direct',
        'name': 'GitHub 直连',
        'template': '',
        'kinds': ['raw', 'release', 'archive'],
      },
      {
        'id': 'ghfast',
        'name': 'ghfast.top',
        'template': 'https://ghfast.top/{url}',
        'kinds': ['raw', 'release', 'archive'],
      },
      for (final m in custom) {...m, 'custom': true},
    ],
    'test': tested
        ? {
            'at': DateTime.now().toUtc().toIso8601String(),
            'results': [
              {'id': 'direct', 'ok': false, 'error': '超时', 'latency_ms': 0, 'speed': 0},
              {'id': 'ghfast', 'ok': true, 'latency_ms': 120, 'speed': 2048},
            ],
          }
        : null,
  };

  Future<dynamic> call(String method, String path, [Object? body]) async {
    requests.add('$method $path');
    if (method == 'PUT') {
      final b = body as Map;
      mode = '${b['mode']}';
      custom = [for (final m in b['custom'] as List) (m as Map).cast<String, dynamic>()];
    }
    if (method == 'POST') tested = true;
    return state;
  }
}

void main() {
  testWidgets('下载线路 tests the routes, picks one and adds a custom mirror', (tester) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = MirrorsApi();
    var changed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: MirrorsPage(api: api.call, changed: () => changed++),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('未测速'), findsWidgets);
    expect(find.text('按测速结果最快的优先，失败时依次换下一条'), findsOneWidget);

    await tester.tap(find.text('测速'));
    await tester.pumpAndSettle();
    expect(find.text('120 ms · 2.0 KB/s'), findsOneWidget);
    expect(find.text('不可用：超时'), findsOneWidget);
    expect(find.text('正在使用 ghfast.top'), findsOneWidget);

    await tester.tap(find.text('GitHub 直连'));
    await tester.pumpAndSettle();
    expect(api.mode, 'direct');

    await tester.enterText(find.widgetWithText(TextField, '名称'), '学校镜像');
    await tester.enterText(find.widgetWithText(TextField, '地址'), 'https://mirror.example.edu/{url}');
    await tester.pump();
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    expect(api.custom, [
      {
        'id': 'custom-1',
        'name': '学校镜像',
        'template': 'https://mirror.example.edu/{url}',
        'kinds': ['raw', 'release', 'archive'],
      },
    ]);
    expect(find.text('自定义 · 未测速'), findsOneWidget);

    // Removing the chosen mirror falls back to 自动.
    await tester.tap(find.text('学校镜像'));
    await tester.pumpAndSettle();
    expect(api.mode, 'custom-1');
    await tester.tap(find.byTooltip('移除'));
    await tester.pumpAndSettle();
    expect(api.mode, 'auto');
    expect(api.custom, isEmpty);
    expect(api.requests, [
      'GET /api/sources/market/mirrors',
      'POST /api/sources/market/mirrors/test',
      'PUT /api/sources/market/mirrors',
      'PUT /api/sources/market/mirrors',
      'PUT /api/sources/market/mirrors',
      'PUT /api/sources/market/mirrors',
    ]);
    expect(changed, 5);
  });
}
