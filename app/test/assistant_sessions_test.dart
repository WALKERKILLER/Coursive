import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:coursive/core/app_state.dart';
import 'package:coursive/features/assistant/assistant_controller.dart';
import 'assistant_preferences_test.dart' show FakeApi, FakeApp;

class _SessionApi extends FakeApi {
  final reads = <String, Completer<dynamic>>{};
  final sent = <Map>[];
  StreamController<Map<String, dynamic>>? stream;
  final abort = Completer<dynamic>();

  @override
  Future<dynamic> post(String path, [Object? body, Duration? timeout]) =>
      abort.future;

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) =>
      (reads[path] = Completer<dynamic>()).future;

  @override
  Stream<Map<String, dynamic>> sse(
    String path, {
    String method = 'GET',
    Object? body,
  }) async* {
    sent.add(body as Map);
    if (stream case final source?) {
      yield* source.stream;
      return;
    }
    yield {'type': 'start', 'session_id': 'created'};
    yield {'type': 'done'};
  }

  void finish(String id, {String? pack}) =>
      reads['/agent/sessions/$id']!.complete({
        'kind': pack == null ? 'chat' : 'course',
        if (pack != null) 'course_id': pack,
        'stats': {'topic': id},
        'messages': [
          {'role': 'user', 'text': id},
        ],
      });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _SessionApi api;
  late AssistantController agent;
  setUp(() {
    api = _SessionApi();
    final app = FakeApp(api);
    agent = AssistantController(app, ScreenContext(), PlayerHub());
    addTearDown(app.dispose);
    addTearDown(agent.dispose);
  });

  for (final fails in [false, true]) {
    test(
      'late history cannot replace the selected messages or scope (error: $fails)',
      () async {
        final old = agent.openSession('a');
        final next = agent.openSession('b');
        api.finish('b', pack: 'math');
        await next;
        if (fails) {
          api.reads['/agent/sessions/a']!.completeError(StateError('offline'));
        } else {
          api.finish('a', pack: 'physics');
        }
        await old;
        expect(agent.sessionId, 'b');
        expect(agent.messages.single.text, 'b');
        expect(agent.course?.id, 'math');
        expect(agent.stats?['topic'], 'b');
      },
    );
  }

  test(
    'pack binding is sent once, then the session id owns the next turn',
    () async {
      await agent.openCourseAgent('pack', 'Pack', fresh: true);
      await agent.send('first');
      await agent.send('second');
      expect(api.sent[0]['course_id'], 'pack');
      expect(api.sent[0].containsKey('session_id'), isFalse);
      expect(api.sent[1]['session_id'], 'created');
      expect(api.sent[1].containsKey('course_id'), isFalse);
      agent.newPlainChat();
      await agent.send('another');
      expect(api.sent[2].containsKey('session_id'), isFalse);
      expect(api.sent[2].containsKey('course_id'), isFalse);
    },
  );

  test('a delayed stop cannot cancel a response in the next session', () async {
    final first = api.stream = StreamController<Map<String, dynamic>>();
    final a = agent.send('first');
    await Future<void>.delayed(Duration.zero);
    first.add({'type': 'start', 'session_id': 'a'});
    await Future<void>.delayed(Duration.zero);
    final stopping = agent.stop();
    await first.close();
    await a;
    agent.newPlainChat();
    final second = api.stream = StreamController<Map<String, dynamic>>();
    final b = agent.send('second');
    await Future<void>.delayed(Duration.zero);
    second.add({'type': 'start', 'session_id': 'b'});
    await Future<void>.delayed(Duration.zero);
    api.abort.complete({});
    await Future<void>.delayed(Duration.zero);
    expect(agent.busy, isTrue);
    expect(second.hasListener, isTrue);
    second.add({'type': 'text', 'delta': 'reply for b'});
    await second.close();
    await stopping;
    await b;
    expect(agent.sessionId, 'b');
    expect(agent.messages.last.blocks.single.text, 'reply for b');
  });

  test('new chat cancels an outstanding pack selection', () async {
    final open = agent.openCourseAgent('pack', 'Pack');
    agent.newPlainChat();
    api.reads['/agent/sessions']!.complete([]);
    await open;
    expect(agent.course, isNull);
    await agent.send('free chat');
    expect(api.sent.single, isNot(contains('course_id')));
    expect(api.sent.single, isNot(contains('agent')));
  });

  test(
    'startup can resume a historical thread without overriding a new chat',
    () async {
      final load = agent.loadBot(openThread: true);
      api.reads['/agent/bot']!.complete({'session_id': 'legacy'});
      await Future<void>.delayed(Duration.zero);
      expect(agent.sessionId, 'legacy');
      agent.newPlainChat();
      api.finish('legacy');
      await load;
      expect(agent.messages, isEmpty);
      expect(agent.sessionId, isNull);
      expect(agent.loadingSession, isFalse);
    },
  );
}
