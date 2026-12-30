import 'dart:convert';
import 'dart:io';

import 'package:coursive/core/api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('event framing survives proxy line endings and split UTF-8', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final served = server.first.then((request) async {
      expect(request.headers.value(HttpHeaders.acceptHeader), 'text/event-stream');
      expect(request.headers.value(HttpHeaders.authorizationHeader), 'Bearer fixture');
      request.response.headers.contentType = ContentType('text', 'event-stream');
      final bytes = utf8.encode(
        ': ping\r\n\r\n'
        'data:{"type":"text",\r\n'
        'data: "delta":"画布"}\r\n\r\n'
        'data: malformed\n\n'
        'data: {"type":"done","stats":{}}\n\n'
        'data: {"type":"incomplete"}',
      );
      for (final byte in bytes) {
        request.response.add([byte]);
        await request.response.flush();
      }
      await request.response.close();
    });
    final api = Api('http://127.0.0.1:${server.port}', 'fixture');
    expect(await api.sse('/agent/chat', method: 'POST', body: {}).toList(), [
      {'type': 'text', 'delta': '画布'},
      {'type': 'done', 'stats': <dynamic, dynamic>{}},
    ]);
    await served;
  });

  test('events resume after the last one received and report a gap', () async {
    final api = _Feed([
      [
        {'type': 'hello', 'id': 'run-4'},
        {'type': 'job', 'id': 'run-5'},
      ],
      [
        {'type': 'hello'},
        {'type': 'job', 'id': 'run-6'},
      ],
      [
        {'type': 'hello'},
        {'type': 'resync', 'id': 'next-1'},
      ],
    ]);
    addTearDown(api.close);
    final types = await api.daemonEvents().take(6).map((e) => e['type']).toList();
    expect(types, ['hello', 'job', 'hello', 'job', 'hello', 'resync']);
    expect(api.paths, ['/api/events', '/api/events?after=run-5', '/api/events?after=run-6']);
  });

  test('a first connection that fails leaves a gap to reload', () async {
    final api = _Feed([
      null,
      [
        {'type': 'hello', 'id': 'run-1'},
        {'type': 'job', 'id': 'run-2'},
      ],
    ]);
    addTearDown(api.close);
    expect(await api.daemonEvents().take(3).map((e) => e['type']).toList(), ['hello', 'resync', 'job']);
  });

  test('cancelling stops the retries', () async {
    final api = _Feed([null, null]);
    addTearDown(api.close);
    final events = api.daemonEvents().listen((_) {});
    await pumpEventQueue();
    await events.cancel();
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(api.paths, hasLength(1));
  });
}

/// Serves one connection after another. Null fails to connect.
class _Feed extends Api {
  _Feed(this.connections) : super('', '');
  final List<List<Map<String, dynamic>>?> connections;
  final paths = <String>[];

  @override
  Stream<Map<String, dynamic>> sse(String path, {String method = 'GET', Object? body}) {
    final next = connections[paths.length];
    paths.add(path);
    return next == null ? Stream.error(StateError('offline')) : Stream.fromIterable(next);
  }
}
