import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/widgets.dart';

import 'app_state.dart';
import 'contracts.g.dart';

/// Leases what this window shows with the daemon, so that every assistant reads
/// the same page, selection and playback position
/// (docs/specs/0061-capability-gateway.md). Reports name things; they never
/// carry text or handwriting.
class UiViews with WidgetsBindingObserver {
  UiViews(this.app, this.screen, this.players) {
    WidgetsBinding.instance.addObserver(this);
    app.addListener(_soon);
    screen.addListener(_soon);
    screen.canvasChanges.addListener(_soon);
    players.addListener(_soon);
    _beat = Timer.periodic(const Duration(seconds: 5), (_) {
      // Playback moves without a notification; an unchanged view only renews.
      if (_visible) unawaited(_report(renew: _age.elapsed > const Duration(seconds: 14)));
    });
  }

  final AppState app;
  final ScreenContext screen;
  final PlayerHub players;
  final String id = _newID();
  final _age = Stopwatch()..start();
  late final Timer _beat;
  Timer? _debounce;
  String? _sent, _epoch;
  Future<void>? _sending;
  bool _disposed = false;

  static String _newID() {
    final random = Random.secure();
    return [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  }

  bool get _visible => switch (WidgetsBinding.instance.lifecycleState) {
    AppLifecycleState.hidden || AppLifecycleState.paused || AppLifecycleState.detached => false,
    _ => true,
  };

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _soon();

  void _soon() {
    if (_disposed) return;
    _debounce ??= Timer(const Duration(milliseconds: 150), () {
      _debounce = null;
      unawaited(_report());
    });
  }

  UiView _view() {
    final value = screen.value, player = players.value, canvas = screen.canvas;
    String? named(String key) => (value[key] ?? '').isEmpty ? null : value[key];
    return UiView(
      page: named('page') ?? 'other',
      foreground: _visible,
      courseId: named('course_id'),
      lectureId: named('lecture_id'),
      noteId: named('note_id'),
      canvasId: named('canvas_id'),
      selectedCards: canvas?.cards,
      selectedStrokes: canvas?.strokes,
      document: canvas?.document,
      viewport: canvas?.viewport,
      player: player == null || player.lectureId.isEmpty
          ? null
          : UiPlayer(lectureId: player.lectureId, positionMs: max(0, player.positionMs), playing: player.playing),
    );
  }

  /// Reports pending changes and returns the epoch of the view on screen, or
  /// null while the daemon cannot be reached.
  Future<String?> flush() async {
    _debounce?.cancel();
    _debounce = null;
    await _report().timeout(const Duration(seconds: 1), onTimeout: () {});
    return _epoch;
  }

  Future<void> _report({bool renew = false}) async {
    while (_sending != null) {
      await _sending;
    }
    if (_disposed) return;
    if (!app.connected) {
      _sent = _epoch = null;
      return;
    }
    final view = _view().toJson(), body = jsonEncode(view);
    if (!renew && body == _sent) return;
    final done = Completer<void>();
    _sending = done.future;
    try {
      _epoch = UiLease.fromJson(await app.api.put('/api/ui/views/$id', view) as Map).epoch;
      _sent = body;
      _age.reset();
    } catch (_) {
      // The next change or beat reports again; until then the lease expires.
      _sent = _epoch = null;
    } finally {
      _sending = null;
      done.complete();
    }
  }

  void dispose() {
    _disposed = true;
    _beat.cancel();
    _debounce?.cancel();
    app.removeListener(_soon);
    screen.removeListener(_soon);
    screen.canvasChanges.removeListener(_soon);
    players.removeListener(_soon);
    WidgetsBinding.instance.removeObserver(this);
  }
}
