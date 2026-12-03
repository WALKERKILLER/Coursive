import 'dart:ui' show PointerDeviceKind;
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/format.dart';
import '../../theme/prefs.dart';
import '../../theme/tokens.dart';
import '../../widgets/loading.dart';
import 'lecture_player.dart';
import 'seek_bar.dart';
import 'video_card_hold.dart';
import '../../l10n/l10n.dart';

const kSpeeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0];

String speedLabel(double speed) {
  final fixed = speed.toStringAsFixed(2);
  return '${fixed.endsWith('0') ? fixed.substring(0, fixed.length - 1) : fixed}×';
}

/// Restore only the system window mode that a recording actually changed.
class RecordingWindowMode {
  static final _owners = <Object>{};
  static Future<void>? _pending;
  static bool _restore = false;

  static Future<void> set(Object owner, bool enabled) {
    final changed = enabled ? _owners.add(owner) : _owners.remove(owner);
    if (!changed || kIsWeb) return _pending ?? Future.value();
    final next = (_pending ?? Future<void>.value()).then((_) async {
      final enter = _owners.isNotEmpty;
      if (enter == _restore) return;
      try {
        switch (defaultTargetPlatform) {
          case TargetPlatform.macOS:
          case TargetPlatform.windows:
          case TargetPlatform.linux:
            if (enter && await windowManager.isFullScreen()) return;
            await windowManager.setFullScreen(enter);
          case TargetPlatform.android:
          case TargetPlatform.iOS:
          case TargetPlatform.fuchsia:
            await SystemChrome.setEnabledSystemUIMode(
              enter ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
            );
            // An orientation request can fail after the system bars changed.
            _restore = enter;
            await SystemChrome.setPreferredOrientations(
              enter ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight] : [],
            );
        }
        _restore = enter;
      } on MissingPluginException {
        // A Flutter surface without native window control can still fill its route.
      } on PlatformException {
        // A window manager may refuse a transition during another OS interaction.
      }
    });
    _pending = next;
    return next.whenComplete(() {
      if (identical(next, _pending)) _pending = null;
    });
  }
}

/// Video surface with custom MD3 controls, gestures and overlays.
class PlayerView extends StatefulWidget {
  const PlayerView({
    super.key,
    required this.ctl,
    required this.fullscreen,
    required this.onFullscreen,
    required this.onBack,
    this.posterUrl,
  });
  final LecturePlayer ctl;
  final String? posterUrl;
  final bool fullscreen;
  final VoidCallback onFullscreen;
  final VoidCallback? onBack;

  @override
  State<PlayerView> createState() => PlayerViewState();
}

class PlayerViewState extends State<PlayerView> {
  bool _controls = true;
  Timer? _hide;
  String? _toast;
  IconData? _toastIcon;
  Timer? _toastTimer;
  bool _menuOpen = false;

  // "Resumed from" prompt, scoped to the player and self-dismissing.
  int? _resumeFrom;
  Timer? _resumeTimer;
  static const _resumeFor = Duration(seconds: 8);

  // Drag gestures (touch).
  double? _dragSeekMs;
  int _dragStartMs = 0;
  double? _dragVol;
  bool _horizontal = true;

  LecturePlayer get ctl => widget.ctl;

  @override
  void initState() {
    super.initState();
    _wasPlaying=ctl.playing;
    ctl.attachView();
    ctl.addListener(_playState);
    _bump();
  }
  bool _wasPlaying=false;
  final _controlPointers=<int>{};
  void _playState(){
    if (_wasPlaying==ctl.playing) return;
    _wasPlaying=ctl.playing;
    _bump();
  }
  @override
  void didUpdateWidget(PlayerView oldWidget){
    super.didUpdateWidget(oldWidget);
    if(oldWidget.ctl!=ctl){
      oldWidget.ctl.removeListener(_playState);
      oldWidget.ctl.detachView();
      ctl.attachView();
      ctl.addListener(_playState);
      _wasPlaying=ctl.playing;
      _bump();
    }
  }

  @override
  void dispose() {
    ctl.removeListener(_playState);
    ctl.detachView();
    _hide?.cancel();
    _toastTimer?.cancel();
    _resumeTimer?.cancel();
    super.dispose();
  }

  /// Show controls and restart the auto-hide timer.
  void _bump() {
    _hide?.cancel();
    if (!_controls) setState(() => _controls = true);
    if (!ctl.playing || _menuOpen || _controlPointers.isNotEmpty) return;
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && ctl.playing && !_menuOpen) setState(() => _controls = false);
    });
  }

  void toast(String text, IconData icon) {
    _toastTimer?.cancel();
    setState(() {
      _toast = text;
      _toastIcon = icon;
    });
    _toastTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  void showResume(int fromMs) {
    _resumeTimer?.cancel();
    setState(() => _resumeFrom = fromMs);
    _resumeTimer = Timer(_resumeFor, _dismissResume);
  }

  void _dismissResume() {
    _resumeTimer?.cancel();
    if (mounted && _resumeFrom != null) setState(() => _resumeFrom = null);
  }

  void seekBy(int s) {
    ctl.seekBy(s);
    toast(l10n.playerSeekToast(s > 0 ? '+' : '', s), s > 0 ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded);
  }

  void volumeBy(double d) {
    final v = (ctl.volume + d).clamp(0.0, 100.0);
    ctl.setVolume(v);
    toast(l10n.playerVolumeToast(v.round()), v == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded);
  }

  void cycleSpeed(int dir) {
    final i = kSpeeds.indexWhere((s) => s >= ctl.rate - 0.01);
    final n = kSpeeds[((i < 0 ? 2 : i) + dir).clamp(0, kSpeeds.length - 1)];
    ctl.setRate(n);
    toast(l10n.playerSpeedToast(speedLabel(n)), Icons.speed_rounded);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<UiPrefs>();
    final cardHold = VideoCardHoldScope.maybeOf(context);
    final mobile =
        Theme.of(context).platform == TargetPlatform.android ||
        Theme.of(context).platform == TargetPlatform.iOS;
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final showUi = _controls || !ctl.playing;
        final controls = Listener(
          onPointerDown: (event) {
            _controlPointers.add(event.pointer);
            _bump();
          },
          onPointerUp: (event) {
            _controlPointers.remove(event.pointer);
            _bump();
          },
          onPointerCancel: (event) {
            _controlPointers.remove(event.pointer);
            _bump();
          },
          child: VideoCardControls(child: _bottomBar(context, prefs)),
        );
        final picture = Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Colors.black),
            if (ctl.video != null && ctl.pipIdx == null)
              Video(controller: ctl.video!, controls: NoVideoControls,
                  fill: Colors.black, wakelock: true)
            else
              _poster(),
            // Picture gestures sit below the playback controls.
            VideoCardHoldRegion(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) {
                  if (cardHold?.writing == true &&
                      (details.kind == PointerDeviceKind.stylus ||
                          details.kind == PointerDeviceKind.invertedStylus)) {
                    return;
                  }
                  if (mobile) {
                    setState(() => _controls = !_controls);
                    if (_controls) _bump();
                  } else {
                    ctl.togglePlayback();
                    _bump();
                  }
                },
                onDoubleTapDown: mobile
                    ? (d) {
                        final w = context.size?.width ?? 1;
                        final x = d.localPosition.dx / w;
                        if (x < 0.35) {
                          seekBy(-prefs.seekStepSec);
                        } else if (x > 0.65) {
                          seekBy(prefs.seekStepSec);
                        } else {
                          ctl.togglePlayback();
                        }
                      }
                    : null,
                onDoubleTap: mobile ? () {} : widget.onFullscreen,
                onLongPressStart: cardHold == null
                    ? (_) {
                        HapticFeedback.lightImpact();
                        ctl.startBoost();
                      }
                    : null,
                onLongPressEnd: cardHold == null ? (_) => ctl.endBoost() : null,
                onPanStart: mobile && cardHold == null
                    ? (d) {
                        _horizontal = true;
                        _dragSeekMs = null;
                        _dragVol = null;
                        _dragStartMs = ctl.positionMs;
                      }
                    : null,
                onPanUpdate: mobile && cardHold == null
                    ? (d) {
                        final size = context.size ?? const Size(1, 1);
                        if (_dragSeekMs == null && _dragVol == null) {
                          _horizontal = d.delta.dx.abs() >= d.delta.dy.abs();
                          if (_horizontal) {
                            _dragSeekMs = _dragStartMs.toDouble();
                          } else {
                            _dragVol = ctl.volume;
                          }
                        }
                        setState(() {
                          if (_horizontal) {
                            final span = (ctl.duration.inMilliseconds)
                                .clamp(60000, 600000)
                                .toDouble();
                            _dragSeekMs =
                                (_dragSeekMs! + d.delta.dx / size.width * span)
                                    .clamp(
                                      0,
                                      ctl.duration.inMilliseconds.toDouble(),
                                    );
                          } else {
                            _dragVol =
                                (_dragVol! - d.delta.dy / size.height * 150)
                                    .clamp(0, 100);
                            ctl.setVolume(_dragVol!);
                          }
                        });
                      }
                    : null,
                onPanEnd: mobile && cardHold == null
                    ? (_) {
                        if (_dragSeekMs != null) {
                          ctl.seekTo(_dragSeekMs!.round());
                        }
                        setState(() {
                          _dragSeekMs = null;
                          _dragVol = null;
                        });
                      }
                    : null,
              ),
            ),
            // Picture-in-picture second view
            if (ctl.pipIdx != null && ctl.video != null)
              _PipWindow(
                controller: ctl.video!,
                label: ctl.sources[ctl.pipIdx!].label,
                onClose: () => ctl.setPip(null),
              ),
            // Subtitles from the transcript
            if (prefs.showSubtitles && ctl.segments.isNotEmpty)
              Positioned(
                left: 24,
                right: 24,
                bottom: !widget.fullscreen ? 10 : (showUi ? 152 : 28),
                child: IgnorePointer(
                  child: _Subtitle(
                    ctl: ctl,
                    scale: prefs.subtitleScale * (widget.fullscreen ? 1.25 : 1),
                  ),
                ),
              ),
            // Buffering
            if (ctl.buffering && ctl.error == null)
              const Center(
                child: IgnorePointer(child: ExpressiveLoader(size: 56)),
              ),
            if (ctl.error != null)
              Center(
                child: _ErrorBox(text: ctl.error!, onRetry: ctl.retryPlayback),
              ),
            // Boost pill
            Positioned(
              top: 72,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: AnimatedSwitcher(
                    duration: Motion.durationOf(context, Motion.short4),
                    transitionBuilder: (c, a) => FadeTransition(
                      opacity: a,
                      child: ScaleTransition(
                        scale: Tween(begin: 0.8, end: 1.0).animate(a),
                        child: c,
                      ),
                    ),
                    child: ctl.boosting
                        ? _Pill(
                            icon: Icons.fast_forward_rounded,
                            text: l10n.playerBoosting(
                              speedLabel(prefs.boostSpeed),
                            ),
                            key: const ValueKey('b'),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
            // Center toasts / drag feedback
            Center(
              child: IgnorePointer(
                child: AnimatedSwitcher(
                  duration: Motion.durationOf(context, Motion.short3),
                  child: _dragSeekMs != null
                      ? _Pill(
                          key: const ValueKey('ds'),
                          icon: Icons.swap_horiz_rounded,
                          text:
                              '${fmtClock(_dragSeekMs!.round())} / ${fmtClock(ctl.duration.inMilliseconds)}',
                          big: true,
                        )
                      : _dragVol != null
                      ? _Pill(
                          key: const ValueKey('dv'),
                          icon: Icons.volume_up_rounded,
                          text: '${_dragVol!.round()}%',
                          big: true,
                        )
                      : _toast != null
                      ? _Pill(
                          key: ValueKey(_toast),
                          icon: _toastIcon!,
                          text: _toast!,
                          big: true,
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ),
            // Resume prompt: bottom-left, above the controls while they show.
            AnimatedPositioned(
              duration: Motion.durationOf(context, Motion.medium2),
              curve: Motion.emphasized,
              left: Space.lg,
              bottom: !widget.fullscreen ? 44 : (showUi ? 152 : Space.lg),
              child: AnimatedSwitcher(
                duration: Motion.durationOf(context, Motion.medium2),
                switchInCurve: Motion.emphasizedDecelerate,
                switchOutCurve: Motion.emphasizedAccelerate,
                transitionBuilder: (c, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                    position: Tween(
                      begin: const Offset(-0.15, 0),
                      end: Offset.zero,
                    ).animate(a),
                    child: c,
                  ),
                ),
                child: _resumeFrom == null
                    ? const SizedBox.shrink()
                    : _ResumePrompt(
                        key: ValueKey(_resumeFrom),
                        fromMs: _resumeFrom!,
                        duration: _resumeFor,
                        onRestart: () {
                          ctl.seekTo(0);
                          _dismissResume();
                        },
                        onClose: _dismissResume,
                      ),
              ),
            ),
            if (widget.fullscreen) ...[
              _fade(
                showUi,
                Align(
                  alignment: Alignment.topCenter,
                  child: VideoCardControls(child: _topBar(context)),
                ),
              ),
              _fade(
                showUi,
                Align(alignment: Alignment.bottomCenter, child: controls),
              ),
            ],
          ],
        );
        return MouseRegion(
          cursor: !widget.fullscreen || showUi
              ? MouseCursor.defer
              : SystemMouseCursors.none,
          onHover: (_) => _bump(),
          child: !widget.fullscreen
              ? _EmbeddedVideoFrame(picture: picture, controls: controls)
              : picture,
        );
      },
    );
  }

  /// Eased scrim: several stops so the fade has no visible band.
  static const _scrim = [Color(0xC2000000), Color(0x8A000000), Color(0x3D000000), Color(0x0F000000), Color(0x00000000)];

  /// The chapter under the playhead; opens the outline.
  Widget _chapterChip(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Align(
      alignment: Alignment.centerLeft,
      child: ValueListenableBuilder(
        valueListenable: ctl.position,
        builder: (context, p, _) {
          final i = ctl.chapterAt(p.inMilliseconds);
          if (i < 0) return const SizedBox.shrink();
          final c = ctl.chapters[i];
          return Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: TextButton(
              onPressed: () => navigateRecording(context, ctl),
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                padding: const EdgeInsets.fromLTRB(4, 0, 8, 0),
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Corners.sm)),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: AnimatedSwitcher(
                  duration: Motion.durationOf(context, Motion.medium2),
                  switchInCurve: Motion.emphasizedDecelerate,
                  transitionBuilder: (child, a) => FadeTransition(
                    opacity: a,
                    child: SlideTransition(position: Tween(begin: const Offset(0, 0.4), end: Offset.zero).animate(a), child: child),
                  ),
                  child: Row(key: ValueKey(i), mainAxisSize: MainAxisSize.min, children: [
                    Text('${i + 1}/${ctl.chapters.length}', style: tt.labelMedium?.copyWith(color: Colors.white60, fontFeatures: const [FontFeature.tabularFigures()])),
                    const SizedBox(width: Space.sm),
                    Flexible(child: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.labelLarge?.copyWith(color: Colors.white))),
                    const Icon(Icons.chevron_right_rounded, size: 18, color: Colors.white70),
                  ]),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _fade(bool show, Widget child) => IgnorePointer(
        ignoring: !show,
        child: AnimatedOpacity(opacity: show ? 1 : 0, duration: show ? Motion.short4 : Motion.medium2, curve: Motion.standard, child: child),
      );

  Widget _topBar(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final l = ctl.lecture;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: _scrim),
      ),
      padding: const EdgeInsets.fromLTRB(Space.sm, Space.sm, Space.sm, Space.xl),
      child: SafeArea(
        bottom: false,
        child: Row(children: [
          if (widget.onBack != null) IconButton(onPressed: widget.onBack, icon: const Icon(Icons.arrow_back_rounded), color: Colors.white, tooltip: l10n.commonBack),
          const SizedBox(width: Space.xs),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(l?.shortTitle ?? ctl.source?.label ?? '', style: tt.titleMedium?.copyWith(color: Colors.white), maxLines: 1, overflow: TextOverflow.ellipsis),
              if (ctl.course != null)
                Text(ctl.course!.title, style: tt.bodySmall?.copyWith(color: Colors.white70), maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
          if (ctl.sources.length > 1) _sourcePicker(context),
        ]),
      ),
    );
  }

  Widget _poster() {
    if (ctl.floatingBackdrop case final bytes?) {
      return Image.memory(bytes, fit: BoxFit.contain);
    }
    Widget image(String url) => Image.network(url, fit: BoxFit.contain, cacheWidth: 640,
        errorBuilder: (_, _, _) => const SizedBox.shrink());
    if (widget.posterUrl case final url?) return image(url);
    if (ctl.slides.isEmpty) return const SizedBox.shrink();
    return ValueListenableBuilder(
      valueListenable: ctl.position,
      builder: (_, position, _) {
        final slide = ctl.slides[ctl.slideAt(position.inMilliseconds)];
        return image(ctl.slideUrl(slide));
      },
    );
  }

  Widget _sourcePicker(BuildContext context) {
    return MenuAnchor(
      onOpen: () => _menuOpen = true,
      onClose: () {
        _menuOpen = false;
        _bump();
      },
      menuChildren: [
        for (var i = 0; i < ctl.sources.length; i++)
          MenuItemButton(
            leadingIcon: Icon(i == ctl.sourceIdx ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded),
            trailingIcon: ctl.sources[i].local ? const Icon(Icons.download_done_rounded, size: 18) : null,
            onPressed: () => ctl.switchSource(i),
            child: Text('${ctl.sources[i].label}${ctl.sources[i].local ? l10n.playerLocalSuffix : ''}'),
          ),
        const Divider(),
        SubmenuButton(
          leadingIcon: const Icon(Icons.picture_in_picture_alt_rounded),
          menuChildren: [
            MenuItemButton(onPressed: () => ctl.setPip(null), leadingIcon: Icon(ctl.pipIdx == null ? Icons.check_rounded : null), child: Text(l10n.commonClose)),
            for (var i = 0; i < ctl.sources.length; i++)
              if (i != ctl.sourceIdx && !ctl.sources[i].local)
                MenuItemButton(
                  onPressed: () => ctl.setPip(i),
                  leadingIcon: Icon(ctl.pipIdx == i ? Icons.check_rounded : null),
                  child: Text(ctl.sources[i].label),
                ),
          ],
          child: Text(l10n.playerPip),
        ),
      ],
      builder: (context, menu, _) => TextButton.icon(
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        style: TextButton.styleFrom(foregroundColor: Colors.white),
        icon: const Icon(Icons.videocam_outlined, size: 18),
        label: Text(ctl.source?.label ?? ''),
      ),
    );
  }


  Widget _bottomBar(BuildContext context, UiPrefs prefs) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: !widget.fullscreen
            ? null
            : const LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: _scrim,
              ),
      ),
      child: SafeArea(
        top: false,
        bottom: widget.fullscreen,
        child: Padding(
          padding: !widget.fullscreen
              ? const EdgeInsets.fromLTRB(Space.sm, 0, Space.sm, Space.xs)
              : const EdgeInsets.fromLTRB(Space.lg, Space.xxl, Space.lg, Space.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.fullscreen && ctl.chapters.isNotEmpty) _chapterChip(context),
              _RecordingControls(
                track: RecordingSeekBar.active(ctl, onInteract: _bump),
                clock: ValueListenableBuilder(
                  valueListenable: ctl.position,
                  builder: (_, p, _) =>
                      _recordingTime(p.inMilliseconds, ctl.duration.inMilliseconds),
                ),
                playing: ctl.playing,
                onPlay: ctl.togglePlayback,
                rate: ctl.rate,
                onRate: ctl.setRate,
                fullscreen: widget.fullscreen,
                onFullscreen: widget.onFullscreen,
                captions: ctl.segments.isEmpty ? null : prefs.showSubtitles,
                onCaptions: () => prefs.update((p) => p.showSubtitles = !p.showSubtitles),
                onBookmark: ctl.lectureId.isEmpty
                    ? null
                    : () async {
                        final bookmark = await ctl.addBookmark();
                        if (mounted && bookmark != null) {
                          toast(
                            l10n.playerBookmarkAdded(fmtClock(bookmark.tMs)),
                            Icons.bookmark_added_rounded,
                          );
                        }
                      },
                onMenuOpen: () => _menuOpen = true,
                onMenuClose: () {
                  _menuOpen = false;
                  _bump();
                },
                extra: !widget.fullscreen
                    ? const []
                    : [
                        IconButton(
                          tooltip: l10n.playerSeekBack(prefs.seekStepSec),
                          onPressed: () => seekBy(-prefs.seekStepSec),
                          icon: const Icon(Icons.replay_10_rounded),
                        ),
                        IconButton(
                          tooltip: l10n.playerSeekForward(prefs.seekStepSec),
                          onPressed: () => seekBy(prefs.seekStepSec),
                          icon: const Icon(Icons.forward_10_rounded),
                        ),
                        _VolumeControl(ctl: ctl),
                      ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _recordingTime(int position, int duration) => Text(
  '${fmtClock(position)}  /  ${duration > 0 ? fmtClock(duration) : '—'}',
  style: const TextStyle(color: Colors.white, fontFeatures: [FontFeature.tabularFigures()]),
);

class _RecordingControls extends StatelessWidget {
  const _RecordingControls({
    required this.track,
    required this.clock,
    required this.playing,
    required this.onPlay,
    required this.rate,
    required this.onRate,
    required this.fullscreen,
    required this.onFullscreen,
    this.captions,
    this.onCaptions,
    this.onBookmark,
    this.onMenuOpen,
    this.onMenuClose,
    this.extra = const [],
  });
  final Widget track, clock;
  final List<Widget> extra;
  final bool playing, fullscreen;
  final bool? captions;
  final double rate;
  final ValueChanged<double> onRate;
  final VoidCallback onPlay, onFullscreen;
  final VoidCallback? onCaptions, onBookmark, onMenuOpen, onMenuClose;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      track,
      const SizedBox(height: Space.xs),
      LayoutBuilder(
        builder: (_, bounds) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: bounds.maxWidth),
            child: IconTheme(
              data: const IconThemeData(color: Colors.white),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      _PlayButton(playing: playing, onPressed: onPlay),
                      if (bounds.maxWidth >= 730) ...extra,
                      const SizedBox(width: Space.sm),
                      clock,
                    ],
                  ),
                  Row(
                    children: [
                      MenuAnchor(
                        onOpen: onMenuOpen,
                        onClose: onMenuClose,
                        menuChildren: [
                          for (final speed in kSpeeds)
                            MenuItemButton(
                              onPressed: () => onRate(speed),
                              leadingIcon: Icon(
                                (speed - rate).abs() < 0.01 ? Icons.check_rounded : null,
                              ),
                              child: Text(speedLabel(speed)),
                            ),
                        ],
                        builder: (_, menu, _) => Tooltip(
                          message: l10n.playerSpeedTooltip,
                          child: TextButton(
                            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                              backgroundColor: Colors.white.withValues(alpha: 0.14),
                              shape: const StadiumBorder(),
                            ),
                            child: Text(speedLabel(rate)),
                          ),
                        ),
                      ),
                      if (captions case final enabled?)
                        IconButton(
                          tooltip: l10n.playerSubtitlesTooltip,
                          onPressed: onCaptions,
                          icon: Icon(
                            enabled
                                ? Icons.closed_caption_rounded
                                : Icons.closed_caption_off_outlined,
                          ),
                        ),
                      if (onBookmark != null)
                        IconButton(
                          tooltip: l10n.playerBookmarkTooltip,
                          onPressed: onBookmark,
                          icon: const Icon(Icons.bookmark_add_outlined),
                        ),
                      IconButton(
                        tooltip: fullscreen ? l10n.playerExitFullscreen : l10n.playerFullscreen,
                        onPressed: onFullscreen,
                        icon: Icon(
                          fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

class _VolumeControl extends StatefulWidget {
  const _VolumeControl({required this.ctl});
  final LecturePlayer ctl;
  @override
  State<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<_VolumeControl> {
  bool _hover = false;
  double _before = 100;
  @override
  Widget build(BuildContext context) {
    final v = widget.ctl.volume;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
          tooltip: l10n.playerMute,
          color: Colors.white,
          onPressed: () {
            if (v > 0) {
              _before = v;
              widget.ctl.setVolume(0);
            } else {
              widget.ctl.setVolume(_before);
            }
          },
          icon: Icon(v == 0 ? Icons.volume_off_rounded : v < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded),
        ),
        AnimatedContainer(
          duration: Motion.durationOf(context, Motion.medium1),
          curve: Motion.emphasized,
          width: _hover ? 96 : 0,
          child: ClipRect(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(trackHeight: 4, overlayShape: SliderComponentShape.noOverlay),
              child: Slider(value: v.clamp(0, 100), max: 100, onChanged: widget.ctl.setVolume),
            ),
          ),
        ),
      ]),
    );
  }
}

class _Subtitle extends StatelessWidget {
  const _Subtitle({required this.ctl, required this.scale});
  final LecturePlayer ctl;
  final double scale;
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: ctl.position,
      builder: (context, p, _) {
        final i = ctl.segmentAt(p.inMilliseconds);
        final seg = i >= 0 && ctl.segments[i].endMs + 600 >= p.inMilliseconds ? ctl.segments[i] : null;
        return Center(
          child: AnimatedSwitcher(
            duration: Motion.durationOf(context, Motion.short3),
            child: seg == null
                ? const SizedBox.shrink()
                : Container(
                    key: ValueKey(seg.idx),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.62), borderRadius: BorderRadius.circular(Corners.sm)),
                    child: Text(seg.text,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white, fontSize: 17 * scale, height: 1.35, fontWeight: FontWeight.w500)),
                  ),
          ),
        );
      },
    );
  }
}

/// "Resumed from mm:ss · 从头播放", with a hairline that runs out as the
/// prompt times out.
class _ResumePrompt extends StatelessWidget {
  const _ResumePrompt({super.key, required this.fromMs, required this.duration, required this.onRestart, required this.onClose});
  final int fromMs;
  final Duration duration;
  final VoidCallback onRestart, onClose;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: const Color(0xE6202124),
      borderRadius: BorderRadius.circular(Corners.md),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.lg, Space.xs, Space.xs, Space.xs),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.history_rounded, size: 18, color: Colors.white70),
            const SizedBox(width: Space.sm),
            Flexible(
              child: Text(l10n.playerResumedFrom(fmtClock(fromMs)), maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.bodyMedium?.copyWith(color: Colors.white)),
            ),
            const SizedBox(width: Space.sm),
            TextButton(
              onPressed: onRestart,
              style: TextButton.styleFrom(foregroundColor: cs.inversePrimary, visualDensity: VisualDensity.compact),
              child: Text(l10n.playerStartOver),
            ),
            IconButton(
              tooltip: l10n.commonClose,
              onPressed: onClose,
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              color: Colors.white70,
              icon: const Icon(Icons.close_rounded),
            ),
          ]),
        ),
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 1, end: 0),
          duration: duration,
          builder: (_, v, _) => Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(widthFactor: v, child: Container(height: 2, color: cs.inversePrimary.withValues(alpha: 0.7))),
          ),
        ),
      ]),
    );
  }
}

class _EmbeddedVideoFrame extends StatelessWidget {
  const _EmbeddedVideoFrame({required this.picture, required this.controls});
  final Widget picture, controls;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0xff16181c),
    child: Column(children: [Expanded(child: picture), controls]),
  );
}

/// A recording at rest uses the embedded player frame without a native decoder.

class EmbeddedVideoPreview extends StatelessWidget {
  const EmbeddedVideoPreview({
    super.key,
    this.poster,
    required this.onPlay,
    required this.onExpand,
    required this.durationMs,
    required this.positionMs,
    required this.onSeek,
    required this.rate,
    required this.onRate,
    this.captions,
    this.onCaptions,
    this.onBookmark,
  });
  final Widget? poster;
  final VoidCallback onPlay, onExpand;
  final int durationMs, positionMs;
  final ValueChanged<int> onSeek;
  final double rate;
  final ValueChanged<double> onRate;
  final bool? captions;
  final VoidCallback? onCaptions, onBookmark;

  @override
  Widget build(BuildContext context) {
    final position = durationMs > 0 ? positionMs.clamp(0, durationMs) : positionMs;
    return _EmbeddedVideoFrame(
      picture: VideoCardHoldRegion(
        child: GestureDetector(
          onTap: onPlay,
          excludeFromSemantics: true,
          child: ColoredBox(
            color: Colors.black,
            child: SizedBox.expand(child: poster),
          ),
        ),
      ),
      controls: VideoCardControls(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.sm, 0, Space.sm, Space.xs),
          child: _RecordingControls(
            track: IgnorePointer(
              ignoring: durationMs <= 0,
              child: RecordingSeekBar(positionMs: position, durationMs: durationMs, onSeek: onSeek),
            ),
            clock: _recordingTime(position, durationMs),
            playing: false,
            onPlay: onPlay,
            rate: rate,
            onRate: onRate,
            captions: captions,
            onCaptions: onCaptions,
            onBookmark: onBookmark,
            fullscreen: false,
            onFullscreen: onExpand,
          ),
        ),
      ),
    );
  }
}

/// Play/pause that morphs: a circle while paused, a rounded square while
/// playing (M3 Expressive shape morph).
class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.playing, required this.onPressed});
  final bool playing;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(playing ? 14 : 24);
    return Tooltip(
      message: playing ? l10n.playerPauseTooltip : l10n.playerPlayTooltip,
      child: AnimatedContainer(
        duration: Motion.durationOf(context, Motion.medium2),
        curve: Motion.emphasized,
        width: 48,
        height: 48,
        decoration: BoxDecoration(color: Colors.white, borderRadius: r),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: r,
            onTap: onPressed,
            child: AnimatedSwitcher(
              duration: Motion.durationOf(context, Motion.short4),
              transitionBuilder: (c, a) => ScaleTransition(scale: Tween(begin: 0.6, end: 1.0).animate(a), child: FadeTransition(opacity: a, child: c)),
              child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, key: ValueKey(playing), size: 28, color: Colors.black87),
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({super.key, required this.icon, required this.text, this.big = false});
  final IconData icon;
  final String text;
  final bool big;
  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(horizontal: big ? 18 : 14, vertical: big ? 10 : 6),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.66), borderRadius: BorderRadius.circular(Corners.full)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: Colors.white, size: big ? 22 : 18),
          const SizedBox(width: 8),
          Text(text, style: TextStyle(color: Colors.white, fontSize: big ? 16 : 14, fontWeight: FontWeight.w500, fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      );
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.text, required this.onRetry});
  final String text;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.all(Space.xl),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(Corners.xl)),
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.error_outline_rounded, color: Colors.white, size: 36),
          const SizedBox(height: Space.md),
          Text(l10n.playerError, style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white)),
          const SizedBox(height: Space.xs),
          Text(text, style: const TextStyle(color: Colors.white70), textAlign: TextAlign.center, maxLines: 4, overflow: TextOverflow.ellipsis),
          const SizedBox(height: Space.lg),
          FilledButton.tonalIcon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded), label: Text(l10n.playerReload)),
        ])),
      );
}

/// Draggable floating second camera that snaps to the nearest corner.
class _PipWindow extends StatefulWidget {
  const _PipWindow({required this.controller, required this.label, required this.onClose});
  final VideoController controller;
  final String label;
  final VoidCallback onClose;
  @override
  State<_PipWindow> createState() => _PipWindowState();
}

class _PipWindowState extends State<_PipWindow> {
  Alignment _corner = Alignment.topRight;
  Offset? _drag;
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final w = (c.maxWidth * 0.26).clamp(160.0, 360.0);
      final h = w * 9 / 16;
      const m = 16.0;
      final base = Offset(
        _corner.x < 0 ? m : c.maxWidth - w - m,
        _corner.y < 0 ? 72 : c.maxHeight - h - 112,
      );
      final pos = _drag ?? base;
      return Stack(children: [
        AnimatedPositioned(
          duration: _drag == null ? Motion.medium4 : Duration.zero,
          curve: Motion.emphasized,
          left: pos.dx,
          top: pos.dy,
          width: w,
          height: h,
          child: GestureDetector(
            onPanStart: (_) => setState(() => _drag = base),
            onPanUpdate: (d) => setState(() => _drag = _drag! + d.delta),
            onPanEnd: (_) => setState(() {
              final cx = _drag!.dx + w / 2, cy = _drag!.dy + h / 2;
              _corner = Alignment(cx < c.maxWidth / 2 ? -1 : 1, cy < c.maxHeight / 2 ? -1 : 1);
              _drag = null;
            }),
            child: Material(
              elevation: 6,
              color: Colors.black,
              borderRadius: BorderRadius.circular(Corners.lg),
              clipBehavior: Clip.antiAlias,
              child: Stack(fit: StackFit.expand, children: [
                Video(controller: widget.controller, controls: NoVideoControls, wakelock: false),
                Positioned(
                  left: 8,
                  top: 6,
                  child: Text(widget.label, style: const TextStyle(color: Colors.white, fontSize: 12, shadows: [Shadow(blurRadius: 4)])),
                ),
                Positioned(
                  right: 0,
                  top: 0,
                  child: IconButton(onPressed: widget.onClose, iconSize: 18, color: Colors.white, icon: const Icon(Icons.close_rounded)),
                ),
              ]),
            ),
          ),
        ),
      ]);
    });
  }
}
