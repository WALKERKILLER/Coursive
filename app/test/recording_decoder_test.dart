import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coursive/core/api.dart';
import 'package:coursive/features/player/lecture_player.dart';
import 'package:coursive/theme/prefs.dart';

class _Events extends Fake implements PlayerStream {
  @override
  Stream<Duration> get position => const Stream.empty();
  @override
  Stream<Duration> get duration => const Stream.empty();
  @override
  Stream<Duration> get buffer => const Stream.empty();
  @override
  Stream<bool> get playing => const Stream.empty();
  @override
  Stream<bool> get buffering => const Stream.empty();
  @override
  Stream<bool> get completed => const Stream.empty();
  @override
  Stream<double> get rate => const Stream.empty();
  @override
  Stream<double> get volume => const Stream.empty();
  @override
  Stream<String> get error => const Stream.empty();
}

class _Decoder extends Fake implements Player {
  _Decoder(this.released);
  final void Function() released;
  final opened = <Media>[];
  final pauses = <bool>[];
  Completer<void>? closing;
  @override
  final stream = _Events();
  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opened.add(playable as Media);
  }

  @override
  Future<void> dispose() async {
    await closing?.future;
    released();
  }

  @override
  Future<void> play() async => pauses.add(false);
  @override
  Future<void> pause() async => pauses.add(true);
  @override
  Future<void> seek(Duration duration) async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> setRate(double rate) async {}
}

class _LectureApi extends Api {
  _LectureApi() : super('http://127.0.0.1:9', '');
  final requests = <String>[];
  String version = 'first';

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    requests.add(path);
    if (path.endsWith('/transcript')) {
      return [{'text': version}];
    }
    if (path.endsWith('/media')) {
      return {
        'streams': [
          {'label': 'Main', 'url': 'memory://one'},
          {'label': 'Board', 'url': 'memory://two'},
        ],
        'duration': 600,
      };
    }
    if (path == '/api/lectures/course') {
      return {
        'lecture': {'id': 'course'},
        'bookmarks': [{'label': version}],
        'notes': [{'body': version}],
        'timeline': [{'title': version}],
      };
    }
    return [];
  }

  @override
  Future<dynamic> put(String path, Object body) async => {};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('synced chapters, notes and bookmarks update an idle recording', () async {
    SharedPreferences.setMockInitialValues({});
    final api = _LectureApi();
    final player = LecturePlayer(
      api: api,
      lectureId: 'course',
      opensInCanvas: true,
      prefs: await UiPrefs.load(),
      createDecoder: () => throw StateError('unexpected decoder'),
    );
    addTearDown(player.close);
    await player.load();
    await Future<void>.delayed(Duration.zero);
    expect(player.chapters.single.title, 'first');
    final opening = [...api.requests];
    api.requests.clear();
    api.version = 'synced';
    await player.reloadSyncedState();
    expect(player.chapters.single.title, 'synced');
    expect(player.notes.single.body, 'synced');
    expect(player.bookmarks.single.label, 'synced');
    expect(player.segments.single.text, 'synced');
    expect(api.requests, ['/api/lectures/course', '/api/lectures/course/transcript']);
    expect(opening, isNot(contains('/api/lectures/course/courseware')));
    expect(player.video, isNull);
  });

  test('opening a lecture loads metadata; a floating second angle reuses its decoder', () async {
    SharedPreferences.setMockInitialValues({});
    final created = <_Decoder>[];
    final ctl = LecturePlayer(
      api: _LectureApi(),
      lectureId: 'course',
      opensInCanvas: true,
      prefs: await UiPrefs.load(),
      attachVideo: (_) => null,
      createDecoder: () {
        final decoder = _Decoder(() {});
        created.add(decoder);
        return decoder;
      },
    );
    await ctl.load();
    expect(ctl.sources, hasLength(2));
    expect(created, isEmpty);
    await ctl.play();
    expect(created, hasLength(1));
    await ctl.setPip(1);
    expect(ctl.pipIdx, 1);
    expect(created.single.opened.last.uri, 'memory://two');
    await ctl.setPip(null);
    expect(ctl.pipIdx, isNull);
    expect(created.single.opened.last.uri, 'memory://one');
    await ctl.close();
  });

  test('visible recordings, focus transitions and paused citations share only one decoder', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await UiPrefs.load();
    final decoders = <_Decoder>[];
    int live = 0, peak = 0;
    final api = Api('http://127.0.0.1:9', '');
    LecturePlayer controller() => LecturePlayer(
      api: api,
      lectureId: '',
      prefs: prefs,
      attachVideo: (_) => null,
      createDecoder: () {
        live++;
        if (live > peak) peak = live;
        final decoder = _Decoder(() => live--);
        decoders.add(decoder);
        return decoder;
      },
    );
    final first = controller(), second = controller();
    final material = Source(label: 'Recording', uri: 'memory://recording');
    await first.openMaterial(material, 2300);
    await second.openMaterial(material, 5000);
    first.attachView();
    second.attachView();
    expect(live, 0);
    await first.play();
    expect(decoders.single.opened.single.start?.inMilliseconds, 2300);
    await first.pause();
    expect(live, 1);
    await first.seek(6400);
    decoders.single.closing = Completer<void>();
    final handoff = second.playFrom(9800);
    await Future<void>.delayed(Duration.zero);
    expect(decoders, hasLength(1));
    decoders.single.closing!.complete();
    await handoff;
    expect(decoders, hasLength(2));
    expect(decoders.last.opened.single.start?.inMilliseconds, 9800);
    expect(first.positionMs, 6400);
    second.detachView();
    second.attachView(); // the focused reader adopts the same controller
    await Future<void>.delayed(Duration.zero);
    expect(live, 1);
    second.detachView();
    await Future<void>.delayed(Duration.zero);
    expect(live, 0);
    await first.play();
    expect(decoders.last.opened.single.start?.inMilliseconds, 6400);
    await second.showFrameAt(12500);
    expect(decoders.last.opened.single.start?.inMilliseconds, 12500);
    expect(decoders.last.pauses, [true]);
    expect(peak, 1);
    await first.close();
    await second.close();
    expect(live, 0);
  });
}
