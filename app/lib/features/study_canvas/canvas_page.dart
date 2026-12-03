import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';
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
import 'study_canvas.dart';
import 'study_page_tabs.dart';
import 'study_canvas_surface.dart';
import '../../l10n/l10n.dart';

/// The page route of each open player, so a seek can bring it back on top.
final _playerRoutes =
    Expando<({ModalRoute<dynamic> route, VoidCallback showRecording})>(
      'lectureRoute',
    );

/// Returns to the canvas that owns this playhead.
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
      builder: (_) => CanvasPage(id: 'lec:$lectureId', startMs: seconds * 1000),
    ),
  );
}

class CanvasPage extends StatefulWidget {
  const CanvasPage({
    super.key,
    required this.id,
    this.title = '',
    this.focusCard,
    this.startMs,
    this.focusRecording = false,
    this.files = const [],
    this.packIds = const [],
    this.intent = '',
    this.discardIfEmpty = false,
  });
  final String id, title, intent;
  final String? focusCard;
  final int? startMs;
  final bool focusRecording;
  final List<XFile> files;
  final List<String> packIds;
  final bool discardIfEmpty;

  @override
  State<CanvasPage> createState() => _CanvasPageState();
}

class _CanvasPageState extends State<CanvasPage> {
  final _pages = CanvasPageSession();
  final _view = GlobalKey<PlayerViewState>();
  final _focus = FocusNode(debugLabel: 'canvas');
  late final PlayerHub? _hub;
  LecturePlayer? _lecture;
  StreamSubscription? _sub;
  Timer? _holdTimer;
  bool _fullscreen = false,
      _held = false,
      _leaving = false,
      _resumeShown = false;
  GlobalKey<StudyCanvasState> get _canvas => _pages.editor;
  String get _id => _pages.active?['id'] as String? ?? widget.id;
  bool get _desktop =>
      !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);

  @override
  void initState() {
    super.initState();
    _hub = context.read<PlayerHub?>();
    _bindRecording();
    _sub = context.read<AppState>().events.listen((e) {
      final ctl = _lecture;
      if (ctl == null) return;
      final d = e['data'];
      if (e['type'] == 'lecture_changed' && d is Map && d['reason'] == 'sync') {
        unawaited(ctl.reloadSyncedState());
        return;
      }
      if (d is Map && d['lecture_id'] == ctl.lectureId) {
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

  void _bindRecording() {
    _releaseRecording();
    if (!_id.startsWith('lec:')) return;
    final start = _pages.switched ? null : widget.startMs;
    final player = _lecture = LecturePlayer(
      api: context.read<AppState>().api,
      lectureId: _id.substring(4),
      initialPositionMs: start,
      opensInCanvas: start == null,
      prefs: context.read<UiPrefs>(),
    );
    player.addListener(_onRecording);
    unawaited(
      player.load().then((_) {
        if (mounted && identical(player, _lecture)) _hub?.value = player;
      }),
    );
  }

  void _releaseRecording() {
    _holdTimer?.cancel();
    _held = _resumeShown = false;
    final player = _lecture;
    _lecture = null;
    if (player == null) return;
    player.removeListener(_onRecording);
    _playerRoutes[player] = null;
    _hub?.detach(player);
    unawaited(player.close());
  }

  void _onRecording() {
    final ctl = _lecture;
    if (ctl == null || !mounted) return;
    setState(() {});
    if (_resumeShown || ctl.loading || ctl.resumedFrom <= 0) return;
    _resumeShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(ctl, _lecture)) {
        _view.currentState?.showResume(ctl.resumedFrom);
      }
    });
  }

  void _registerRoute() {
    final player = _lecture, route = ModalRoute.of(context);
    if (player != null && route != null) {
      _playerRoutes[player] = (
        route: route,
        showRecording: () => _canvas.currentState?.openLectureReader(),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _registerRoute();
  }

  Future<void> _selectTab(Map tab) async {
    if (tab['id'] == _id) return;
    await _pages.select(
      tab,
      attached: () => mounted,
      update: (change) {
        setState(change);
        _bindRecording();
        _registerRoute();
      },
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    _releaseRecording();
    _focus.dispose();
    if (_fullscreen) unawaited(_setFullscreen(false));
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
    final ctl = _lecture;
    if (ctl == null) return KeyEventResult.ignored;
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
    if (_leaving) return;
    if (_fullscreen) {
      await _setFullscreen(false);
      return;
    }
    _leaving = true;
    final editor = _canvas.currentState;
    if (editor == null || editor.document == null) {
      Navigator.pop(context);
      return;
    }
    final choice = await editor.prepareToLeave();
    if (!mounted) return;
    if (choice == CanvasExit.stay) {
      _leaving = false;
      return;
    }
    final check =
        widget.discardIfEmpty && !_pages.switched && choice == CanvasExit.saved;
    if (!check) {
      unawaited(
        context
            .read<AppState>()
            .api
            .patchCanvas(_id, {
              'last_opened_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
            })
            .catchError((_) {}),
      );
    }
    Navigator.pop(context, check ? true : null);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>(), prefs = context.watch<UiPrefs>();
    final ctl = _lecture, lesson = ctl?.lecture;
    final preparing =
        ctl != null && lesson == null && (ctl.loading || ctl.loadError != null);
    final title = _pages.active?['title'] as String? ?? widget.title;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !(_canvas.currentState?.returnFromSource() ?? false)) {
          _leave();
        }
      },
      child: ReportScreen(
        value: {
          'screen': l10n.studyTitle,
          'canvas_id': _id,
          if (ctl != null) 'lecture_id': ctl.lectureId,
          if (lesson != null) 'lecture': '${lesson.date} ${lesson.shortTitle}',
          if (ctl?.course case final course?) ...{
            'course': course.title,
            'course_id': course.id,
          },
          'has_transcript': ctl?.segments.isNotEmpty == true ? 'yes' : 'no',
        },
        child: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Scaffold(
            appBar: preparing
                ? AppBar(leading: BackButton(onPressed: _leave))
                : null,
            body: preparing
                ? ctl.loading
                      ? CenteredLoader(label: l10n.playerPreparing)
                      : ErrorState(error: ctl.loadError!, onRetry: ctl.load)
                : StudyCanvasSurface(
                    prefs: prefs,
                    fullscreen: _fullscreen,
                    child: StudyCanvas(
                      key: _canvas,
                      onSelectTab: _selectTab,
                      onBack: _leave,
                      host: ctl == null
                          ? CanvasHostAdapter.notebook(
                              app.api,
                              _id.substring(3),
                            )
                          : CanvasHostAdapter.lecture(app.api, ctl),
                      title: title.isEmpty ? null : title,
                      focusCard: _pages.switched ? null : widget.focusCard,
                      pdfLibraryRoot: app.daemon.libraryRoot,
                      fullscreen: _fullscreen,
                      initialFiles: _pages.switched ? const [] : widget.files,
                      packIds: _pages.switched ? const [] : widget.packIds,
                      initialIntent: _pages.switched ? '' : widget.intent,
                      openRecording: !_pages.switched && (widget.focusRecording || widget.startMs != null),
                      video: ctl == null
                          ? const SizedBox.shrink()
                          : ctl.sources.isEmpty
                          ? Center(
                              child: Text(
                                ctl.mediaLoading
                                    ? l10n.playerPreparing
                                    : l10n.playerNoVideo,
                              ),
                            )
                          : PlayerView(
                              key: _view,
                              ctl: ctl,
                              embedded: !_fullscreen,
                              fullscreen: _fullscreen,
                              onFullscreen: () => _setFullscreen(!_fullscreen),
                              onBack: _leave,
                            ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
