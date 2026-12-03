import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/api.dart';
import '../../theme/prefs.dart';
import '../player/lecture_player.dart';
import '../player/playback_focus.dart';
import '../player/player_view.dart';

import '../../l10n/l10n.dart';

class StudyCanvasVideo extends StatefulWidget {
  const StudyCanvasVideo({
    super.key,
    required this.api,
    required this.title,
    required this.resolveMedia,
    this.posterUrl,
    required this.initialMs,
    this.takeFrameRequest,
    required this.linkedRecording, required this.courseStream, required this.onReady,
    this.initialRate,
    required this.onRate,
    required this.onPosition,
  });
  final Api api;
  final bool courseStream;
  final VoidCallback onReady;
  final String title;
  final Future<String?> Function() resolveMedia;
  final String? posterUrl;
  final int? initialMs;
  final double? initialRate;
  final ValueChanged<double> onRate;
  final Future<LinkedRecording?> Function() linkedRecording;
  final int? Function()? takeFrameRequest;
  final ValueChanged<int> onPosition;
  @override
  State<StudyCanvasVideo> createState() => StudyCanvasVideoState();
}

class StudyCanvasVideoState extends State<StudyCanvasVideo> {
  LecturePlayer? _session;
  LecturePlayer? get controller => _session;
  void _positionChanged() => widget.onPosition(_session!.positionMs);
  bool _failed = false;
  Route<void>? _fullscreen;
  Future<bool>? _ready;
  bool get isPlaying => _session?.playing == true;
  int get durationMs => _session?.duration.inMilliseconds ?? 0;
  int? get positionMs => _session?.positionMs;

  @override
  void initState() {
    super.initState();
    _preparePreview();
  }

  @override
  void didUpdateWidget(covariant StudyCanvasVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    _preparePreview();
  }

  void _preparePreview() {
    final ticket = widget.takeFrameRequest?.call();
    if (ticket == null) {
      _ensureOpen();
    } else {
      unawaited(_showFrame(widget.initialMs ?? 0, ticket));
    }
  }

  Future<bool> _ensureOpen() => _ready ??= _open();
  Future<bool> _open() async {
    try {
      if (!mounted) return false;
      final prefs = context.read<UiPrefs?>() ?? await UiPrefs.load();
      if (!mounted) return false;
      final info = await widget.linkedRecording();
      if (!mounted) return false;
      final ctl = _session = LecturePlayer(
        api: widget.api,
        lectureId: info?.lectureId ?? '',
        opensInCanvas: true,
        initialPositionMs: widget.initialMs,
        prefs: prefs,
      );
      ctl.position.addListener(_positionChanged);
      if (widget.courseStream) {
        if (info == null) throw FormatException(l10n.studyVideoUnavailable);
        await ctl.load();
        if (ctl.sources.isEmpty) throw FormatException(l10n.studyVideoUnavailable);
        if (widget.initialRate case final speed?) await ctl.setRate(speed);
      } else {
        final uri = await widget.resolveMedia();
        if (!mounted) return false;
        if (uri == null) throw FormatException(l10n.studyVideoUnavailable);
        await ctl.openMaterial(Source(label: widget.title, uri: uri, local: true),
            widget.initialMs ?? info?.position ?? 0, linked: info, speed: widget.initialRate);
      }
      if (mounted) {
        setState(() {});
        widget.onReady();
      }
      return mounted && !_failed;
    } catch (_) {
      if (mounted) setState(() => _failed = true);
      return false;
    }
  }

  Future<void> pause() async => _session?.pause();

  Future<void> play({int? ticket, int? at}) async {
    final request = ticket ?? PlaybackFocus.instance.request();
    if (!await _ensureOpen() ||
        !mounted ||
        !PlaybackFocus.instance.current(request)) {
      return;
    }
    if (at == null) {
      await _session?.play(ticket: request);
    } else {
      await _session?.playFrom(at, ticket: request);
    }
  }

  Future<void> _showFrame(int ms, int ticket) async {
    if (await _ensureOpen() &&
        mounted &&
        PlaybackFocus.instance.current(ticket)) {
      await _session!.showFrameAt(ms, ticket: ticket);
    }
  }

  @override
  void dispose() {
    final route = _fullscreen;
    if (route != null) {
      // Synced card removal also closes the fullscreen route it owns.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
      unawaited(RecordingWindowMode.set(this, false));
    }
    _session?.position.removeListener(_positionChanged);
    if (_session case final ctl?) {
      widget.onRate(ctl.rate);
      unawaited(ctl.close());
    }
    super.dispose();
  }

  Future<void> showFullscreen({int? ticket}) async {
    if (!await _ensureOpen() || !mounted || _fullscreen != null ||
        (ticket != null && !PlaybackFocus.instance.current(ticket))) {
      return;
    }
    final session = _session!;
    final navigator = Navigator.of(context);
    final poster = widget.posterUrl;
    final route = MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (routeContext) {
        void close() => Navigator.pop(routeContext);
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): close,
            const SingleActivator(LogicalKeyboardKey.keyF): close,
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              backgroundColor: Colors.black,
              body: PlayerView(
                ctl: session,
                posterUrl: poster,
                fullscreen: true,
                onBack: close,
                onFullscreen: close,
              ),
            ),
          ),
        );
      },
    );
    setState(() => _fullscreen = route);
    unawaited(RecordingWindowMode.set(this, true));
    try {
      await navigator.push(route);
    } finally {
      if (mounted) setState(() => _fullscreen = null);
      await RecordingWindowMode.set(this, false);
    }
  }

  @override
  Widget build(BuildContext context) => !_failed
      ? _session == null || _fullscreen != null
            ? const SizedBox.shrink()
            : PlayerView(
                ctl: _session!,
                posterUrl: widget.posterUrl,
                fullscreen: false,
                onBack: null,
                onFullscreen: showFullscreen,
              )
      : Center(child: Text(l10n.studyLocalVideoError));
}
