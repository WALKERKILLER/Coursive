import 'dart:convert';
import 'dart:io';

import 'package:coursive/core/api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('canvas HTTP adapters match the authenticated daemon fixture', () async {
    final cases = jsonDecode(
      await File('../daemon/internal/server/testdata/canvas-library/http.json')
          .readAsString(),
    ) as List;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final received = <Map>[];
    server.listen((request) async {
      final step = cases[received.length];
      final text = await utf8.decoder.bind(request).join();
      received.add({
        'method': request.method,
        'path': '/${request.uri.pathSegments.join('/')}',
        'auth': request.headers.value(HttpHeaders.authorizationHeader),
        if (text.isNotEmpty) 'body': jsonDecode(text),
      });
      request.response
        ..statusCode = step['status']
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(step['response']));
      await request.response.close();
    });
    final api = Api('http://127.0.0.1:${server.port}', 'fixture');
    const id = 'nb:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    for (final step in cases) {
      final body = step['body'];
      final call = switch (step['operation']) {
        'readCanvasCardNote' => api.readCanvasCardNote(id, 'reading'),
        'saveCanvasCardNote' => api.saveCanvasCardNote(
          id,
          'reading',
          body['document_id'],
          body['base_body'],
          body['body'],
        ),
        'readCanvasViewport' => api.readCanvasViewport(id),
        'saveCanvasViewport' => api.saveCanvasViewport(id, body),
        _ => throw StateError('Unknown operation: ${step['operation']}'),
      };
      if (step['status'] < 400) {
        expect(await call, step['response']);
      } else {
        await expectLater(
          call,
          throwsA(
            isA<ApiError>()
                .having((e) => e.status, 'status', step['status'])
                .having((e) => e.message, 'error', step['response']['error']),
          ),
        );
      }
      expect(received.last, {
        'method': step['method'],
        'path': step['path'],
        'auth': 'Bearer fixture',
        if (body != null) 'body': body,
      });
    }
    expect(received, hasLength(cases.length));
  });
}
