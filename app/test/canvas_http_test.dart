import 'dart:convert';
import 'dart:io';

import 'package:coursive/core/api.dart';
import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('canvas runs send the selected canvas identity over HTTP', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final api = Api('http://127.0.0.1:${server.port}', 'fixture');
    final observations = <Map>[];
    server.listen((request) async {
      observations.add({
        'method': request.method,
        'path': request.uri.path,
        'auth': request.headers.value(HttpHeaders.authorizationHeader),
        'body': jsonDecode(await utf8.decoder.bind(request).join()),
      });
      request.response.write('{"id":"run"}');
      await request.response.close();
    });
    for (final id in ['lec:fixture', 'nb:0123456789abcdef0123456789abcdef']) {
      final reply = await api.startCanvasRun(id, {'question': 'Read this', 'selection': {'revision': 1}});
      expect(reply['id'], 'run');
      expect(observations.last, {
        'method': 'POST', 'path': '/agent/canvas/runs', 'auth': 'Bearer fixture',
        'body': {'canvas_id': id, 'question': 'Read this', 'selection': {'revision': 1}},
      });
    }
  });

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
        'path': '/${request.uri.pathSegments.join('/')}${request.uri.hasQuery ? '?${request.uri.query}' : ''}',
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
      final owner = step['canvas_id'] as String? ?? id;
      final call = switch (step['operation']) {
        'createCanvasFolder' => api.createCanvasFolder(id, body['path']),
        'listCanvasFolder' => api.listCanvasFolder(id, 'notes'),
        'moveCanvasFile' => api.moveCanvasFile(id, body['path'], body['to']),
        'prepareCanvasMedia' => api.prepareCanvasMedia(owner, body),
        'canvasMediaTask' => api.canvasMediaTask(owner, 'job'),
        'cancelCanvasMedia' => api.cancelCanvasMedia(owner, 'job'),
        'readCanvasDocument' => api.readCanvasDocument(id),
        'readCanvasMemory' => api.canvasMemory(id),
        'listCanvasDrafts' => api.listCanvasDrafts(id),
        'listCanvasCommits' => api.canvasCommits(id),
        'listCanvasSidebarThreads' => api.canvasSidebarThreads(id),
        'readCanvasOriginal' => api.readCanvasOriginal(id, 'reading'),
        'readCanvasCardNote' => api.readCanvasCardNote(id, 'reading'),
        'saveCanvasCardNote' => api.saveCanvasCardNote(
          id,
          'reading',
          body['note_id'],
          body['base_body'],
          body['body'],
        ),
        'readCanvasViewport' => api.readCanvasViewport(id),
        'saveCanvasViewport' => api.saveCanvasViewport(id, body),
        _ => throw StateError('Unknown operation: ${step['operation']}'),
      };
      if (step['status'] < 400) {
        final response = await call;
        expect(response, step['response']);
        if (step['operation'] == 'readCanvasDocument') {
          final document = StudyDocument.fromJson(response as Map);
          addTearDown(document.dispose);
          final saved = document.json();
          for (final key in ['base_hash', 'revision', 'camera', 'layers']) {
            expect(saved[key], response[key], reason: key);
          }
          for (final group in ['objects', 'strokes']) {
            final originals = response[group] as List;
            final serialized = saved[group] as List;
            expect(serialized, hasLength(originals.length));
            for (var i = 0; i < originals.length; i++) {
              for (final key in (originals[i] as Map).keys) {
                expect(
                  serialized[i][key],
                  originals[i][key],
                  reason: '$group[$i].$key',
                );
              }
            }
          }
        }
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
        'body': ?body,
      });
    }
    expect(received, hasLength(cases.length));
  });
}
