import 'dart:async';

import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';

class FakeApi extends Api {
  FakeApi() : super('http://127.0.0.1', 'synthetic');
  final writes = <Completer<dynamic>>[];
  Completer<dynamic>? read;
  @override
  Future<dynamic> put(String path, Object body) {
    final c = Completer<dynamic>();
    writes.add(c);
    return c.future;
  }

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) =>
      (read ??= Completer<dynamic>()).future;
}

class FakeApp extends AppState {
  FakeApp(this.client) : super(DaemonService()) {
    agent = {'state': 'ready'};
  }
  final FakeApi client;
  @override
  Api get api => client;
}
