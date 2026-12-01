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
      final bytes = utf8.encode(': ping\r\n\r\n'
          'data:{"type":"text",\r\n'
          'data: "delta":"画布"}\r\n\r\n'
          'data: malformed\n\n'
          'data: {"type":"done","stats":{}}\n\n'
          'data: {"type":"incomplete"}');
      for (final byte in bytes) {
        request.response.add([byte]);
        await request.response.flush();
      }
      await request.response.close();
    });
    final api = Api('http://127.0.0.1:${server.port}', 'fixture');
    expect(await api.sse('/agent/chat', method: 'POST', body: {}).toList(), [
      {'type': 'text', 'delta': '画布'},
      {'type': 'done', 'stats': {}},
    ]);
    await served;
  });
}
