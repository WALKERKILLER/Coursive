import 'dart:convert';
import 'dart:io';

import 'package:coursive/core/api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
