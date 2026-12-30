import 'dart:convert';
import 'dart:io';

import 'package:coursive/core/api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('one model probe preserves upstream status and sends only its explicit model', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final calls = <Map>[];
    final statuses = [401, 403, 404, 429];
    server.listen((req) async {
      expect(req.uri.path, '/agent/providers/custom/test');
      expect(req.headers.value('X-Coursive-Settings'), isNull);
      calls.add(jsonDecode(await utf8.decoder.bind(req).join()) as Map);
      req.response.statusCode = statuses[calls.length - 1];
      req.response.write(jsonEncode({'error': 'fixture'}));
      await req.response.close();
    });
    final api = Api('http://127.0.0.1:${server.port}', 'fixture', providerSettingsKey: 'settings-fixture');
    for (final status in statuses) {
      await expectLater(
        api.post('/agent/providers/custom/test', {'model': 'chat-lite'}),
        throwsA(isA<ApiError>().having((e) => e.status, 'status', status)),
      );
    }
    expect(calls, List.filled(statuses.length, {'model': 'chat-lite'}));
  });

  test('only explicit provider settings calls carry the native settings credential', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final headers = <String?>[];
    server.listen((request) async {
      await request.drain<void>();
      headers.add(request.headers.value('X-Coursive-Settings'));
      request.response.write(jsonEncode({}));
      await request.response.close();
    });
    final api = Api('http://127.0.0.1:${server.port}', 'fixture', providerSettingsKey: 'settings-fixture');
    await api.call('PUT', '/agent/providers/example', {});
    await api.call('POST', '/agent/discover', {});
    await api.saveProvider('example', {}, keyOnly: true);
    await api.removeProvider('example');
    await api.discoverProvider({});
    expect(headers, [null, null, 'settings-fixture', 'settings-fixture', 'settings-fixture']);
  });
}
