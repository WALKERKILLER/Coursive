import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/app_state.dart';
import '../../core/format.dart';
import '../../theme/prefs.dart';
import '../../widgets/report_screen.dart';
import '../../widgets/states.dart';
import '../player/lecture_player.dart';
import '../player/player_view.dart';
import '../player/side_panel.dart';
import 'study_canvas.dart';
import 'study_page_tabs.dart';
import 'study_canvas_surface.dart';
import '../../l10n/l10n.dart';

/// The page route of each open player, so a seek can bring it back on top.
final _playerRoutes =
    Expando<({ModalRoute<dynamic> route, VoidCallback showRecording})>(
      'lectureRoute',
    );

/// Closes the pages that cover [p]'s player (a note or practice opened from it).
void revealPlayer(PlayerHandle p) {
  final r = _playerRoutes[p]?.route;
  if (r != null && r.isActive && !r.isCurrent) {
    r.navigator?.popUntil((x) => x == r);
  }
}

/// Seeks the open player when it shows [lectureId] (any lecture when empty)
/// and brings it on top; otherwise opens that lecture at [seconds].
void seekOrOpen(BuildContext context, String lectureId, int seconds) {
  final p = context.read<PlayerHub>().value;
  if (p != null && (lectureId.isEmpty || p.lectureId == lectureId)) {
    p.seekTo(seconds * 1000);
    revealPlayer(p);
    _playerRoutes[p]?.showRecording();
    return;
  }
  if (lectureId.isEmpty) {
    showSnack(context, l10n.playerNoLectureAtTime);
    return;
  }
  Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute(
      builder: (_) =>
          LectureCanvasPage(lectureId: lectureId, startMs: seconds * 1000),
    ),
  );
}

class LectureCanvasPage extends StatefulWidget {
  const LectureCanvasPage({
    super.key,
    required this.lectureId,
    this.focusCard,
    this.startMs,
  });
  final String lectureId;
  final int? startMs;
  final String? focusCard;
  @override
  State<LectureCanvasPage> createState() => _LectureCanvasPageState();
}

class _LectureCanvasPageState extends State<LectureCanvasPage> {
  late final LecturePlayer ctl;
  final _view = GlobalKey<PlayerViewState>();
  final _focus = FocusNode(debugLabel: 'player');
  bool _fullscreen = false;
  bool _allowPop = false;
  final _pages = CanvasPageSession();
  GlobalKey<StudyCanvasState> get _canvas => _pages.editor;
  String get _primaryId => 'lec:${widget.lectureId}';
  bool _resumeRecording = false;

  void _revealRecording() {
    if (_pages.active != null && _pages.active!['id'] != _primaryId) {
      unawaited(
        _selectTab({
          'id': _primaryId,
          'title': ctl.lecture?.title ?? '',
        }, resumeRecording: true),
      );
    } else {
      _canvas.currentState?.openLectureReader(showTools: false);
    }
  }

  Future<void> _selectTab(Map tab, {bool resumeRecording = false}) async {
    if (tab['id'] == (_pages.active?['id'] ?? _primaryId)) return;
    await _pages.select(
      tab,
      attached: () => mounted,
      update: (change) => setState(() {
        change();
        _resumeRecording = resumeRecording;
      }),
    );
  }

  StreamSubscription? _sub;
  late final PlayerHub _hub;
  bool _resumeShown = false;

  // Arrow-key hold → speed boost (Kazumi style).
  Timer? _holdTimer;
  bool _held = false;

  bool get _desktop =>
      !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);

  @override
  void initState() {
    super.initState();
    final app = context.read<AppState>();
    _hub = context.read<PlayerHub>();
    ctl = LecturePlayer(
      api: app.api,
      lectureId: widget.lectureId,
      initialPositionMs: widget.startMs,
      opensInCanvas: widget.startMs == null,
      prefs: context.read<UiPrefs>(),
    );
    ctl.addListener(_onCtl);
    ctl.load().then((_) {
      if (!mounted) return;
      _hub.value = ctl;
    });
    _sub = app.events.listen((e) {
      final d = e['data'];
      if (e['type'] == 'lecture_changed' && d is Map && d['reason'] == 'sync') {
        unawaited(ctl.reloadSyncedState());
        return;
      }
      if (d is Map && d['lecture_id'] == widget.lectureId) {
        if (e['type'] == 'lecture_changed') {
          switch (d['what']) {
            case 'timeline':
              ctl.reloadTimeline();
            case 'courseware':
              ctl.reloadCourseware();
            default:
              ctl.reloadTranscript();
              ctl.reloadCourseware();
          }
        } else if (e['type'] == 'notes_changed') {
          ctl.reloadNotes();
        }
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) {
      _playerRoutes[ctl] = (route: route, showRecording: _revealRecording);
    }
  }

  void _onCtl() {
    if (_resumeShown ||
        ctl.loading ||
        ctl.resumedFrom <= 0 ||
        widget.startMs != null) {
      return;
    }
    _resumeShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _view.currentState?.showResume(ctl.resumedFrom);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _holdTimer?.cancel();
    _focus.dispose();
    ctl.removeListener(_onCtl);
    _hub.detach(ctl);
    if (_fullscreen) _setFullscreen(false);
    ctl.close();
    super.dispose();
  }

  Future<void> _setFullscreen(bool v) async {
    if (_desktop) {
      await windowManager.setFullScreen(v);
    } else {
      await SystemChrome.setEnabledSystemUIMode(
        v ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
      await SystemChrome.setPreferredOrientations(
        v
            ? [
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ]
            : [],
      );
    }
    if (mounted) setState(() => _fullscreen = v);
  }

  bool _typing() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    return ctx != null &&
        (ctx.widget is EditableText ||
            ctx.findAncestorStateOfType<EditableTextState>() != null);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (_typing()) return KeyEventResult.ignored;
    if (!_fullscreen && (_canvas.currentState?.handleKey(e) ?? false)) {
      return KeyEventResult.handled;
    }
    final prefs = context.read<UiPrefs>();
    final k = e.logicalKey;
    final v = _view.currentState;
    if (k == LogicalKeyboardKey.arrowRight) {
      if (e is KeyDownEvent) {
        _held = false;
        _holdTimer = Timer(const Duration(milliseconds: 350), () {
          _held = true;
          ctl.startBoost();
        });
      } else if (e is KeyUpEvent) {
        _holdTimer?.cancel();
        if (_held) {
          ctl.endBoost();
        } else {
          v?.seekBy(prefs.seekStepSec);
        }
        _held = false;
      }
      return KeyEventResult.handled;
    }
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.keyK) {
      if (e is KeyDownEvent) ctl.togglePlayback();
    } else if (k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.keyJ) {
      v?.seekBy(-prefs.seekStepSec);
    } else if (k == LogicalKeyboardKey.keyL) {
      v?.seekBy(prefs.seekStepSec);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      v?.volumeBy(5);
    } else if (k == LogicalKeyboardKey.arrowDown) {
      v?.volumeBy(-5);
    } else if (k == LogicalKeyboardKey.bracketRight) {
      v?.cycleSpeed(1);
    } else if (k == LogicalKeyboardKey.bracketLeft) {
      v?.cycleSpeed(-1);
    } else if (k == LogicalKeyboardKey.keyF && e is KeyDownEvent) {
      _setFullscreen(!_fullscreen);
    } else if (k == LogicalKeyboardKey.escape && e is KeyDownEvent) {
      if (_fullscreen) {
        _setFullscreen(false);
      } else {
        return KeyEventResult.ignored;
      }
    } else if (k == LogicalKeyboardKey.keyM && e is KeyDownEvent) {
      ctl.setVolume(ctl.volume > 0 ? 0 : 100);
    } else if (k == LogicalKeyboardKey.keyC && e is KeyDownEvent) {
      prefs.update((p) => p.showSubtitles = !p.showSubtitles);
    } else if (k == LogicalKeyboardKey.keyB && e is KeyDownEvent) {
      ctl.addBookmark().then((b) {
        if (b != null) {
          v?.toast(
            l10n.playerBookmarkAdded(fmtClock(b.tMs)),
            Icons.bookmark_added_rounded,
          );
        }
      });
    } else if (k == LogicalKeyboardKey.keyP && e is KeyDownEvent) {
      _canvas.currentState?.openLectureReader();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _leave() async {
    if (_fullscreen) {
      await _setFullscreen(false);
      return;
    }
    if (!await _flushCanvas() || !mounted) return;
    unawaited(
      context
          .read<AppState>()
          .api
          .patchCanvas('lec:${widget.lectureId}', {
            'last_opened_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          })
          .catchError((_) {}),
    );
    setState(() => _allowPop = true);
    Navigator.of(context).pop();
  }

  Future<bool> _flushCanvas() async =>
      await _canvas.currentState?.prepareToLeave() != CanvasExit.stay;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final l = ctl.lecture;
        Widget body;
        AppBar? appBar;
        if (l == null && (ctl.loading || ctl.loadError != null)) {
          appBar = AppBar(leading: BackButton(onPressed: _leave));
          body = ctl.loading
              ? CenteredLoader(label: l10n.playerPreparing)
              : ErrorState(error: ctl.loadError!, onRetry: ctl.load);
        } else {
          final video = PlayerView(
            key: _view,
            ctl: ctl,
            embedded: !_fullscreen,
            fullscreen: _fullscreen,
            onFullscreen: () => _setFullscreen(!_fullscreen),
            onBack: _leave,
          );
          body = StudyCanvasSurface(
            prefs: context.watch<UiPrefs>(),
            fullscreen: _fullscreen,
            child: (_pages.active?['id'] as String?)?.startsWith('nb:') == true
                ? StudyCanvas(
                    key: _canvas,
                    host: CanvasHostAdapter.notebook(
                      ctl.api,
                      (_pages.active!['id'] as String).substring(3),
                    ),
                    pdfLibraryRoot: context.read<AppState>().daemon.libraryRoot,
                    title: _pages.active!['title'] as String,
                    onSelectTab: _selectTab,
                    onBack: _leave,
                  )
                : StudyCanvas(
                    key: _canvas,
                    onSelectTab: _selectTab,
                    focusCard: _pages.switched ? null : widget.focusCard,
                    openRecording:
                        _resumeRecording ||
                        !_pages.switched && widget.startMs != null,
                    pdfLibraryRoot: context.read<AppState>().daemon.libraryRoot,
                    host: CanvasHostAdapter.lecture(ctl.api, ctl),
                    video: ctl.sources.isNotEmpty
                        ? video
                        : Center(
                            child: Text(
                              ctl.mediaLoading
                                  ? l10n.playerPreparing
                                  : l10n.playerNoVideo,
                            ),
                          ),
                    panel: PlayerSidePanel(
                      ctl: ctl,
                      onAsk: (text) =>
                          _canvas.currentState?.askAboutLecture(text),
                    ),
                    fullscreen: _fullscreen,
                    onBack: _leave,
                  ),
          );
        }
        return PopScope(
          canPop: _allowPop,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            // System back returns from a followed citation before leaving.
            if (_canvas.currentState?.returnFromSource() ?? false) return;
            _leave();
          },
          child: ReportScreen(
            value: {
              'screen': l10n.studyTitle,
              'lecture_id': widget.lectureId,
              if (l != null) 'lecture': '${l.date} ${l.shortTitle}',
              if (ctl.course != null) 'course': ctl.course!.title,
              if (ctl.course != null) 'course_id': ctl.course!.id,
              'has_transcript': ctl.segments.isNotEmpty ? 'yes' : 'no',
            },
            child: Focus(
              focusNode: _focus,
              autofocus: true,
              onKeyEvent: _onKey,
              child: Scaffold(
                appBar: appBar,
                backgroundColor: _fullscreen
                    ? Colors.black
                    : cs.surfaceContainer,
                body: body,
              ),
            ),
          ),
        );
      },
    );
  }
}
