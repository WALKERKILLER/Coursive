import 'dart:async';

import 'package:flutter/widgets.dart';

import 'desktop_window.dart';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'android_bridge.dart';
import 'daemon_service.dart';
import 'models.dart';
import '../l10n/l10n.dart';

/// Global app state fed by daemon's SSE event stream.
class AppState extends ChangeNotifier
    with WidgetsBindingObserver, WindowListener {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      onWindowFocus();
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      onWindowBlur();
    }
  }

  @override
  void onWindowFocus() => unawaited(_syncLifecycle('resume'));
  @override
  void onWindowBlur() => unawaited(_syncLifecycle('flush'));

  Future<void> _syncLifecycle(String action) async {
    if (!connected || _restoringFolderBridge) return;
    try {
      await api.call('POST', '/api/sync/$action');
    } catch (_) {
      // The periodic sync can retry after a transient connection failure.
    }
  }

  AppState(this.daemon);
  final DaemonService daemon;

  Api? _api;
  Api get api => _api!;
  bool get connected => _api != null;

  /// Installed source plugins with their sources' state (`GET /api/sources`).
  List<SourcePlugin> plugins = [];
  Map<String, dynamic> agent = const {'state': 'starting'};
  Map<String, dynamic> health = const {};

  List<Course> courses = [];
  bool coursesLoaded = false;
  bool coursesLoading = false;
  Object? coursesError;

  bool syncing = false;
  int parsing = 0;
  final Map<String, Job> jobs = {};

  /// Unread items in daemon's notification feed (new replays, assignments …).
  int unreadNotifications = 0;
  final _events = StreamController<Map<String, dynamic>>.broadcast();

  /// Raw daemon events (lecture_changed, notes_changed, ...).
  Stream<Map<String, dynamic>> get events => _events.stream;

  StreamSubscription? _sse;
  bool _disposed = false;
  bool _restoringFolderBridge = false;

  Future<void> init() async {
    WidgetsBinding.instance.addObserver(this);
    DesktopWindow.addListener(this);
    daemon.addListener(_onDaemon);
    await _onDaemon();
  }

  Future<void> _onDaemon() async {
    if (daemon.state != DaemonState.ready) {
      notifyListeners();
      return;
    }
    final base = daemon.baseUrl;
    if (_api?.baseUrl == base && _api?.token == daemon.token) return;
    _courseRequest++;
    coursesLoaded = false;
    _api = Api(
      base,
      daemon.token,
      providerSettingsKey: daemon.providerSettingsKey,
    );
    _restoringFolderBridge = defaultTargetPlatform == TargetPlatform.android;
    try {
      try {
        health = (await api.get('/api/health') as Map).cast<String, dynamic>();
        if (_restoringFolderBridge) await _restoreFolderBridge();
      } finally {
        _restoringFolderBridge = false;
      }
      await loadSources(notify: false);
      final js = jsonList(await api.get('/api/jobs'));
      jobs
        ..clear()
        ..addEntries(
          js
              .map((e) => Job((e as Map).cast<String, dynamic>()))
              .map((j) => MapEntry(j.id, j)),
        );
      unreadNotifications =
          ((await api.get('/api/notifications') as Map)['unread'] as num?)
              ?.toInt() ??
          0;
    } catch (e) {
      debugPrint('init failed: $e');
    }
    _connectEvents();
    notifyListeners();
    unawaited(loadCourses());
  }

  Future<void> _restoreFolderBridge() async {
    final sync = await api.get('/api/sync') as Map;
    final folder = sync['local_folder'];
    if (sync['kind'] != 'folder' ||
        folder is! String ||
        !folder.startsWith('content:')) {
      return;
    }
    try {
      final bridge = await AndroidBridge.syncFolderBridge(folder);
      if (bridge != null && bridge['local_folder'] == folder) {
        await api.put('/api/sync', {
          'kind': 'folder',
          ...bridge,
          'restore_bridge': true,
          if (sync['video'] is bool) 'video': sync['video'],
        });
        await api.call('POST', '/api/sync/resume');
      }
    } catch (_) {}
  }

  void _connectEvents() {
    _sse?.cancel();
    _sse = api
        .sse('/api/events')
        .listen(_onEvent, onError: (_) => _reconnect(), onDone: _reconnect);
  }

  void _reconnect() {
    if (_disposed || _api == null) return;
    Future.delayed(const Duration(seconds: 1), () {
      if (!_disposed && daemon.state == DaemonState.ready) _connectEvents();
    });
  }

  void _onEvent(Map<String, dynamic> e) {
    final data = e['data'];
    switch (e['type']) {
      case 'hello':
        final m = (data as Map).cast<String, dynamic>();
        agent = (m['agent'] as Map).cast<String, dynamic>();
        notifyListeners();
      case 'sources':
        unawaited(loadSources());
      case 'agent':
        agent = (data as Map).cast<String, dynamic>();
        notifyListeners();
      case 'sync_progress':
      case 'sync_done':
        final running = e['type'] == 'sync_progress';
        if (syncing != running) {
          syncing = running;
          notifyListeners();
        }
      case 'material_parse':
        parsing = (parsing + (data['running'] == true ? 1 : -1)).clamp(
          0,
          1 << 30,
        );
        notifyListeners();
      case 'job':
        final j = Job((data as Map).cast<String, dynamic>());
        jobs[j.id] = j;
        notifyListeners();
      case 'job_removed':
        jobs.remove((data as Map)['id']);
        notifyListeners();
      case 'library_changed':
      case 'courses_changed':
        unawaited(loadCourses(quiet: true));
      case 'notification':
        unreadNotifications++;
        notifyListeners();
      case 'notifications_read':
        unreadNotifications = ((data as Map)['unread'] as num?)?.toInt() ?? 0;
        notifyListeners();
    }
    _events.add(e);
  }

  /// Reads daemon's health again, e.g. after installing ffmpeg.
  Future<void> refreshHealth() async {
    if (!connected) return;
    try {
      health = (await api.get('/api/health') as Map).cast<String, dynamic>();
      notifyListeners();
    } catch (_) {}
  }

  int _courseRequest = 0;

  Future<void> loadCourses({bool sync = false, bool quiet = false}) async {
    if (!connected) return;
    final request = ++_courseRequest;
    if (!quiet) {
      coursesLoading = true;
      coursesError = null;
      notifyListeners();
    }
    try {
      final list = jsonList(
        await api.get('/api/courses', sync ? {'sync': '1'} : null),
      );
      if (request != _courseRequest || _disposed) return;
      courses = list
          .map((e) => Course((e as Map).cast<String, dynamic>()))
          .toList();
      coursesLoaded = true;
      coursesError = null;
    } catch (e) {
      if (request == _courseRequest) coursesError = e;
    } finally {
      if (request == _courseRequest && !_disposed) {
        coursesLoading = false;
        notifyListeners();
      }
    }
  }

  Course? course(String id) {
    for (final c in courses) {
      if (c.id == id) return c;
    }
    return null;
  }

  Future<void> loadSources({bool notify = true}) async {
    if (!connected) return;
    try {
      final r = (await api.get('/api/sources') as Map).cast<String, dynamic>();
      plugins = jsonList(r['plugins'])
          .map((e) => SourcePlugin((e as Map).cast<String, dynamic>()))
          .toList();
      if (notify) notifyListeners();
    } catch (e) {
      debugPrint('sources: $e');
    }
  }

  /// Every source of every installed plugin.
  List<Source> get sources => [for (final p in plugins) ...p.sources];

  /// A source by id (`<plugin>/<source>`).
  Source? source(String id) {
    for (final s in sources) {
      if (s.id == id) return s;
    }
    return null;
  }

  bool get anySignedIn => sources.any((s) => s.signedIn);

  /// The first signed-in source account's name, as a profile fallback.
  String get accountName =>
      sources
          .where((s) => s.signedIn && s.account.isNotEmpty)
          .firstOrNull
          ?.account ??
      '';

  Future<void> patchCourse(String id, Map<String, dynamic> patch) async {
    await api.patch('/api/courses/$id', patch);
    await loadCourses(quiet: true);
  }

  Future<List<Job>> enqueue(List<String> lectureIds, List<String> kinds) async {
    final r = jsonList(
      await api.post('/api/jobs', {'lecture_ids': lectureIds, 'kinds': kinds}),
    );
    final js = r.map((e) => Job((e as Map).cast<String, dynamic>())).toList();
    for (final j in js) {
      jobs[j.id] = j;
    }
    notifyListeners();
    return js;
  }

  Future<void> jobAction(String id, String action) async {
    if (action == 'remove') {
      await api.delete('/api/jobs/$id');
      jobs.remove(id);
      notifyListeners();
    } else {
      await api.post('/api/jobs/$id/$action');
    }
  }

  /// Pauses every queued or running job, resumes every paused one, or retries
  /// every failed one ([ids] limits it); returns how many changed.
  Future<int> bulkJobs(String action, {List<String>? ids}) async {
    final r = await api.post('/api/jobs/bulk', {'action': action, 'ids': ?ids});
    return r is Map ? (r['changed'] as num?)?.toInt() ?? 0 : 0;
  }

  /// Clears finished records; with [files] the downloaded files go too.
  /// Returns the number of bytes freed.
  Future<int> clearFinished({bool files = false}) async {
    final r = await api.post('/api/jobs/clear${files ? '?files=1' : ''}');
    jobs.removeWhere((_, j) => j.state == 'done' || j.state == 'canceled');
    notifyListeners();
    return r is Map ? (r['freed'] as num?)?.toInt() ?? 0 : 0;
  }

  /// Removes a job together with the files it produced.
  Future<int> removeJobFiles(String id) async {
    final r = await api.delete('/api/jobs/$id?files=1');
    jobs.remove(id);
    notifyListeners();
    return r is Map ? (r['freed'] as num?)?.toInt() ?? 0 : 0;
  }

  /// Deletes one kind of local asset (video/slides/courseware/transcript) for a lecture.
  Future<int> removeAsset(String lectureId, String kind) async {
    final r = await api.delete('/api/lectures/$lectureId/assets/$kind');
    jobs.remove('$lectureId-$kind');
    notifyListeners();
    return r is Map ? (r['freed'] as num?)?.toInt() ?? 0 : 0;
  }

  List<Job> get sortedJobs {
    final l = jobs.values.toList();
    int rank(Job j) => switch (j.state) {
      'running' => 0,
      'queued' => 1,
      'paused' => 2,
      'failed' => 3,
      _ => 4,
    };
    l.sort(
      (a, b) =>
          rank(a) != rank(b) ? rank(a) - rank(b) : b.updatedAt - a.updatedAt,
    );
    return l;
  }

  int get activeJobCount => jobs.values.where((j) => j.active).length;

  Job? jobFor(String lectureId, String kind) => jobs['$lectureId-$kind'];

  bool get agentReady => agent['state'] == 'ready';

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    DesktopWindow.removeListener(this);
    _disposed = true;
    _sse?.cancel();
    daemon.removeListener(_onDaemon);
    _events.close();
    super.dispose();
  }
}

/// What the user is looking at, shared with the assistant.
class ScreenContext extends ChangeNotifier {
  Map<String, String> value = {'screen': l10n.navCanvas};

  /// Visible reporters, the latest last. A page under a root-navigator route
  /// (the player) stays here and takes over again once that route closes.
  final _reports = <Object, Map<String, String>>{};
  bool _disposed = false;

  void set(Map<String, String> v) {
    if (mapEquals(v, value)) return;
    value = v;
    notifyListeners();
  }

  void report(Object owner, Map<String, String> v) {
    _reports.remove(owner);
    _reports[owner] = v;
    set(v);
  }

  void retract(Object owner) {
    if (_disposed || _reports.remove(owner) == null) return;
    if (_reports.isNotEmpty) set(_reports.values.last);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// The active player registers here so the assistant can seek it.
abstract class PlayerHandle {
  String get lectureId;
  int get positionMs;
  void seekTo(int ms);
}

class PlayerHub extends ValueNotifier<PlayerHandle?> {
  PlayerHub() : super(null);
  bool _disposed = false;

  void detach(PlayerHandle player) {
    // Route disposal runs while Flutter locks the widget tree.
    if (!identical(value, player)) return;
    scheduleMicrotask(() {
      if (!_disposed && identical(value, player)) value = null;
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
