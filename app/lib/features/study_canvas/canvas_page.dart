import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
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
import '../assistant/assistant_controller.dart';
import '../player/lecture_player.dart';
import '../player/player_view.dart';
import '../player/recording_navigation.dart';
import 'study_canvas.dart';
import 'study_canvas_surface.dart';
import '../../l10n/l10n.dart';

/// The page route of each open player, so a seek can bring it back on top.
final _playerRoutes = Expando<ModalRoute<dynamic>>('playerRoute');

/// Closes the pages that cover [p]'s player (a note or practice opened from it).
void revealPlayer(PlayerHandle p) {
  final r = _playerRoutes[p];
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

Future<void> createBlankCanvas(BuildContext context, String courseId) async {
  String title = '';
  final name = await showDialog<String>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (_, update) => AlertDialog(
        title: Text(l10n.documentCanvasTitle),
        content: TextField(
          autofocus: true,
          maxLength: 100,
          onChanged: (v) => update(() => title = v.trim()),
          onSubmitted: (_) {
            if (title.isNotEmpty) Navigator.pop(dialog, title);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: title.isEmpty
                ? null
                : () => Navigator.pop(dialog, title),
            child: Text(l10n.documentCreate),
          ),
        ],
      ),
    ),
  );
  if (name == null || !context.mounted) return;
  try {
    final created = await context.read<AppState>().api.post('/api/notebooks', {
      'title': name,
      'course_id': courseId,
    });
    if (context.mounted) {
      await openCanvas(context, created['id'] as String, name);
    }
  } catch (e) {
    if (context.mounted) showSnack(context, '$e');
  }
}

Future<void> openCanvas(
  BuildContext context,
  String id,
  String title, {
  String? initialCardId,
  List<XFile> files = const [],
  bool discardIfEmpty = false,
}) async {
  final api = context.read<AppState>().api;
  // The notebooks endpoint returns a raw id; canvas listings already include the kind.
  final canonical = id.startsWith('lec:') || id.startsWith('nb:') ? id : 'nb:$id';
  final settled = await Navigator.of(context, rootNavigator: true).push<bool>(
    MaterialPageRoute(
      builder: (_) => CanvasPage(
        id: canonical,
        startInCanvas: true,
        title: title,
        canvasCardId: initialCardId,
        files: files,
      ),
    ),
  );
  // The daemon keeps the notebook unless it is still untitled and blank; a
  // local recovery draft also keeps it.
  if (discardIfEmpty && settled == true && canonical.startsWith('nb:')) {
    try {
      await api.deleteCanvas(canonical, onlyEmpty: true);
    } catch (_) {}
  }
}

class CanvasPage extends StatefulWidget {
  const CanvasPage({
    super.key,
    required this.id,
    this.title,
    this.files = const [],
    this.startMs,
    this.canvasCardId,
    this.startInCanvas,
    this.openTranscript = false,
    this.playbackTicket,
  }) : assert(id != '');
  final String id;
  final String? title;
  final List<XFile> files;
  bool get notebook => id.startsWith('nb:');
  String get localId => id.substring(id.indexOf(':') + 1);
  final int? startMs, playbackTicket;
  final String? canvasCardId;
  final bool? startInCanvas;
  final bool openTranscript;
  @override
  State<CanvasPage> createState() => _CanvasPageState();
}

class _CanvasPageState extends State<CanvasPage> {
  LecturePlayer? _recording;
  final _view = GlobalKey<PlayerViewState>();
  final _focus = FocusNode(debugLabel: 'canvas');
  bool _fullscreen = false;
  late final bool _openInCanvas;
  bool _allowPop = false;
  bool _leaving = false;
  String? _initialCanvasCard;
  final _canvas = GlobalKey<StudyCanvasState>();
  StreamSubscription? _sub;
  late final PlayerHub _hub;
  bool _resumeShown = false;
  PlayerHandle? _previousPlayer;

  // Arrow-key hold → speed boost (Kazumi style).
  Timer? _holdTimer;
  bool _held = false;

  bool get _desktop =>
      !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);

  @override
  void initState() {
    super.initState();
    final app = context.read<AppState>();
    _initialCanvasCard = widget.canvasCardId;
    if (widget.notebook) return;
    _hub = context.read<PlayerHub>();
    _previousPlayer = _hub.value;
    _openInCanvas =
        widget.canvasCardId != null ||
        (widget.startInCanvas ??
            (widget.startMs == null &&
                !widget.openTranscript &&
                widget.playbackTicket == null &&
                context.read<UiPrefs>().lectureCanvas));
    final ctl = _recording = LecturePlayer(
      api: app.api,
      lectureId: widget.localId,
      initialPositionMs: widget.startMs,
      opensInCanvas: _openInCanvas,
      prefs: context.read<UiPrefs>(),
    );
    ctl.canvasCommand = (op) async {
      final state = _canvas.currentState;
      return state != null && await state.runAssistantCommand(op);
    };
    ctl.addListener(_onCtl);
    unawaited(_loadRecording(ctl, ticket: widget.playbackTicket));
    _sub = app.events.listen((e) {
      final d = e['data'];
      if (e['type'] == 'lecture_changed' && d is Map && d['reason'] == 'sync') {
        unawaited(ctl.reloadSyncedState());
        return;
      }
      if (d is Map && d['lecture_id'] == widget.localId) {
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

  Future<void> _loadRecording(LecturePlayer ctl, {int? ticket}) async {
    await ctl.load(playbackTicket: ticket);
    if (mounted &&
        ctl.loadError == null &&
        ModalRoute.isCurrentOf(context) == true) {
      _hub.value = ctl;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ctl = _recording;
    if (ctl != null) _playerRoutes[ctl] = ModalRoute.of(context);
  }

  void _onCtl() {
    final ctl = _recording;
    if (ctl == null ||
        _resumeShown ||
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
    final ctl = _recording;
    if (ctl != null) {
      ctl.removeListener(_onCtl);
      _hub.detach(
        ctl,
        restore: () {
          final previous = _previousPlayer;
          return previous != null && _playerRoutes[previous]?.isActive == true
              ? previous
              : null;
        },
      );
      ctl.close();
    }
    if (_fullscreen) _setFullscreen(false);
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
    if (_canvas.currentState?.handleKey(e) ?? false) {
      return KeyEventResult.handled;
    }
    final ctl = _recording;
    if (ctl == null || _canvas.currentState?.readingDocument == true) {
      return KeyEventResult.ignored;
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
      unawaited(navigateRecording(context, ctl));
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
    if (_leaving || (_canvas.currentState?.returnFromSource() ?? false)) return;
    _leaving = true;
    try {
      if (!await _flushCanvas() || !mounted) return;
      setState(() => _allowPop = true);
      if (widget.notebook) {
        Navigator.pop(context, _canvas.currentState?.settled ?? false);
      } else {
        Navigator.pop(context);
      }
    } finally {
      _leaving = false;
    }
  }

  Future<bool> _flushCanvas() async {
    final ok =
        await _canvas.currentState?.flush(allowLocalRecovery: true) ?? true;
    if (ok || !mounted) return ok;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l10n.studyUnsaved),
        content: Text(l10n.studyUnsavedBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(l10n.studyKeepEditing),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(c);
              _canvas.currentState?.exportRecovery();
            },
            child: Text(l10n.studyExportRecovery),
          ),
        ],
      ),
    );
    return false;
  }

  void _ask(String text) {
    final a = context.read<AssistantController>();
    a.send(text);
  }

  Future<void> _newCanvas() async {
    if (_canvas.currentState == null || !await _flushCanvas() || !mounted) {
      return;
    }
    await createBlankCanvas(context, _recording?.lecture?.courseId ?? '');
  }

  Widget _editor(AppState app, LecturePlayer? ctl) {
    if (ctl == null) {
      return StudyCanvas.notebook(
        key: _canvas,
        api: app.api,
        id: widget.localId,
        name: widget.title ?? l10n.documentCanvas,
        initialCardId: _initialCanvasCard,
        initialFiles: widget.files,
        pdfLibraryRoot: app.daemon.libraryRoot,
        onNewCanvas: _newCanvas,
        onBack: _leave,
      );
    }
    PlayerView video({required bool embedded}) => PlayerView(
      key: _view,
      embedded: embedded && !_fullscreen,
      ctl: ctl,
      fullscreen: _fullscreen,
      onFullscreen: () => _setFullscreen(!_fullscreen),
      onBack: _leave,
    );
    return StudyCanvas(
      key: _canvas,
      api: app.api,
      ctl: ctl,
      seedLessonMaterials: _openInCanvas,
      initialRecording: !_openInCanvas,
      openTranscript: widget.openTranscript,
      initialCardId: _initialCanvasCard,
      onInitialCardShown: () => _initialCanvasCard = null,
      pdfLibraryRoot: app.daemon.libraryRoot,
      video: video(embedded: true),
      focusedVideo: video(embedded: false),
      fullscreen: _fullscreen,
      onNewCanvas: _newCanvas,
      onBack: _leave,
      onAsk: _ask,
    );
  }

  Widget _body(LecturePlayer? ctl) {
    if (ctl?.loading == true) {
      return Scaffold(
        appBar: AppBar(leading: BackButton(onPressed: _leave)),
        body: CenteredLoader(label: l10n.playerPreparing),
      );
    }
    if (ctl?.loadError case final error?) {
      return Scaffold(
        appBar: AppBar(leading: BackButton(onPressed: _leave)),
        body: ErrorState(error: error, onRetry: () => _loadRecording(ctl!)),
      );
    }
    return StudyCanvasSurface(
      prefs: context.watch<UiPrefs>(),
      fullscreen: _fullscreen,
      child: _editor(context.read<AppState>(), ctl),
    );
  }

  Widget _shell(LecturePlayer? ctl) {
    final lecture = ctl?.lecture;
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: ReportScreen(
        value: {
          'screen': widget.notebook ? l10n.documentCanvas : l10n.screenPlayer,
          'study_canvas': 'yes',
          if (widget.notebook) 'notebook_id': widget.localId,
          if (ctl != null) 'lecture_id': ctl.lectureId,
          if (lecture != null)
            'lecture': '${lecture.date} ${lecture.shortTitle}',
          if (ctl?.course case final course?) ...{
            'course': course.title,
            'course_id': course.id,
          },
          if (ctl != null)
            'has_transcript': ctl.segments.isNotEmpty ? 'yes' : 'no',
        },
        child: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Scaffold(
            backgroundColor: _fullscreen
                ? Colors.black
                : Theme.of(context).colorScheme.surfaceContainer,
            body: _body(ctl),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctl = _recording;
    if (ctl == null) return _shell(null);
    return ListenableBuilder(listenable: ctl, builder: (_, _) => _shell(ctl));
  }
}
