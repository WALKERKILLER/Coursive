import 'dart:async';

import 'package:flutter/material.dart';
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
    required this.preview,
    required this.onPosition,
  });
  final Api api;
  final String title;
  final Future<String?> Function() resolveMedia;
  final String? posterUrl;
  final int initialMs;
  final int? Function()? takeFrameRequest;
  final bool preview;
  final ValueChanged<int> onPosition;
  @override
  State<StudyCanvasVideo> createState() => StudyCanvasVideoState();
}

class StudyCanvasVideoState extends State<StudyCanvasVideo> {
  LecturePlayer? _session;
  void _positionChanged() => widget.onPosition(_session!.positionMs);
  bool _failed = false, _fullscreen = false;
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
    if (!widget.preview) return;
    final ticket = widget.takeFrameRequest?.call();
    if (ticket == null) {
      _ensureOpen();
    } else {
      unawaited(_showFrame(widget.initialMs, ticket));
    }
  }

  Future<bool> _ensureOpen() => _ready ??= _open();
  Future<bool> _open() async {
    try {
      final uri = await widget.resolveMedia();
      if (uri == null) throw FormatException(l10n.studyVideoUnavailable);
      if (!mounted) return false;
      final prefs = context.read<UiPrefs?>() ?? await UiPrefs.load();
      if (!mounted) return false;
      final ctl = _session ??= LecturePlayer(api: widget.api, lectureId: '', prefs: prefs);
      ctl.position.addListener(_positionChanged);
      await ctl.openMaterial(Source(label: widget.title, uri: uri, local: true), widget.initialMs);
      if (mounted) setState(() {});
      return mounted && !_failed;
    } catch (_) {
      if (mounted) setState(() => _failed = true);
      return false;
    }
  }

  Future<void> pause() async => _session?.pause();

  Future<void> play({int? ticket, int? at}) async {
    final request = ticket ?? PlaybackFocus.instance.request();
    if (!await _ensureOpen() || !mounted || !PlaybackFocus.instance.current(request)) return;
    if (at == null) {
      await _session?.play(ticket: request);
    } else {
      await _session?.playFrom(at, ticket: request);
    }
  }

  Future<void> _showFrame(int ms, int ticket) async {
    if (await _ensureOpen() && mounted && PlaybackFocus.instance.current(ticket)) {
      await _session!.showFrameAt(ms, ticket: ticket);
    }
  }

  @override
  void dispose() {
    _session?.position.removeListener(_positionChanged);
    if (_session case final ctl?) unawaited(ctl.close());
    super.dispose();
  }

  Future<void> _openFullscreen() async {
    if (_fullscreen || _session == null) return;
    setState(() => _fullscreen = true);
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (route) => Scaffold(backgroundColor: Colors.black, body: PlayerView(
          ctl: _session!, fullscreen: true,
          onBack: () => Navigator.pop(route), onFullscreen: () => Navigator.pop(route),
        )),
      ));
    } finally {
      if (mounted) setState(() => _fullscreen = false);
    }
  }

  @override
  Widget build(BuildContext context) => _ready == null
      ? EmbeddedVideoPreview(
          poster: widget.posterUrl == null ? null : Image.network(widget.posterUrl!,
              fit: BoxFit.contain, cacheWidth: 448,
              errorBuilder: (_, _, _) => const SizedBox.shrink()),
          onPlay: play,
          onExpand: () async {
            if (await _ensureOpen() && mounted) await _openFullscreen();
          },
        )
      : !_failed
      ? _session == null || _fullscreen
          ? const SizedBox.shrink()
          : PlayerView(
              ctl: _session!,
              posterUrl: widget.posterUrl,
              embedded: true,
              fullscreen: false,
              onBack: null,
              onFullscreen: _openFullscreen,
            )
      : Center(child: Text(l10n.studyLocalVideoError));
}
