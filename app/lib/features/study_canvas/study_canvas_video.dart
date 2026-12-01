import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../l10n/l10n.dart';
import '../player/video_card_hold.dart';

class StudyCanvasVideo extends StatefulWidget {
  const StudyCanvasVideo({
    super.key,
    required this.resolveMedia,
    this.posterUrl,
    required this.initialMs,
    required this.preview,
    required this.onPosition,
  });
  final Future<String?> Function() resolveMedia;
  final String? posterUrl;
  final int initialMs;
  final bool preview;
  final ValueChanged<int> onPosition;
  @override
  State<StudyCanvasVideo> createState() => StudyCanvasVideoState();
}

class StudyCanvasVideoState extends State<StudyCanvasVideo> {
  Player? _player;
  VideoController? _controller;
  StreamSubscription? _errors;
  StreamSubscription? _positions;
  bool _failed = false;
  Future<bool>? _ready;
  bool get isPlaying => _player?.state.playing ?? false;
  int? get positionMs => _player?.state.position.inMilliseconds;

  @override
  void initState() {
    super.initState();
    if (widget.preview) _schedulePreview();
  }

  @override
  void didUpdateWidget(covariant StudyCanvasVideo old) {
    super.didUpdateWidget(old);
    if (widget.preview && !old.preview) _schedulePreview();
  }

  void _schedulePreview() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.preview) unawaited(_ensureOpen());
    });
  }

  Future<bool> _ensureOpen() => _ready ??= _open();

  Future<bool> _open() async {
    try {
      final url = await widget.resolveMedia();
      if (!mounted) return false;
      if (url == null) throw StateError('Video source unavailable');
      final player = _player = Player();
      final controller = _controller = VideoController(player);
      _errors = player.stream.error.listen((_) {
        if (mounted) setState(() => _failed = true);
      });
      _positions = player.stream.position.listen((position) {
        if (mounted) widget.onPosition(position.inMilliseconds);
      });
      setState(() {});
      await controller.platform.future;
      if (!mounted) return false;
      await player.open(Media(url), play: false);
      if (mounted && widget.initialMs > 0) {
        await player.seek(Duration(milliseconds: widget.initialMs));
      }
      return mounted && !_failed;
    } catch (_) {
      if (mounted) setState(() => _failed = true);
      return false;
    }
  }

  Future<void> seekPaused(int milliseconds) async {
    final pending = _ensureOpen();
    if (mounted) setState(() {});
    if (!await pending || !mounted || _failed)
      throw FormatException(l10n.studyVideoUnavailable);
    await _player!.seek(Duration(milliseconds: milliseconds));
    if (mounted) await _player!.pause();
  }

  @override
  void dispose() {
    _errors?.cancel();
    _positions?.cancel();
    final player = _player;
    if (player != null) unawaited(player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _failed
      ? Center(child: Text(l10n.studyLocalVideoError))
      : _controller == null
      ? Stack(
          fit: StackFit.expand,
          children: [
            if (widget.posterUrl != null && widget.posterUrl!.isNotEmpty)
              Image.network(
                widget.posterUrl!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            Center(
              child: Material(
                color: Colors.black.withValues(alpha: 0.45),
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: l10n.playerPlayTooltip,
                  color: Colors.white,
                  icon: const Icon(Icons.play_arrow_rounded),
                  onPressed: () async {
                    final pending = _ensureOpen();
                    setState(() {});
                    if (await pending && mounted) await _player!.play();
                  },
                ),
              ),
            ),
          ],
        )
      : MaterialDesktopVideoControlsTheme(
          normal: const MaterialDesktopVideoControlsThemeData(
            modifyVolumeOnScroll: false,
            playAndPauseOnTap: false,
            toggleFullscreenOnDoublePress: false,
            primaryButtonBar: [],
            topButtonBar: [],
            buttonBarHeight: 48,
            seekBarContainerHeight: 36,
            bottomButtonBarMargin: EdgeInsets.zero,
          ),
          fullscreen: const MaterialDesktopVideoControlsThemeData(),
          child: MaterialVideoControlsTheme(
            normal: const MaterialVideoControlsThemeData(
              volumeGesture: false,
              brightnessGesture: false,
              seekGesture: false,
              seekOnDoubleTap: false,
              speedUpOnLongPress: false,
              primaryButtonBar: [],
              topButtonBar: [],
              bottomButtonBar: [
                MaterialPlayOrPauseButton(),
                MaterialPositionIndicator(),
                Spacer(),
                MaterialFullscreenButton(),
              ],
              buttonBarHeight: 48,
              seekBarContainerHeight: 36,
              bottomButtonBarMargin: EdgeInsets.zero,
            ),
            fullscreen: const MaterialVideoControlsThemeData(),
            child: VideoCardHoldRegion(
              bottomControlsHeight: 84,
              child: Video(controller: _controller!),
            ),
          ),
        );
}
