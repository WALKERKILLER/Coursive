import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:pasteboard/pasteboard.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/api.dart';
import '../../core/clipboard_files.dart';
import '../../core/ink_curve.dart';
import '../../core/format.dart';
import '../../core/models.dart';
import '../../core/plugins.dart';
import '../../core/ui_slots.dart';
import '../../theme/glass.dart';
import '../../theme/tokens.dart';
import '../../widgets/md_reader.dart';
import '../player/playback_focus.dart';
import '../player/player_view.dart' show EmbeddedVideoPreview;
import '../../widgets/coursive_markdown.dart';
import '../../widgets/pickers.dart';
import '../../widgets/reading_selection_menu.dart';
import '../../l10n/l10n.dart';
import '../player/lecture_player.dart';
import '../materials/unified_search.dart';
import '../library/note_reader.dart' show openRef;
import '../plugins/canvas_fallback.dart';
import '../plugins/plugin_actions.dart' show PluginViewPatch;
import '../plugins/plugin_contributions.dart' show PluginViewPatchScope;
import '../player/pdf_dock.dart';
import '../settings/models_page.dart' show AssistantModelButton;
import '../assistant/assistant_controller.dart';
import '../assistant/assistant_panel.dart';

import 'package:path/path.dart' as filePath;

import '../player/video_card_hold.dart';
import '../practice/quiz.dart';
import 'study_document.dart';
import 'study_query.dart';
import 'study_visual.dart';
import 'study_canvas_video.dart';
import 'study_canvas_papers.dart';
import 'study_canvas_top_bar.dart';
import 'study_canvas_persistence.dart';
import 'study_card_notes.dart';
export 'study_canvas_persistence.dart' show CanvasHostAdapter;
import 'study_attachment.dart';
import 'study_pdf_column.dart';
import 'study_shape.dart';
import 'outline_document.dart';
import 'outline_pdf.dart';
import 'reading_glow.dart';
import 'study_trace_overlay.dart';
import 'study_ghost_overlay.dart';
import 'study_draft_controller.dart';
import 'study_live_card.dart';
import '../plugins/canvas_skills.dart';
import 'study_selection_geometry.dart';
import 'study_transform.dart';
import 'study_input_router.dart';

import 'package:val_latex_flutter/val_latex_flutter.dart' hide Segment;

export '../../widgets/coursive_markdown.dart' show studyEvidenceMarkdown;

part 'study_import.dart';
part 'study_agent_ui.dart';
part 'study_draft_review.dart';
part 'study_memory_ui.dart';
part 'study_snapshot_capture.dart';
part 'study_source_navigation.dart';
part 'study_agent_stage.dart';
part 'study_shelf_ui.dart';
part 'study_brush_ui.dart';
part 'study_interaction.dart';
part 'study_connection_tools.dart';
part 'study_material_reader.dart';
part 'study_markdown_reader.dart';
part 'study_conversation_ui.dart';
part 'study_pdf_ui.dart';
part 'study_toolbar_ui.dart';
part 'study_edge_dock.dart';
part 'study_theme.dart';
part 'study_pen_palette.dart';
part 'study_shape_interaction.dart';
part 'study_stylus.dart';
part 'study_selection_tools.dart';
part 'study_card_actions.dart';
part 'study_transforms.dart';
part 'study_evidence.dart';
part 'study_outline_review.dart';
part 'study_outline_export.dart';
part 'study_plugin_ui.dart';

enum StudyTool { pan, select, pen, highlighter, eraser, region }

class StudyCanvas extends StatefulWidget {
  const StudyCanvas({
    super.key,
    required this.host,
    required this.onBack,
    this.title,
    this.initialFiles = const [],
    this.packIds = const [],
    this.initialIntent = '',
    this.video = const SizedBox.shrink(),
    this.panel = const SizedBox.shrink(),
    this.onClassic,
    this.onAsk,
    this.pdfLibraryRoot,
    this.focusCard,
    this.openCanvasPDF = DockPDF.open,
    this.readClipboardFiles = readMacClipboardFiles,
    this.readClipboardImage = _readClipboardImage,
    this.fullscreen = false,
  });
  final CanvasHostAdapter host;
  final String? title, focusCard;
  final List<XFile> initialFiles;
  final List<String> packIds;
  final String initialIntent;
  bool get standalone => host.standalone;
  Api get api => host.api;
  LecturePlayer get ctl => host.player!;
  final Widget video, panel;
  final VoidCallback? onClassic;
  final String? pdfLibraryRoot;
  final Future<Uint8List?> Function() readClipboardImage;
  final Future<List<String>> Function() readClipboardFiles;
  final Future<DockPDF> Function(String, String) openCanvasPDF;
  final VoidCallback onBack;
  final ValueChanged<String>? onAsk;
  final bool fullscreen;
  @override
  State<StudyCanvas> createState() => StudyCanvasState();
}

enum CanvasExit { saved, discard, stay }

class StudyCanvasState extends State<StudyCanvas>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  /// Theme-derived chrome colours for the whole workspace.
  StudyChrome get chrome => StudyChrome.of(context);

  /// Dark paper: ink and paper are toned for the dark scheme.
  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  StudyDocument? document;
  final _passageMarks = _MarkdownPassageMarks();
  Object? _loadError, _saveError;
  bool _resolvingConflict = false;

  /// Enabled plugins and whether one offers a canvas tool, read in [build].
  Set<String> _enabledPlugins = const {};
  bool _hasCanvasTools = false;
  StudyTool _tool = StudyTool.select;
  int _color = 0xff25344a;
  double _penWidth = 3;
  final _normalWidths = <double>[1, 3, 6];
  final _highlightWidths = <double>[12, 22, 32];
  List<double> get _widthSlots =>
      _brush.family == 'highlighter' ? _highlightWidths : _normalWidths;
  StudyBrush _brush = const StudyBrush(), _gestureBrush = const StudyBrush();
  double _gestureWidth = 3, _eraserSize = 18;
  int _gestureColor = 0xff25344a, _presetIndex = 0;
  List<StudyPenPreset> _presets = StudyPenPreset.defaults(_brushNames);
  String _eraserMode = 'partial', _paperStyle = 'ruled';
  int _paperColor = 0xffffffff;
  StudyDockPlacement _penPlacement = const StudyDockPlacement(
    StudyDockEdge.bottom,
  );
  StudyDockPlacement _aiPlacement = const StudyDockPlacement(
    StudyDockEdge.right,
    .34,
  );
  String? _canvasTitle;
  String? _editingPassage, _passageEditCheckpoint;
  bool _dockSmall = false;
  final _penItemKeys = <int, GlobalKey>{};
  final _eraserKey = GlobalKey();
  final _eraserLasso = <Offset>[], _lasso = <Offset>[];
  final _camera = ValueNotifier(0), _cursor = ValueNotifier(0);

  /// Carries the view to a new place instead of cutting to it; see [_flyTo].
  late final _fly = AnimationController(vsync: this, duration: Motion.long2)
    ..addListener(() => _flyStep?.call());
  void Function()? _flyStep;

  /// Where a finger rests on a card while the hold to move it runs.
  final _holdCue = ValueNotifier<Offset?>(null);
  final _selectionMenuKey = GlobalKey();
  final _cardActionsKey = GlobalKey();
  Rect? _stageRect, _selectionBounds;
  Offset? _eraserCursor, _pressureOrigin, _pressureStart;
  double _cursorRadius = 18, _pressureThreshold = .8;
  bool _pressureEraser = true, _temporaryEraser = false;
  bool _selectionReady = false, _selectionDragging = false;
  bool _selectionToolbarDocked = false, _selectionMeasurePending = false;
  List<Rect> _selectionObstacles = [];
  bool _groupTransform = false, _cropOnly = false;
  bool get _groupSelected => _selectionReady && !_cropOnly && _selectionBounds != null &&
      (_selection.length > 1 || _detail.strokeIds.isNotEmpty);
  bool _insideGroup(Offset point) => _groupSelected && _selectionBounds!.contains(point) &&
      (_groupTransform || _selectionPolygon.isEmpty ||
          (Path()..addPolygon(_selectionPolygon, true)).contains(point));
  StudySelectionHandle? _selectionHandle;
  Rect? _selectionResizeStart;
  List<Offset> _selectionResizePolygon = [];
  bool _lassoRectangle = false, _captureLasso = false;
  final _selectionKinds = StudySelectionKind.values.toSet();
  bool _selectionBusy = false;
  List<StudyAnchor>? _linkStart;
  Rect? _linkStartBounds;
  Timer? _pressureTimer;
  Timer? _shapeTimer;
  Timer? _cardHoldTimer;
  Offset? _cardHoldOrigin;
  Offset? _rotatePivot;
  double _rotateLast = 0;
  StudyTransformSession? _transformSession;
  int? _transformPointer, _transformCorner;
  Offset _transformStart = Offset.zero, _transformVector = Offset.zero;
  double _rotationRaw = 0, _rotationBase = 0;
  String? _rotationLabel;
  StudyAngleSnap _angleSnap = StudyAngleSnap();
  late final _draftReview = StudyDraftController(
    api: widget.api,
    canvas: widget.host.id,
    flush: flush,
    reloadDocument: () async {
      final remote = await widget.host.load();
      return mounted && await _load(synced: remote);
    },
    changed: () => setState(() {}),
    reportError: (error) => _toast('$error'),
  );
  String? _externalDesk;
  int? _ghostPointer;
  PointerRoute? _ghostRoute;
  final _canvasTraces = CanvasReadingTraces();
  ({
    int pointer,
    StudyDocument document,
    StudyCard card,
    StudyCardEdge edge,
    Offset down,
    ({StudyConnection link, bool fromEnd})? reconnect,
  })? _cardLinkDrag;
  _ConnectionPress? _connectionPress;
  String? _editingConnectionId;
  _EdgePanel? _edgePanel;
  final _cardLinkTip = ValueNotifier<Offset?>(null);
  final _readingContacts = <int>{}, _blockedTouches = <int>{};
  final _videoSurfacePointers = <int>{};
  final _videoControlPointers = <int>{};
  final _inputSurface = GlobalKey();
  StreamSubscription? _stylusEvents;
  Timer? _predictionExpiry;
  bool _predictionEnabled = true, _penButtons = true;
  List<InkPoint> _predicted = [];
  int _acceptedPredictions = 0;
  int? _lastRealStylusTime;
  Offset _lastRealStylusPosition = Offset.zero;
  Offset? _shapeHoldOrigin, _shapeHandle;
  StudyShape? _shape;
  List<InkPoint>? _shapePreview;
  int _pressureKeep = 0;

  final _topBarKey = GlobalKey();
  final _moduleKey = GlobalKey(), _toolbarKey = GlobalKey();
  final _sidebarThreads = <String, _CanvasThread>{};
  final _conversationKeys = <String, GlobalKey<_ConversationBodyState>>{};
  final _initialConversations = <String, Map>{};
  String? _activeConversation;

  /// Conversations mounted this session; a hidden one keeps its run going.
  final _liveThreads = <String>{};

  /// Last known turn count and question per conversation, for thread nodes.
  final _stageKeys = <GlobalKey>{};
  bool get _inlinePDF =>
      widget.pdfLibraryRoot != null &&
      (Platform.isMacOS ||
          Platform.isWindows ||
          Platform.isAndroid ||
          widget.openCanvasPDF != DockPDF.open);
  final _pdfBodies = <String, GlobalKey<_CanvasPdfState>>{};
  late final _papers = StudyCanvasPapers(
    host: () => widget.host,
    libraryRoot: () => widget.pdfLibraryRoot,
    openNative: widget.openCanvasPDF,
  );
  bool _pdfPageCard(StudyCard c) =>
      _inlinePDF &&
      c.type == 'pdf' &&
      c.pdfColumn.isNotEmpty &&
      document!.cards.any((p) => p.id == c.pdfColumn && p.type == 'pdfdoc');
  final _reader = _StudyReaderPosition();
  final _cardHeaderActions = <String, GlobalKey>{};
  final _composerFocus = FocusNode(debugLabel: 'study-composer');
  final _idleInput = TextEditingController();

  /// True while a stroke, pan or drag is under way; the stage steps back.
  final _gesturing = ValueNotifier(false);
  bool _stageOpen = false;
  bool _quickAsk = false, _quickSending = false, _quickImages = false;
  String? _quickError;
  final _quickInput = TextEditingController();
  final _sourceNavigations = <String, Future<void>>{};
  final _messageScroll = <String?, ScrollController>{};
  bool _snapshotting = false, _snapshotPreparing = false;
  final _snapshotFrames = <String, Uint8List>{};
  List<Offset> _selectionPolygon = [];

  /// The screenshot previewed in the quick composer once 「看图」 is on.
  StudySnapshot? _quickSnapshot;
  bool _quickCapturing = false;

  /// Views left by following citations, newest last; see [_goBack].
  final _bookmarks = <_ViewMark>[];

  /// The outline under review and, on a narrow window, whether the review
  /// steps down to show the source.
  _ReviewTarget? _review;
  bool _reviewPeek = false;
  final _reviewKey = GlobalKey();

  /// The review item last pointed at or focused.
  FocusNode? _reviewFocus;

  /// The citation under the pointer or keyboard focus, or the one just followed.
  final _evidenceFocus = ValueNotifier<Map?>(null);
  late final _evidenceSweep = AnimationController(
    vsync: this,
    duration: Motion.medium2,
  );
  late final _evidenceLanding = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  /// The open 课次素材 tab, or null when the shelf is away.
  _ShelfTab? _shelfTab, _shelfShown;
  final _shelfKey = GlobalKey();

  /// Where a dragged shelf item would land, in canvas pixels.
  final _dropHint = ValueNotifier<Rect?>(null);
  String _status = l10n.studyOpening;
  bool _importing = false, _disposed = false;
  final _persistence = StudyCanvasPersistence();
  final _deviceView = DeviceViewportPersistence();
  bool _startConsumed = false, _hasLocalDock = false;
  bool get _hasSaveError => _saveError != null || _deviceView.error != null;
  Timer? _syncCheck;
  StreamSubscription? _syncSubscription;
  bool _refreshing = false;
  final _scene = ValueNotifier(0), _live = ValueNotifier(0);
  final _selection = <String>{};
  final _detail = StudySelection();
  final _capture = GlobalKey();
  final _dockKey = GlobalKey(), _zoomKey = GlobalKey();
  final _localVideoKeys = <String, GlobalKey<StudyCanvasVideoState>>{};
  final _localVideoTimes = <String, int>{};
  Rect? _regionSelection, _sourceHighlight;
  void _update(VoidCallback action) => setState(action);
  final _pointers = <int, Offset>{};
  final _touchPointers = <int>{}, _stylusPointers = <int>{};
  List<InkPoint> _points = [];
  final List<StudyStroke> _prefix = [];
  int _prefixEnd = 0;
  final _prefixRevision = ValueNotifier<int>(0);
  void _clearPrefix() {
    _prefixEnd = 0;
    if (_prefix.isEmpty) return;
    _prefix.clear();
    _prefixRevision.value++;
  }

  String _anchor = '';
  Offset? _start, _last;
  Offset? _panCamera;
  bool _pdfPinching = false;
  bool _trackpadReading = false;
  bool _overReader(Offset local) {
    final point = _world(local);
    final card = document!.cards
        .where((c) => document!.visible(c.layer) && c.containsWorld(point))
        .lastOrNull;
    return card != null &&
        !card.collapsed &&
        card.readingSurface &&
        StudyCardTransform(card).toLocal(point).dy >= 36;
  }

  bool _onPdf(Offset global) => _pdfBodies.values.any((key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    return box != null &&
        box.hasSize &&
        box.size.contains(box.globalToLocal(global));
  });
  void _clearPaperCursor() {
    if (_eraserCursor != null) {
      _eraserCursor = null;
      _cursor.value++;
    }
  }

  Rect? _marquee;
  String? _dragCard;
  int _cardTextEpoch = 0;
  bool _erasing = false;
  double? _pinchDistance, _pinchZoom;
  Offset? _pinchWorld;
  int? _drawingPointer;
  bool _committingPlainInk = false;
  // Repainting the ink is sufficient between consecutive strokes on the same
  // surface. A selection, sidebar, history change or tool switch needs chrome.
  bool _sameInkSurface(String anchor) =>
      !_selectionReady && !_wholeCardSelected && !_quickAsk && !_stageOpen &&
      _review == null && _shelfTab == null &&
      (anchor.isEmpty ? _selection.isEmpty :
          _selection.length == 1 && _selection.contains(anchor) && _detail.objectId == anchor);

  final _inkCurve = InkCurve();
  int _pointBudget = 20000;
  Size _viewport = const Size(1000, 700);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      FocusManager.instance.addEarlyKeyEventHandler(_onFilePaste);
    }
    if (widget.standalone) _tool = StudyTool.pen;
    _load();
    unawaited(_draftReview.refresh());
    unawaited(_loadSidebarThreads());
    _syncCheck = Timer.periodic(const Duration(seconds: 5), (_) {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle == AppLifecycleState.paused ||
          lifecycle == AppLifecycleState.hidden ||
          lifecycle == AppLifecycleState.detached ||
          !mounted ||
          ModalRoute.of(context)?.isCurrent == false)
        return;
      unawaited(_refreshFromSync());
    });
    _syncSubscription = widget.api.sse('/api/events').listen((e) {
      final trace = e['data'];
      if (e['type'] == 'notes_changed' && trace is Map) {
        final note = trace['id'];
        final current = document;
        if (note is String && current != null) {
          unawaited(_cardNotes.refresh(current, noteId: note));
        } else if (note == null && trace['reason'] == 'sync') {
          // Received library files can change review state without a new document revision.
          unawaited(_draftReview.refresh());
        }
      }
      if (trace is Map && trace['canvas_id']==widget.host.id && ['canvas_draft_changed','canvas_draft_applied','canvas_changed'].contains(e['type'])) {
        if(['canvas_draft_changed','canvas_draft_applied'].contains(e['type'])||trace['commit_id']!=null)unawaited(_draftReview.refresh());
        if(e['type']=='canvas_changed'&&trace['commit_id']!=null&&!_draftReview.busy)unawaited(_refreshFromSync());
      }
      if (e['type'] == 'canvas_trace' && trace is Map && trace['canvas_id'] == widget.host.id) {
        _canvasTraces.update(trace);
        if(trace['tool']=='locate_verified'&&_externalDesk!=null&&trace['object_id'] is String)_locateMemoryCard(trace['object_id'] as String);
      }
      if (e['type'] == 'sync_done' &&
          ((e['data'] as Map?)?['downloaded'] as num? ?? 0) > 0) {
        final d = document;
        if (d != null) unawaited(_cardNotes.refresh(d));
        unawaited(_refreshFromSync());
      }
    }, onError: (_) {});
    unawaited(_titlebar(true));
    unawaited(_startStylus());
    _loadBrushSettings();
    _loadLayout();
  }

  Future<void> _titlebar(bool canvas) async {
    if (!Platform.isMacOS) return;
    try {
      await windowManager.setTitleBarStyle(
        canvas ? TitleBarStyle.hidden : TitleBarStyle.normal,
      );
      if (canvas && !mounted)
        await windowManager.setTitleBarStyle(TitleBarStyle.normal);
    } on PlatformException catch (_) {
      // Window chrome is optional; canvas navigation remains in the toolbar.
    } on MissingPluginException catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refreshFromSync());
    if (state != AppLifecycleState.resumed) {
      _finishTransform(cancel: true);
      _cancelCardHold();
      _cancelShapeHold();
      _clearPrediction();
    } else {
      unawaited(_configureStylus());
    }
  }

  bool get _editingCanvas =>
      _transformSession != null ||
      _importing ||
      _selectionBusy ||
      (document != null && _persistence.hasChanges(document!)) ||
      _drawingPointer != null ||
      _erasing ||
      _dragCard != null ||
      _rotatePivot != null ||
      _pdfPinching;

  bool get _wholeCardSelected =>
      _selection.isNotEmpty && _detail.objectId == null;

  Future<bool> _load({Map? synced, bool useRemote = false}) async {
    try {
      final data = synced ?? await widget.host.load();
      if (!mounted) return false;
      final draft = useRemote ? null : await widget.host.recoveryDraft();
      if (!mounted) return false;
      if (synced != null && _editingCanvas) return false;
      final current = document;
      final view = current == null
          ? await widget.api.readCanvasViewport(widget.host.id) as Map
          : _viewportData(current);
      if (!mounted || synced != null && _editingCanvas) return false;
      final d = StudyDocument.fromJson(draft == null ? data : jsonDecode(draft) as Map);
      _applyViewport(d, view);
      if (draft != null) d.edit = 1;
      _persistence.loaded(data, d, recovered: draft != null);
      document?.dispose();
      document = d;
      _reader.recordings.clear();
      d.addListener(_changed);
      unawaited(_cardNotes.refresh(d));
      setState(() {
        _loadError = null;
        _saveError = null;
        _status = draft == null ? l10n.studySaved : l10n.canvasRecoveredDraft;
      });
      if (draft != null) return true;
      if (!_startConsumed) {
        _startConsumed = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;
          if(widget.focusCard case final id?) _locateMemoryCard(id);
          if (widget.initialFiles.isNotEmpty) await _import(provided: widget.initialFiles);
          if (mounted && widget.initialIntent.isNotEmpty) {
            await _startConversation(send: widget.initialIntent, bind: false, task: 'propose_draft');
          }
        });
      }
      return true;
    } catch (e) {
      if (mounted) {
        setState(() {
          if (useRemote && document != null) {
            _saveError = e;
            _status = l10n.studySaveFailed;
          } else {
            _loadError = e;
          }
        });
      }
      return false;
    }
  }

  late final _cardNotes = StudyCardNotes(
    widget.api,
    widget.host.id,
    (doc) => mounted && document == doc,
    (card, body) {
      _rebaseMarkdownNotes(card, body);
      setState(() {
        card.text = body;
        _cardTextEpoch++;
      });
    },
  );

  Future<void> _refreshFromSync() async {
    if (_refreshing || !mounted) return;
    _refreshing = true;
    try {
      final remote = await widget.host.load();
      final d = document;
      if (d == null || !mounted) return;
      if ((remote['base_hash'] ?? '') == d.baseHash && remote['revision'] == d.revision) return;
      // Finish an edit already in progress. Its save rebases against the latest
      // revision, so the last saved whole canvas wins (ADR 0022).
      if (_editingCanvas) return;
      await _load(synced: remote);
    } catch (_) {
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _resolveRemote(bool keepLocal) async {
    if (_resolvingConflict) return;
    final host = widget.host;
    setState(() => _resolvingConflict = true);
    try {
      final resolved = keepLocal
          ? await _persistence.keepLocal(document!, flush)
          : await _load(useRemote: true);
      if (resolved) await host.clearDraft();
    } catch (e) {
      if (mounted) setState(() => _saveError = e);
    } finally {
      if (mounted) setState(() => _resolvingConflict = false);
    }
  }

  void _changed() {
    if (_disposed) return;
    if (_selectionReady) {
      final strokes = document!.strokes.map((s) => s.id).toSet();
      final cards = document!.cards.map((c) => c.id).toSet();
      _detail.strokeIds.removeWhere((id) => !strokes.contains(id));
      _selection.removeWhere((id) => !cards.contains(id));
      _selectionBounds = _regionSelection ?? _boundsOfSelection();
      if (_selectionBounds == null && _detail.objectId == null)
        _selectionReady = false;
    }
    _persistence.scheduleSave(
      busy: () => _drawingPointer != null || _erasing || _dragCard != null,
      flush: flush,
    );
    _scene.value++;
    if (_status != l10n.studyPendingSave ||
        (!_committingPlainInk && !_erasing)) {
      setState(() => _status = l10n.studyPendingSave);
    }
  }

  Future<CanvasExit> prepareToLeave() async {
    if (_reader.current != null) {
      _closeMaterialReader();
      return CanvasExit.stay;
    }
    var viewOnly = false;
    try {
      while (mounted && !_resolvingConflict && await flush()) {
        if (document == null || _deviceView.isSaved) return CanvasExit.saved;
        if (_deviceView.error != null) {
          viewOnly = true;
          break;
        }
        // The view moved while saving the document. Drain that newer view too.
      }
    } catch (_) {
      // Offer the same recovery choices when a nested editor cannot flush.
    }
    if (!mounted) return CanvasExit.stay;
    final discard = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(viewOnly ? l10n.studyViewportUnsaved : l10n.studyUnsaved),
        content: Text(viewOnly ? l10n.studyViewportUnsavedBody : l10n.studyUnsavedBody),
        actions: [
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(c).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(c, true),
            child: Text(l10n.studyDiscardAndLeave),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(l10n.studyKeepEditing),
          ),
          if (!viewOnly) FilledButton(
            onPressed: () {
              Navigator.pop(c, false);
              exportRecovery();
            },
            child: Text(l10n.studyExportRecovery),
          ),
        ],
      ),
    );
    return discard == true ? CanvasExit.discard : CanvasExit.stay;
  }

  // Content operations depend on the document save. Exit also checks the device view.
  Future<bool> flush() async {
    if (_transformSession != null) return false;
    if (!_deviceView.isSaved) {
      await _flushViewport();
      if (_transformSession != null) return false;
    }
    _persistence.cancelScheduledSave();
    for (final key in _pdfBodies.values.toList()) {
      if (!(await key.currentState?.flush() ?? true)) return false;
    }
    final d = document;
    if (_persistence.hasConflict) return false;
    if (d == null || !_persistence.hasChanges(d)) return true;
    try {
      if (mounted) setState(() => _status = l10n.studySaving);
      await _persistence.save(widget.host, d);
      if (mounted)
        setState(() {
          _saveError = null;
          _status = l10n.studySaved;
        });
      return true;
    } catch (e) {
      if (mounted)
        setState(() {
          _saveError = e;
          _status = l10n.studySaveFailed;
        });
      return false;
    }
  }

  /// The system back action first returns from a followed citation.
  bool returnFromSource() => document != null && _goBack();

  // macOS text-selection shortcuts can consume Paste before the player Focus
  // receives it. Route only the active canvas gesture before normal dispatch.
  KeyEventResult _onFilePaste(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyV ||
        !_commandOnly() ||
        !mounted ||
        document == null ||
        widget.fullscreen || _reader.current != null ||
        ModalRoute.of(context)?.isCurrent != true) {
      return KeyEventResult.ignored;
    }
    final contextWithFocus = FocusManager.instance.primaryFocus?.context;
    final field = contextWithFocus?.widget is EditableText
        ? contextWithFocus!.widget as EditableText
        : contextWithFocus?.findAncestorWidgetOfExactType<EditableText>();
    if (field != null && !field.readOnly) return KeyEventResult.ignored;
    unawaited(_import(fromClipboard: true));
    return KeyEventResult.handled;
  }

  bool _commandOnly() {
    // Remote keyboards and accessibility input can report Command without a
    // left/right flag on macOS. The native raw event preserves that flag.
    final pressed = LogicalKeyboardKey.collapseSynonyms({
      ...HardwareKeyboard.instance.logicalKeysPressed,
      // ignore: deprecated_member_use
      ...RawKeyboard.instance.keysPressed,
    });
    final modifier = Platform.isMacOS ? LogicalKeyboardKey.meta : LogicalKeyboardKey.control;
    return pressed.contains(modifier) &&
        !pressed.contains(LogicalKeyboardKey.shift) &&
        !pressed.contains(Platform.isMacOS ? LogicalKeyboardKey.control : LogicalKeyboardKey.meta) &&
        !pressed.contains(LogicalKeyboardKey.alt);
  }

  bool handleKey(KeyEvent e) {
    if (e is! KeyDownEvent || document == null) return false;
    if (_reader.current != null) {
      if (e.logicalKey != LogicalKeyboardKey.escape) return false;
      _closeMaterialReader();
      return true;
    }
    if (e.logicalKey == LogicalKeyboardKey.escape && _editingConnectionId != null) {
      _dismissConnection();
      return true;
    }
    // Typing in the composer or a card must not switch tools.
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus != null &&
        (focus.widget is EditableText ||
            focus.findAncestorWidgetOfExactType<EditableText>() != null))
      return false;
    final k = e.logicalKey;
    final keys = HardwareKeyboard.instance;
    // Esc steps back one level: composer, selection, then a followed citation.
    if (k == LogicalKeyboardKey.escape) {
      if (_cardLinkDrag != null) {
        _connectionPress = null;
        _clearCardLink();
        return true;
      }
      if (_quickAsk) {
        _update(() => _quickAsk = false);
        return true;
      }
      if (_selectionReady || _selection.isNotEmpty) {
        _clearSelection();
        return true;
      }
      return _goBack();
    }
    if ((keys.isAltPressed && k == LogicalKeyboardKey.arrowLeft) ||
        (keys.isMetaPressed && k == LogicalKeyboardKey.bracketLeft)) {
      return _goBack();
    }
    if ((k == LogicalKeyboardKey.enter ||
            k == LogicalKeyboardKey.numpadEnter) &&
        _tool == StudyTool.region &&
        _selectionReady &&
        !_quickAsk) {
      unawaited(_ask());
      return true;
    }
    if ((keys.isMetaPressed || keys.isControlPressed) &&
        k == LogicalKeyboardKey.keyZ) {
      keys.isShiftPressed ? document!.redo() : document!.undo();
      return true;
    }
    if (keys.isMetaPressed || keys.isControlPressed || keys.isAltPressed) return false;
    final tool = {
      LogicalKeyboardKey.keyV: StudyTool.select,
      LogicalKeyboardKey.keyH: StudyTool.pan,
      LogicalKeyboardKey.keyD: StudyTool.pen,
      LogicalKeyboardKey.keyE: StudyTool.eraser,
    }[k];
    if (tool != null) {
      _chooseTool(tool);
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    _cancelCardHold();
    unawaited(_titlebar(false));
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      FocusManager.instance.removeEarlyKeyEventHandler(_onFilePaste);
    }
    WidgetsBinding.instance.removeObserver(this);
    _syncCheck?.cancel();
    unawaited(_flushViewport());
    _disposed = true;
    _draftReview.dispose();
    _persistence.cancelScheduledSave();
    _syncSubscription?.cancel();
    if(_ghostPointer!=null&&_ghostRoute!=null)GestureBinding.instance.pointerRouter.removeRoute(_ghostPointer!,_ghostRoute!);
    if(_externalDesk case final session?)unawaited(widget.api.closeExternalCanvas(session).catchError((_)=>null));
    _canvasTraces.dispose();
    _pressureTimer?.cancel();
    _shapeTimer?.cancel();
    _predictionExpiry?.cancel();
    unawaited(_stylusEvents?.cancel());
    _fly.dispose();
    _holdCue.dispose();
    _camera.dispose();
    _cursor.dispose();
    _composerFocus.dispose();
    _idleInput.dispose();
    _quickInput.dispose();
    _evidenceFocus.dispose();
    _evidenceSweep.dispose();
    _evidenceLanding.dispose();
    _cardLinkTip.dispose();
    _gesturing.dispose();
    _dropHint.dispose();
    unawaited(_papers.close());
    document?.removeListener(_changed);
    document?.dispose();
    _prefixRevision.dispose();
    _scene.dispose();
    _live.dispose();
    super.dispose();
  }

  Offset _world(Offset p) => (p - document!.camera) / document!.zoom;
  StudyTool get _brushTool => _brush.family == 'highlighter'
      ? StudyTool.highlighter
      : StudyTool.pen;
  bool get _ink => _tool == StudyTool.pen || _tool == StudyTool.highlighter;
  bool get _writing =>
      _ink || _tool == StudyTool.eraser || _tool == StudyTool.region;
  Map<String,dynamic> _viewportData(StudyDocument d) => {
    'camera': {'x': d.camera.dx, 'y':d.camera.dy, 'z':d.zoom},
    'collapsed_ids': [for(final c in d.cards) if(c.collapsed) c.id],
    'dock_state': {'small':_dockSmall, 'pen':_penPlacement.json(), 'agent':_aiPlacement.json()},
  };

  void _applyViewport(StudyDocument d, Map view) {
    final camera = view['camera'] as Map?;
    if (camera != null) {
      d.camera = Offset((camera['x'] as num).toDouble(), (camera['y'] as num).toDouble());
      d.zoom = (camera['z'] as num).toDouble();
    }
    final collapsed = (view['collapsed_ids'] as List?)?.toSet();
    if(collapsed != null) {
      for(final c in d.cards) {
        if(c.pdfColumn.isEmpty && c.collapsed != collapsed.contains(c.id)) _setCardCollapsed(c, !c.collapsed);
      }
    }
    final dock = view['dock_state'] as Map?;
    if(dock != null && dock.isNotEmpty){
      _hasLocalDock = true;
      _dockSmall = dock['small'] == true;
      _penPlacement = StudyDockPlacement.parse(dock['pen'], _penPlacement);
      _aiPlacement = StudyDockPlacement.parse(dock['agent'], _aiPlacement);
    }
  }

  Future<bool> _flushViewport() async {
    final d = document;
    if (d == null) {
      _deviceView.cancelTimer();
      return true;
    }
    final hadError = _deviceView.error != null;
    final saved = await _deviceView.flush(widget.host, () => _viewportData(d));
    if (mounted && !_disposed && hadError != (_deviceView.error != null)) {
      setState(() {});
    }
    return saved;
  }

  void _scheduleViewport() {
    _deviceView.schedule(() {
      if (!mounted) return;
      setState(() {});
      unawaited(_flushViewport());
    });
  }

  void _cameraChanged() {
    _scheduleViewport();
    _camera.value++;
    final stage = _stageRect, view = _visibleWorld;
    if (stage == null ||
        !stage.contains(view.topLeft) ||
        !stage.contains(view.bottomRight)) {
      setState(() {});
    }

  }

  bool _selectsPdf(String id) =>
      _tool == StudyTool.region ||
      (_tool == StudyTool.select &&
          _selection.contains(id) &&
          _detail.objectId == null);

  bool _overControls(
    Offset global, {
    bool expandedInk = false,
    bool includePdf = true,
  }) {
    for (final key in [
      _dockKey,
      _zoomKey,
      _selectionMenuKey,
      _cardActionsKey,
      _reviewKey,
      _moduleKey,
      _toolbarKey,
      _topBarKey,
      _shelfKey,
      ..._stageKeys,
      if (includePdf)
        for (final entry in _pdfBodies.entries)
          if (!_selectsPdf(entry.key) &&
              (entry.value.currentState?.widget.root == null || expandedInk))
            entry.value,
    ]) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box != null &&
          box.hasSize &&
          box.size.contains(box.globalToLocal(global)))
        return true;
    }
    return false;
  }

  void _cancelCardHold() {
    _cardHoldTimer?.cancel();
    _cardHoldTimer = null;
    _cardHoldOrigin = null;
    _holdCue.value = null;
  }

  /// Moves the view to [camera] at [zoom] along one eased path. The point
  /// at the centre of the window travels in a straight line while the zoom
  /// changes geometrically, so the way there stays readable. Any touch,
  /// wheel or zoom stops it where it is.
  void _flyTo(Offset camera, double zoom) {
    final d = document!;
    _fly.stop();
    if (MediaQuery.disableAnimationsOf(context) ||
        ((d.camera - camera).distance < 1 && (d.zoom - zoom).abs() < .001)) {
      d
        ..zoom = zoom
        ..camera = camera;
      _cameraChanged();
      return;
    }
    final centre = _viewport.center(Offset.zero);
    final z0 = d.zoom, from = (centre - d.camera) / z0;
    final to = (centre - camera) / zoom;
    _flyStep = () {
      if (document != d) return _fly.stop();
      final t = Motion.emphasized.transform(_fly.value);
      d.zoom = z0 * math.pow(zoom / z0, t);
      d.camera = centre - Offset.lerp(from, to, t)! * d.zoom;
      _cameraChanged();
    };
    _fly.forward(from: 0);
  }

  void _down(PointerDownEvent e) {
    final d = document!;
    if (_editingConnectionId != null) _dismissConnection();
    final linkDrag = _cardLinkDrag;
    if (linkDrag != null &&
        (linkDrag.reconnect == null ||
            e.kind != PointerDeviceKind.touch ||
            !_touchPointers.contains(linkDrag.pointer))) {
      return;
    }
    // Controls remain usable by the other hand during pen contact.
    if (_overControls(e.position, includePdf: false) ||
        _videoControlPointers.contains(e.pointer))
      return;
    final point = _world(e.localPosition);
    final card = d.cards
        .where(
          (c) =>
              c.onCanvas &&
              d.visible(c.layer) &&
              c.containsWorld(point),
        )
        .lastOrNull;
    final actions = card == null
        ? null
        : _cardHeaderActions[card.id]?.currentContext?.findRenderObject()
              as RenderBox?;
    if (actions != null &&
        actions.hasSize &&
        actions.size.contains(actions.globalToLocal(e.position)))
      return;
    _trackStylusPresence(e);
    if (e.kind == PointerDeviceKind.touch &&
        (_touchBlocked || _blockedTouches.contains(e.pointer))) {
      _blockedTouches.add(e.pointer);
      return;
    }
    _cancelCardHold();
    _realStylus(e);
    _fly.stop();
    if (_drawingPointer != null && _drawingPointer != e.pointer) return;
    final stylus =
        e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus;
    _pointers[e.pointer] = e.localPosition;
    if (e.kind == PointerDeviceKind.touch) _touchPointers.add(e.pointer);
    if (_touchPointers.length == 2 && _drawingPointer == null) {
      _connectionPress = null;
      if (linkDrag != null) _clearCardLink();
      _finishTransform();
      _marquee = null;
      _lasso.clear();
      _selectionDragging = false;
      final touches = _touchPointers.map((id) => _pointers[id]!).toList();
      _pinchDistance = (touches.first - touches.last).distance;
      _pinchZoom = d.zoom;
      _pinchWorld = _world((touches.first + touches.last) / 2);
      _panCamera = null;
      setState(() => _pdfPinching = true);
      return;
    }
    if (_pointers.length > 1) return;
    final local = card == null
        ? Offset.zero
        : StudyCardTransform(card).toLocal(point);
    final header = card != null && local.dy < 36;
    final paper =
        card != null &&
        _inlinePDF &&
        (card.type == 'pdfdoc' || _pdfPageCard(card)) &&
        !header;
    final reading = card != null && !header && (paper || card.readerCard ||
        card.type == 'text' || (_tool == StudyTool.select && card.readingSurface));
    final pan =
        _tool == StudyTool.pan ||
        e.buttons == kMiddleMouseButton ||
        (e.kind == PointerDeviceKind.mouse &&
            HardwareKeyboard.instance.logicalKeysPressed.contains(
              LogicalKeyboardKey.space,
            ));
    if (_tool == StudyTool.select &&
        !pan &&
        card == null &&
        _beginConnectionPress(e, d, point)) {
      _clearSelection();
      return;
    }
    final owner = studyContactOwner(
      kind: e.kind,
      header: header,
      paper: paper,
      reading: reading,
      inkTool: _ink || _tool == StudyTool.eraser,
      lasso: _tool == StudyTool.region,
      selectionHandle:
          _insideGroup(point) || (_cropOnly && _selectionReady &&
          _selectionBounds != null &&
          studySelectionHandleAt(_selectionBounds!, point, 16 / d.zoom) != null),
      pan: pan,
    );
    _start = _last = point;
    if (owner == StudyContactOwner.card ||
        (owner == StudyContactOwner.selection && !_quickAsk &&
            card != null && card == _singleFrameCard)) {
      if (card == null || !d.editable(card.layer)) return;
      if (!_selection.contains(card.id))
        _selection
          ..clear()
          ..add(card.id);
      _detail.clear();
      _selectionReady = false;
      _regionSelection = null;
      _selectionPolygon = [];
      _selectionBounds = null;
      if (!d.canTransformCard(card)) {
        setState(() {});
        return;
      }
      _dragCard = card.id;
      _transformSession = StudyTransformSession(
        d,
        Set.of(_selection),
        {},
        pivot: card.rect.center,
      );
      _transformStart = point;
      _persistence.cancelScheduledSave();
      setState(() {});
      return;
    }
    if (owner == StudyContactOwner.paper ||
        owner == StudyContactOwner.reading) {
      _readingContacts.add(e.pointer);
      _start = _last = null;
      return;
    }
    if (owner == StudyContactOwner.selection) {
      final selected = _selectionReady && _selectionBounds != null;
      final handle = selected && _cropOnly
          ? studySelectionHandleAt(_selectionBounds!, point, 16 / d.zoom)
          : null;
      if (handle != null) {
        _selectionHandle = handle;
        _selectionResizeStart = _selectionBounds;
        _selectionResizePolygon = List.of(_selectionPolygon);
        _selectionDragging = true;
      } else if (_insideGroup(point)) {
        _transformSession = StudyTransformSession(
          d,
          Set.of(_selection),
          Set.of(_detail.strokeIds),
          pivot: _selectionBounds!.center,
        );
        _transformStart = point;
        _selectionDragging = true;
      } else {
        _selectionReady = false;
        _selectionBounds = null;
        _detail.clear();
        _selection.clear();
        _regionSelection = null;
        _lasso
          ..clear()
          ..add(point);
        _marquee = Rect.fromPoints(point, point);
      }
      _scene.value++;
      setState(() {});
      return;
    }
    if (owner == StudyContactOwner.ink) {
      final switchToPen = _tool == StudyTool.select && stylus;
      if (switchToPen) _tool = StudyTool.pen;
      final temporary =
          e.kind == PointerDeviceKind.invertedStylus ||
          (_penButtons && stylus && (e.buttons & kPrimaryStylusButton) != 0);
      if (_tool == StudyTool.eraser || temporary) {
        _temporaryEraser = temporary;
        _beginErase(e, point);
        return;
      }
      if (!d.editable(d.activeLayer)) {
        _toast(l10n.studyLayerUnavailable);
        return;
      }
      final used = d.inkPointCount;
      if (d.strokes.length >= 29000 || used >= 490000) {
        _toast(l10n.studyInkLimit);
        return;
      }
      _pointBudget = math.min(20000, 499900 - used);
      _drawingPointer = e.pointer;
      _pressureStart = e.localPosition;
      _resetShape();
      _gestureBrush = _brush;
      _gestureWidth = _penWidth;
      _gestureColor = _color;
      _inkCurve.reset();
      _points = [InkPoint(point, _pressure(e))];
      _clearPrefix();
      _anchor = card?.id ?? '';
      _watchPressure(e);
      _watchShape(e);
      _live.value++;
      if (switchToPen || !_sameInkSurface(_anchor)) setState(() {});
      return;
    }
    if (e.kind == PointerDeviceKind.mouse && card != null && !pan) {
      _selection
        ..clear()
        ..add(card.id);
      _detail.clear();
      _regionSelection = null;
      setState(() {});
      return;
    }
    if (card == null && !pan) {
      _selection.clear();
      _detail.clear();
      _selectionReady = false;
      _selectionBounds = null;
    }
    _panCamera = d.camera;
    _start = e.localPosition;
    _scene.value++;
    setState(() {});
  }

  double _pressure(PointerEvent e) =>
      e.kind == PointerDeviceKind.stylus ||
          e.kind == PointerDeviceKind.invertedStylus
      ? ((e.pressure - e.pressureMin) /
                math.max(.001, e.pressureMax - e.pressureMin))
            .clamp(.05, 1)
      : .7;
  void _move(PointerMoveEvent e) {
    _trackStylusPresence(e);
    if (_drawingPointer == e.pointer) _realStylus(e);
    final d = document!;
    if (!_pointers.containsKey(e.pointer)) return;
    if (_moveConnectionPress(e)) return;
    if (_cardHoldOrigin != null) {
      final pen = e.kind == PointerDeviceKind.stylus;
      if ((e.localPosition - _cardHoldOrigin!).distance > (pen ? 6 : 8)) {
        _cancelCardHold();
      } else if (!pen && _panCamera == null) {
        _pointers[e.pointer] = e.localPosition;
        return;
      }
    }
    _pointers[e.pointer] = e.localPosition;
    if (!_gesturing.value) _gesturing.value = true;
    if (_pointers.length == 2 &&
        _pinchDistance != null &&
        _drawingPointer == null) {
      final p = _pointers.values.toList();
      d.zoom =
          (_pinchZoom! * (p[0] - p[1]).distance / math.max(1, _pinchDistance!))
              .clamp(.05, 8);
      d.camera = (p[0] + p[1]) / 2 - _pinchWorld! * d.zoom;
      _cameraChanged();
      return;
    }
    if (_pointers.length > 1) return;
    if (_readingContacts.contains(e.pointer)) return;
    final p = _world(e.localPosition);
    if (_pdfPinching) return;
    if (_panCamera != null) {
      d.camera = _panCamera! + e.localPosition - _start!;
      _cameraChanged();
      return;
    }
    if (_drawingPointer == e.pointer) {
      if (_shape != null) {
        _adjustShape(p);
        return;
      }
      _watchPressure(e);
      _watchShape(e);
      final previous = _points.last,
          delta = (p - previous.p) * (1 - _gestureBrush.smoothing * .7);
      if (delta.distance < .4 / d.zoom || _points.length >= _pointBudget)
        return;
      final pressure = _pressure(e);
      _inkCurve.append(previous.p, previous.p + delta, d.zoom, (position, t) {
        _points.add(InkPoint(position, previous.pressure + (pressure - previous.pressure) * t));
      }, limit: _pointBudget - _points.length, maxStep: _gestureBrush.family == 'highlighter' ? double.infinity : 4);
      // Painting translucent chunks separately leaves dark bands at their joins.
      while (_gestureBrush.family != 'highlighter' &&
          _points.length - _prefixEnd > 65) {
        _prefix.add(
          StudyStroke(
            id: studyId(),
            layer: d.activeLayer,
            points: _points.sublist(_prefixEnd, _prefixEnd + 65),
            color: _gestureColor,
            width: _gestureWidth,
            brush: _gestureBrush,
            tool: _tool == StudyTool.highlighter ? 'highlighter' : 'pen',
            anchor: _anchor,
            page:
                d.cards
                    .where((c) => c.id == _anchor && c.type == 'pdfdoc')
                    .firstOrNull
                    ?.page ??
                0,
          ),
        );
        _prefixEnd += 64;
        _prefixRevision.value++;
      }
      _live.value++;
      return;
    }
    if (_erasing) {
      _updateEraserCursor(e.localPosition);
      if (_eraserMode == 'lasso') {
        if (_eraserLasso.length < 1024 &&
            (_eraserLasso.last - p).distance > 3 / d.zoom)
          _eraserLasso.add(p);
        _cursor.value++;
      } else {
        _eraseAt(_last!, p);
      }
      _last = p;
      return;
    }
    if (_selectionDragging && _selectionBounds != null) {
      if (_selectionHandle != null) {
        final to = studyResizeSelection(
          _selectionResizeStart!,
          _selectionHandle!,
          p - _start!,
          24 / d.zoom,
        );
        final original = _selectionResizeStart!;
        final polygon = _selectionResizePolygon.isEmpty
            ? [to.topLeft, to.topRight, to.bottomRight, to.bottomLeft]
            : _selectionResizePolygon
                  .map(
                    (point) => Offset(
                      to.left +
                          (point.dx - original.left) *
                              to.width /
                              original.width,
                      to.top +
                          (point.dy - original.top) *
                              to.height /
                              original.height,
                    ),
                  )
                  .toList();
        // Only the crop geometry is needed while the edge follows the pointer.
        // Resolve card and ink membership once on release.
        _selectionBounds = to;
        _selectionPolygon = polygon;
        _cursor.value++;
        _update(() {});
      } else {
        _transformSession?.preview(translation: p - _transformStart);
        _scene.value++;
        setState(() {});
      }
      _last = p;
      return;
    }
    if (_dragCard != null) {
      _moveHeldCard(p);
      return;
    }
    if (_marquee != null) {
      _marquee = _lassoRectangle
          ? Rect.fromPoints(_start!, p)
          : _marquee!.expandToInclude(Rect.fromPoints(p, p));
      if (!_lassoRectangle && (_lasso.last - p).distance > 2 / d.zoom) {
        if (_lasso.length >= 2048) {
          final reduced = [for (var i = 0; i < _lasso.length; i += 2) _lasso[i]];
          _lasso..clear()..addAll(reduced);
        }
        _lasso.add(p);
      }
      _cursor.value++;
    }
  }

  void _moveHeldCard(Offset p) {
    _transformSession?.preview(translation: p - _transformStart);
    _scene.value++;
    setState(() {});
  }

  Widget _videoInput(Widget child) => VideoCardHoldScope(
    writing: _writing,
    onSurfaceDown: (e) => _videoSurfacePointers.add(e.pointer),
    onControlDown: (e) => _videoControlPointers.add(e.pointer),
    onSurfaceEnd: (e) {
      _videoSurfacePointers.remove(e.pointer);
      _videoControlPointers.remove(e.pointer);
    },
    child: child,
  );

  void _up(PointerEvent e) {
    _trackStylusPresence(e);
    _blockedTouches.remove(e.pointer);
    _readingContacts.remove(e.pointer);
    final d = document!;
    if (!_pointers.containsKey(e.pointer)) return;
    _endConnectionPress(e);
    if (_transformSession != null && _transformPointer == null)
      _finishTransform(cancel: e is PointerCancelEvent);
    _cancelCardHold();
    _touchPointers.remove(e.pointer);
    if (_pdfPinching && _touchPointers.isEmpty)
      setState(() => _pdfPinching = false);
    if (_drawingPointer == e.pointer) {
      _clearPrediction();
      _lastRealStylusTime = null;
      _cancelShapeHold();
    }
    _pressureTimer?.cancel();
    _pressureTimer = null;
    _pressureOrigin = null;
    _pressureStart = null;
    _pointers.remove(e.pointer);
    if (_pointers.isEmpty) _gesturing.value = false;
    if (e is PointerCancelEvent && _drawingPointer == e.pointer) {
      _resetShape();
      _points = [];
      _clearPrefix();
      _drawingPointer = null;
      _scene.value++;
      _live.value++;
    }
    var repaintInkOnly = false;
    if (_drawingPointer == e.pointer) {
      final d = document!;
      repaintInkOnly = d.canUndo && !d.canRedo && _sameInkSurface(_anchor);
      if (_shape == null && _points.isNotEmpty && _points.length < _pointBudget) {
        final last = _points.last, tip = _world(e.localPosition);
        if ((tip - last.p).distance * d.zoom > .4) {
          _inkCurve.append(last.p, tip, d.zoom, (p, t) {
            _points.add(InkPoint(p, last.pressure));
          }, limit: _pointBudget - _points.length);
        }
      }
      final firstNew = d.strokes.length;
      _committingPlainInk = repaintInkOnly;
      try {
        d.addStroke(
          StudyStroke(
            id: studyId(),
            layer: d.activeLayer,
            points: List.of(_points),
            color: _gestureColor,
            width: _gestureWidth,
            brush: _gestureBrush,
            tool: _tool == StudyTool.highlighter ? 'highlighter' : 'pen',
            anchor: _anchor,
            page:
                d.cards
                    .where((c) => c.id == _anchor && c.type == 'pdfdoc')
                    .firstOrNull
                    ?.page ??
                0,
          ),
        );
        _commitShape(firstNew);
      } finally {
        _committingPlainInk = false;
      }
      final added = d.strokes.getRange(firstNew, d.strokes.length);
      _detail.clear();
      _detail.strokeIds.addAll(added.map((s) => s.id));
      var region = added
          .map((s) => s.bounds)
          .reduce((a, b) => a.expandToInclude(b))
          .inflate(16);
      _selectionPolygon = [];
      _regionSelection = region;
      _selection.clear();
      final anchored = d.cards.where((c) => c.id == _anchor).firstOrNull;
      if (anchored != null) {
        _selection.add(anchored.id);
        _detail.objectId = anchored.id;
        region = region.intersect(_sourceBounds(anchored));
        _detail.region = _normalizeRegion(region, _sourceBounds(anchored));
      } else {
        _detail.region = region;
      }
      _points = [];
      _clearPrefix();
      _drawingPointer = null;
      _resetShape();
      _scene.value++;
      _live.value++;
    }
    if (_pointers.length == 1 && _pinchDistance != null) {
      _pinchDistance = null;
      _panCamera = d.camera;
      _start = _pointers.values.single;
    }
    if (_pointers.isEmpty) {
      if (_erasing && _eraserMode == 'lasso' && e is! PointerCancelEvent) {
        d.eraseLasso(_eraserLasso);
        _eraserLasso.clear();
      }
      if (_tool == StudyTool.region &&
          _marquee != null &&
          e is! PointerCancelEvent) {
        _finishSelection(_world(e.localPosition));
      }
      if (_selectionHandle != null) {
        final cancelled = e is PointerCancelEvent;
        _setRegionSelection(
          cancelled ? _selectionResizeStart! : _selectionBounds!,
          cancelled ? _selectionResizePolygon : _selectionPolygon,
          keepCrop: true,
        );
      }
      // The composer's screenshot follows the resized region.
      if (_selectionHandle != null && _quickAsk && _quickImages) {
        unawaited(_previewQuickVision());
      }
      _selectionHandle = null;
      _selectionResizeStart = null;
      _selectionResizePolygon = [];
      _selectionDragging = false;
      _temporaryEraser = false;
      _eraserCursor = null;
      _cursor.value++;
      _lasso.clear();
      _eraserLasso.clear();
      _panCamera = null;
      _start = _last = null;
      _marquee = null;
      _dragCard = null;
      _erasing = false;
      _pinchDistance = null;
      _scene.value++;
      if (!repaintInkOnly) setState(() {});
    }
  }

  void _scroll(PointerSignalEvent e) {
    if (e is! PointerScrollEvent ||
        _cardLinkDrag != null ||
        _drawingPointer != null ||
        _overControls(e.position, includePdf: _tool != StudyTool.pan) ||
        (_tool == StudyTool.select &&
            _overReader(e.localPosition) &&
            !HardwareKeyboard.instance.isMetaPressed &&
            !HardwareKeyboard.instance.isControlPressed))
      return;
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      _fly.stop();
      final d = document!;
      if (HardwareKeyboard.instance.isMetaPressed ||
          HardwareKeyboard.instance.isControlPressed) {
        final p = _world(e.localPosition);
        d.zoom = (d.zoom * math.exp(-e.scrollDelta.dy * .002)).clamp(.05, 8);
        d.camera = e.localPosition - p * d.zoom;
      } else {
        d.camera -= e.scrollDelta;
      }
      _cameraChanged();
    });
  }

  void _zoomBy(double factor) {
    _fly.stop();
    final d = document!,
        center = _viewport.center(Offset.zero),
        p = _world(_viewport.center(Offset.zero));
    d.zoom = (d.zoom * factor).clamp(.05, 8);
    d.camera = center - p * d.zoom;
    _cameraChanged();
  }

  void _fit() {
    final d = document!;
    final cards = d.cards.where(
      (a) => a.onCanvas && d.visible(a.layer),
    );
    var r = cards.isEmpty
        ? const Rect.fromLTWH(0, 0, 880, 550)
        : cards.first.rect;
    for (final c in cards) {
      r = r.expandToInclude(c.rect);
    }
    _fitBounds(r);
  }

  void _fitBounds(Rect r) {
    final zoom = math
        .min(
          (_viewport.width - 100) / r.width,
          (_viewport.height - 100) / r.height,
        )
        .clamp(.05, 1.5)
        .toDouble();
    _flyTo(_viewport.center(Offset.zero) - r.center * zoom, zoom);
  }

  void _toast(String s) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  Future<void> _setPDFView(StudyCard c, String view) async {
    if (_importing ||
        !await flush() ||
        !mounted ||
        !document!.cards.contains(c))
      return;
    if (view == 'column') {
      await _expandPDFColumn(c);
      return;
    }
    try {
      if (c.pdfColumn.isNotEmpty)
        document!.collapsePDFColumn(c.id);
      else
        document!.checkpoint();
      c.pdfPaged = view == 'paged';
      if (c.collapsed) {
        c.collapsed = false;
        c.rect = Rect.fromLTWH(
          c.rect.left,
          c.rect.top,
          c.rect.width,
          math.max(240, c.expandedH),
        );
      }
      document!.changed();
      await flush();
    } catch (e) {
      if (mounted) _toast('$e');
    }
  }

  Future<void> _expandPDFColumn(StudyCard root) async {
    if (_importing) return;
    final d = document!;
    setState(() => _importing = true);
    try {
      d.beginPDFColumn(root);
      if (!await flush()) return;
      for (var page = 1; page <= root.pageCount; page++) {
        if (!mounted || !d.cards.contains(root) || root.pdfColumn != root.id)
          return;
        if (d.pdfPages(root.id).any((c) => c.page == page)) continue;
        setState(() => _status = '正在展开课件 $page / ${root.pageCount} 页');
        final data = await _papers.expandedPage(root, page, native: _inlinePDF);
        if (!mounted || !d.cards.contains(root) || root.pdfColumn != root.id)
          return;
        d.appendPDFPage(root, page, data);
        if (!await flush()) return;
      }
    } catch (e) {
      if (mounted) _toast('展开未完成：$e。已展开的页面和笔迹已保留，可点击“继续展开整列”重试');
    } finally {
      if (mounted)
        setState(() {
          _importing = false;
        });
    }
  }

  Future<void> _collapsePDFColumn(String id) async {
    try {
      document!.collapsePDFColumn(id);
      await flush();
    } catch (e) {
      if (mounted) _toast('$e');
    }
  }

  static const _fileExtensions = [
    'pdf', 'png', 'jpg', 'jpeg', 'gif', 'webp', 'txt', 'md', 'markdown',
    'mp4', 'mov', 'm4v', 'webm', 'mkv',
  ];

  Future<void> _import({
    String? courseware,
    bool wholeCourse = false,
    List<XFile>? provided,
    bool fromClipboard = false,
    Offset? at,
  }) async {
    if (_importing) return;
    final d = document!;
    if (!d.editable(d.activeLayer)) {
      _toast(l10n.studyPickLayer);
      return;
    }
    setState(() {
      _importing = true;
      _status = l10n.studyImporting;
    });
    try {
      final files = <_StudyImportFile>[];
      if (provided != null) {
        files.addAll(provided.map(_StudyImportFile.local));
      } else if (fromClipboard) {
        final paths = Platform.isMacOS ? await widget.readClipboardFiles() : <String>[];
        for (final path in paths.toSet()) {
          final suffix = filePath.extension(path).toLowerCase();
          if (suffix.length > 1 && _fileExtensions.contains(suffix.substring(1)) &&
              await FileSystemEntity.type(path) == FileSystemEntityType.file) {
            files.add(_StudyImportFile.local(XFile(path)));
          }
        }
        if (files.isEmpty) {
          if (paths.isNotEmpty) {
            if (mounted) _toast(l10n.studyShelfUnsupported);
            return;
          }
          final image = await _clipboardFile(widget.readClipboardImage);
          if (image == null) return;
          files.add(image);
        }
      } else if (courseware == null) {
        final file = await openFile(acceptedTypeGroups: [
          XTypeGroup(label: l10n.studyMaterials, extensions: _fileExtensions),
        ]);
        if (file == null) return;
        files.add(_StudyImportFile.local(file));
      }
      if (!mounted || document != d) return;
      final center = at ?? _world(_viewport.center(Offset.zero));
      var y = center.dy - (at == null ? 120 : 60);
      final failures = <String>[];
      // A library reference produces one batch; copied files produce one each.
      for (final file in <_StudyImportFile?>[if (courseware != null) null, ...files]) {
        if (!mounted || document != d) return;
        try {
          final dynamic out;
          if (file != null) {
            final length = await file.length();
            if (length > 300 << 20) throw FormatException(l10n.studyFileTooLarge);
            out = await widget.api.importCanvasAsset(widget.host.id,
                    file.name, file.openRead(), length);
          } else {
            out = wholeCourse || widget.standalone
                ? await widget.api.importCanvasMaterial(widget.host.id, courseware!)
                : await widget.api.importStudyCourseware(widget.ctl.lectureId, courseware!);
          }
          if (!mounted || document != d) return;
          if (!d.editable(d.activeLayer)) throw StateError(l10n.studyPickLayer);
          final cards = [for (final a in out['objects'] as List) StudyCard.fromJson(a as Map)];
          if (cards.isEmpty) throw FormatException(l10n.studyShelfUnsupported);
          if (cards.length + d.cards.length > 2000) throw FormatException(l10n.studyCardLimit);
          d.checkpoint();
          for (final c in cards) {
            c.layer = d.activeLayer;
            c.rect = Rect.fromLTWH(center.dx - 160, y, c.rect.width, c.rect.height);
            y += c.rect.height + 36;
          }
          d.cards.addAll(cards);
          _selection..clear()..add(cards.first.id);
          d.changed();
          _tool = StudyTool.select;
          if (!await flush()) break;
        } catch (e) {
          failures.add(file == null ? '$e' : '${file.name} · $e');
        }
      }
      if (mounted && failures.isNotEmpty) _toast(l10n.studyImportError(failures.join('\n')));
    } catch (e) {
      if (mounted) _toast(l10n.studyImportError('$e'));
    } finally {
      if (mounted) setState(() {
        _importing = false;
        if (_saveError == null) _status = l10n.studySaved;
      });
    }
  }

  String _cardHeader(StudyCard card) {
    if (card.headerTitle.isNotEmpty) return card.headerTitle;
    if (card.passageNote) {
      final quote = card.sources.firstOrNull?.quote.trim();
      if (quote != null && quote.isNotEmpty) {
        return quote.replaceAll(RegExp(r'\s+'), ' ').characters.take(60).toString();
      }
    }
    if (card.type == 'pdf' && card.pdfColumn.isNotEmpty) {
      return l10n.studyCardPdfPage(card.title, card.page, card.pageCount);
    }
    return card.title;
  }

  Future<String?> _askCardTitle(String initial) async {
    var title = initial;
    return showDialog<String>(
      context: context,
      builder: (ctx) {
        void submit() {
          final value = title.trim();
          if (value.isNotEmpty && value.runes.length <= 240) Navigator.pop(ctx, value);
        }
        return StatefulBuilder(builder: (context, rebuild) => AlertDialog(
          title: Text(l10n.commonRename),
          content: TextFormField(
            initialValue: initial,
            autofocus: true,
            maxLength: 240,
            onChanged: (value) => rebuild(() => title = value),
            onFieldSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.commonCancel)),
            FilledButton(onPressed: title.trim().isEmpty || title.trim().runes.length > 240 ? null : submit, child: Text(l10n.commonSave)),
          ],
        ));
      },
    );
  }

  Future<void> _renameCard(StudyCard card) async {
    final d = document!;
    final initial = _cardHeader(card);
    final value = await _askCardTitle(initial);
    if (!mounted || document != d || !d.cards.contains(card) || !d.editable(card.layer) ||
        value == null || value == initial) return;
    d.checkpoint();
    card.headerTitle = value;
    d.changed();
  }

  Future<void> _text([StudyCard? card, TextRange? passage]) async {
    final identity = (card?.id, card?.type, card?.documentId, card?.generation);
    StudyCard? resolve(StudyDocument? doc) => doc?.cards.where((c) =>
      (c.id, c.type, c.documentId, c.generation) == identity &&
      doc.visible(c.layer) && doc.editable(c.layer)).firstOrNull;

    if (card != null && card.externalNote) {
      try {
        if (!await flush()) {
          if (mounted) _toast(l10n.studyPendingSave);
          return;
        }
        if (!mounted) return;
        final doc = document, target = resolve(document);
        if (doc == null || target == null ||
            !await _cardNotes.openEditor(doc, target)) {
          if (mounted) _toast(l10n.studySelectionChanged);
          return;
        }
        if (!mounted) return;
        card = resolve(document);
        if (card == null || card.text != target.text) {
          _toast(l10n.studySelectionChanged);
          return;
        }
      } catch (e) {
        if (mounted) _toast('$e');
        return;
      }
    }
    if (!mounted) return;
    final original = card?.text;
    final input = TextEditingController(text: original ?? '');
    if (passage != null &&
        passage.isValid &&
        passage.end <= input.text.length) {
      input.selection = TextSelection(
        baseOffset: passage.start,
        extentOffset: passage.end,
      );
    }
    final text = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(card == null ? l10n.studyAddText : l10n.studyEditText),
        content: SizedBox(
          width: 500,
          child: TextField(
            controller: input,
            autofocus: true,
            minLines: 5,
            maxLines: 15,
            maxLength: card?.markdownReader == true ? 800000 : 200000,
            decoration: InputDecoration(hintText: l10n.studyTextHint),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, input.text),
            child: Text(l10n.commonSave),
          ),
        ],
      ),
    );
    // Dialog animations can retain the input after the route result completes.
    Future.delayed(const Duration(milliseconds: 400), input.dispose);
    if (!mounted || text == null) return;
    final d = document;
    if (d == null) return;
    if (card != null) {
      card = resolve(d);
      if (card == null || card.text != original) {
        _toast(l10n.studySelectionChanged);
        return;
      }
    }
    if (utf8.encode(text).length > 800000) {
      _toast(l10n.studyFileTooLarge);
      return;
    }
    if (!d.editable(card?.layer ?? d.activeLayer)) {
      _toast(l10n.studyLocked);
      return;
    }
    if (card != null && card.externalNote) {
      try {
        final saved = await _cardNotes.save(d, card, identity.$3!, original!, text);
        if (!mounted) return;
        final live = resolve(document);
        if (live == null) {
          _toast(l10n.studySelectionChanged);
          return;
        }
        if (!identical(live, card)) {
          // A sync may replace the object while the daemon commits the note.
          // Read the canonical body once instead of replaying the write.
          if (!await _cardNotes.openEditor(document!, live) || live.text != text) {
            if (mounted) _toast(l10n.studySelectionChanged);
          }
          return;
        }
        if (!saved) {
          _toast(l10n.studySelectionChanged);
          return;
        }
      } catch (e) { if (mounted) _toast('$e'); return; }
    } else {
      d.checkpoint();
      if (card != null) {
        _rebaseMarkdownNotes(card, text);
        card.text = text;
      }
    }
    if (card == null) {
      final p = _world(_viewport.center(Offset.zero));
      final c = StudyCard(
        id: studyId(),
        type: 'text',
        layer: d.activeLayer,
        rect: Rect.fromLTWH(p.dx - 100, p.dy - 100, 480, 360),
        title: l10n.studyTextCard,
        text: text,
      );
      d.cards.add(c);
      _selection
        ..clear()
        ..add(c.id);
    }
    d.changed();
  }

  Future<void> _ask() async {
    final single = _singleFrameCard;
    if (single != null && !_selectionReady) {
      _selectionBounds = _regionSelection = single.visualBounds;
      _selectionPolygon = single.corners;
      _cropOnly = false;
      _selectionReady = true;
      _tool = StudyTool.region;
    }

    if (_selectionReady &&
        _selectionBounds != null &&
        _tool == StudyTool.region) {
      _update(() => _quickAsk = true);
      if (_quickImages && (!_hasSelectedImage || _detail.strokeIds.isNotEmpty)) {
        await _previewQuickVision();
      }
    } else {
      await _openConversation();
    }
  }

  Future<void> _sendQuickQuestion({_QuickStudyAction? action}) async {
    final text = _quickInput.text.trim();
    if ((text.isEmpty && action == null) || _quickSending) return;
    _update(() {
      _quickSending = true;
      _quickError = null;
    });
    try {
      if (_selection.isEmpty &&
          _detail.objectId == null &&
          _detail.strokeIds.isEmpty) {
        throw FormatException(l10n.studySelectionNeedsSource);
      }
      await _startConversation(
        send: switch (action) {
          null => text,
          _QuickStudyAction.outline =>
            text.isEmpty ? l10n.outlineAsk : '${l10n.outlineAsk}：$text',
          _QuickStudyAction.handout =>
            text.isEmpty
                ? l10n.studyHandoutPrompt
                : '${l10n.studyHandoutPrompt}\n\n$text',
        },
        selectionBounds: _selectionBounds,
        task: action == null ? null : 'propose_draft',
        allowImages: _quickImages,
        captureRegion: !_hasSelectedImage || _detail.strokeIds.isNotEmpty,
        snapshot: _quickImages ? _quickSnapshot : null,
      );
      if (!mounted) return;
      _quickInput.clear();
      _update(() {
        _quickAsk = false;
        _quickImages = false;
        _quickSnapshot = null;
        _tool = StudyTool.select;
      });
    } catch (e) {
      if (mounted) _update(() => _quickError = l10n.studyQuickSendFailed('$e'));
    } finally {
      if (mounted) _update(() => _quickSending = false);
    }
  }

  /// The player's full side panel (outline, AI tools) as a dialog.
  void _openPlayerPanel() => showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      child: SizedBox(
        width: 480,
        height: math.min(600, _viewport.height - 48),
        child: widget.panel,
      ),
    ),
  );

  void _layers() {
    showModalBottomSheet(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
          child: SizedBox(
            height: 330,
            child: Column(
              children: [
                ListTile(
                  title: Text(l10n.studyLayers),
                  trailing: IconButton(
                    tooltip: l10n.studyAddLayer,
                    icon: const Icon(Icons.add),
                    onPressed: () {
                      final d = document!;
                      if (d.layers.length >= 32) return;
                      d.checkpoint();
                      final l = StudyLayer(
                        studyId(),
                        l10n.studyLayerName(d.layers.length + 1),
                      );
                      d.layers.add(l);
                      d.activeLayer = l.id;
                      d.changed();
                      update(() {});
                    },
                  ),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final l in document!.layers)
                        ListTile(
                          selected: document!.activeLayer == l.id,
                          title: Text(l.name),
                          onTap: () {
                            setState(() => document!.activeLayer = l.id);
                            update(() {});
                          },
                          leading: IconButton(
                            tooltip: l10n.studyToggleVisible,
                            icon: Icon(
                              l.visible
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                            onPressed: () {
                              document!.checkpoint();
                              l.visible = !l.visible;
                              document!.changed();
                              update(() {});
                            },
                          ),
                          trailing: IconButton(
                            tooltip: l10n.studyToggleLocked,
                            icon: Icon(
                              l.locked
                                  ? Icons.lock_outline
                                  : Icons.lock_open_outlined,
                            ),
                            onPressed: () {
                              document!.checkpoint();
                              l.locked = !l.locked;
                              document!.changed();
                              update(() {});
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> exportRecovery() async {
    if (document == null) return;
    final dest = await getSaveLocation(
      suggestedName: '${l10n.studyTitle}-${widget.host.notebookId ?? widget.ctl.lectureId}.json',
    );
    if (dest == null || !mounted) return;
    try {
      await File(dest.path).writeAsString(jsonEncode(document!.json()));
      _toast(l10n.studyRecoverySaved);
    } catch (e) {
      _toast(l10n.studyExportError('$e'));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.fullscreen) return widget.video;
    final d = document;
    final error = _loadError;
    if (d == null || error != null) {
      return StudyCanvasOpening(error: error, onBack: widget.onBack, onRetry: _load);
    }
    _enabledPlugins = _activePlugins();
    _hasCanvasTools = _canvasToolContributions(context).isNotEmpty;
    return LayoutBuilder(
      builder: (_, size) {
        _viewport = Size(size.maxWidth, size.maxHeight);
        _measureSelectionControls();
        _selectionToolbarDocked =
            !_snapshotting &&
            !_selectionDragging && _transformSession == null &&
            _selectionReady &&
            !_quickAsk &&
            _tool == StudyTool.region &&
            _selectionBounds != null &&
            _selectionMenuRect() == null;
        if (_selectionToolbarDocked) {
          _viewport = Size(size.maxWidth, math.max(0, size.maxHeight - 56));
        }
        return Column(
          children: [
            Expanded(
              child: GlassBackdropScope(
                enabled:
                    defaultTargetPlatform != TargetPlatform.android ||
                    !_writing,
                child: _withMaterialReader(d, _canvas(d)),
              ),
            ),
            if (_selectionToolbarDocked)
              if (_reader.current == null) SizedBox(height: 56, child: _selectionToolbar(docked: true)),
          ],
        );
      },
    );
  }

  void _moveDock(String id, StudyDockPlacement next) {
    setState(() {
      switch (id) {
        case 'ai':
          _aiPlacement = next;
          _stageOpen = true;
        default:
          _penPlacement = next;
          _dockSmall = false;
      }
    });
    unawaited(_saveLayout());
  }

  Rect get _visibleWorld => Rect.fromLTWH(
    -document!.camera.dx / document!.zoom,
    -document!.camera.dy / document!.zoom,
    _viewport.width / document!.zoom,
    _viewport.height / document!.zoom,
  );

  Widget _canvas(StudyDocument d) {
    _reader.retainCards(d);
    final cardIds = d.cards.map((c) => c.id).toSet();
    _cardHeaderActions.removeWhere((id, _) => !cardIds.contains(id));
    _pdfBodies.removeWhere((id, _) => !cardIds.contains(id));
    _localVideoKeys.removeWhere((id, _) => !cardIds.contains(id));
    _localVideoTimes.removeWhere((id, _) => !cardIds.contains(id));
    final stage = _visibleWorld.inflate(
      math.max(_viewport.width, _viewport.height) / d.zoom,
    );
    _stageRect = stage;
    return RepaintBoundary(
      key: _inputSurface,
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Only the paper's hit-test path can start a drawing gesture.
            Listener(
              key: const ValueKey('study-input'),
              behavior: HitTestBehavior.translucent,
              onPointerHover: (e) {
                _trackStylusPresence(e);
                if (_onPdf(e.position)) {
                  _clearPaperCursor();
                  return;
                }
                if (_tool == StudyTool.eraser ||
                    e.kind == PointerDeviceKind.invertedStylus)
                  _updateEraserCursor(e.localPosition);
              },
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _up,
              onPointerSignal: _scroll,
              onPointerPanZoomStart: (e) {
                if (_cardLinkDrag != null ||
                    _drawingPointer != null ||
                    _erasing ||
                    _overControls(e.position, includePdf: false))
                  return;
                _trackpadReading =
                    _tool != StudyTool.pan && _overReader(e.localPosition);
                _fly.stop();
                _pinchZoom = d.zoom;
                _pinchWorld = _world(e.localPosition);
                _panCamera = d.camera;
              },
              onPointerPanZoomUpdate: (e) {
                if (_pinchWorld == null ||
                    _pinchZoom == null ||
                    _panCamera == null)
                  return;
                if (_trackpadReading && e.scale == 1) return;
                d.zoom = (_pinchZoom! * e.scale).clamp(.05, 8);
                d.camera = e.localPosition + e.pan - _pinchWorld! * d.zoom;
                _cameraChanged();
              },
              onPointerPanZoomEnd: (_) {
                _pinchWorld = null;
                _panCamera = null;
              },
              child: MouseRegion(
                onExit: (_) {
                  _eraserCursor = null;
                  _cursor.value++;
                },
                child: Stack(
                  fit: StackFit.expand,
                  clipBehavior: Clip.hardEdge,
                  children: [
                    Positioned.fill(
                      child: RepaintBoundary(
                        key: _capture,
                        child: Stack(
                          fit: StackFit.expand,
                          clipBehavior: Clip.none,
                          children: [
                            Positioned.fill(
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  painter: _Paper(
                                    document: d,
                                    repaint: _camera,
                                    style: _paperStyle,
                                    color: _paperColor,
                                    scheme: Theme.of(context).colorScheme,
                                  ),
                                ),
                              ),
                            ),
                            // Camera changes transform an already laid-out world. Media widgets and
                            // recorded ink are retained until the visible area leaves this bounded stage.
                            Positioned(
                              left: 0,
                              top: 0,
                              width: stage.width,
                              height: stage.height,
                              child: AnimatedBuilder(
                                animation: _camera,
                                builder: (_, child) => Transform(
                                  alignment: Alignment.topLeft,
                                  transform: Matrix4.identity()
                                    ..translate(
                                      d.camera.dx + stage.left * d.zoom,
                                      d.camera.dy + stage.top * d.zoom,
                                    )
                                    ..scale(d.zoom),
                                  child: child,
                                ),
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    Positioned.fill(
                                      child: _ConnectionSurface(
                                        hoverEnabled: _tool == StudyTool.select &&
                                            _draggingConnectionId == null,
                                        painter: _ConnectionPainter(
                                          d, stage, _scene, chrome,
                                          _editingConnectionId,
                                          _edgePanel == _EdgePanel.label,
                                          _draggingConnectionId,
                                        ),
                                      ),
                                    ),
                                    for (final c in d.cards.where(
                                      (a) =>
                                          a.onCanvas &&
                                          d.visible(a.layer) &&
                                          (a.type == 'lecture' ||
                                              (a.passageAside && _conversationKeys[a.id]?.currentState?.busy == true) ||
                                              (a.type == 'video' &&
                                                  _localVideoKeys[a.id]?.currentState?.isPlaying == true) ||
                                              a.visualBounds.overlaps(stage)),
                                    ))
                                      Positioned.fromRect(
                                        key: ValueKey('study-card/${c.id}'),
                                        rect: c.visualBounds.shift(
                                          -stage.topLeft,
                                        ),
                                        child: OverflowBox(
                                          minWidth: c.rect.width,
                                          maxWidth: c.rect.width,
                                          minHeight: c.rect.height,
                                          maxHeight: c.rect.height,
                                          child: Transform.rotate(
                                            angle: c.rotation,
                                            child: RepaintBoundary(
                                              child: RotatedBox(
                                                quarterTurns: c.quarterTurns,
                                                child: FittedBox(
                                                  fit: BoxFit.fill,
                                                  child: SizedBox(
                                                    width:
                                                        c.contentRect.width /
                                                        c.contentScale,
                                                    height:
                                                        c.contentRect.height /
                                                        c.contentScale,
                                                    child: _card(c),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    for (final o in d.pluginObjects.where(
                                      (o) => o.rect.overlaps(stage),
                                    ))
                                      _pluginObject(
                                        o,
                                        stage,
                                        _enabledPlugins.contains(o.pluginId),
                                      ),
                                    for (final preview in [false, true])
                                      Positioned.fill(
                                        child: IgnorePointer(
                                          child: ValueListenableBuilder<int>(
                                            valueListenable: preview
                                                ? _prefixRevision
                                                : _scene,
                                            builder: (_, __, ___) {
                                              final ink = _InkScene.visible(
                                                d,
                                                preview ? _prefix : d.inkIn(stage),
                                                stage,
                                                _inlinePDF,
                                                _dark,
                                              );
                                              final tail = preview
                                                  ? 0
                                                  : ink.length ~/ 64 * 64;
                                              final history = ink
                                                  .take(tail)
                                                  .toList();
                                              Rect? historyBounds;
                                              for (final (stroke, _)
                                                  in history) {
                                                historyBounds =
                                                    historyBounds
                                                        ?.expandToInclude(
                                                          stroke.bounds,
                                                        ) ??
                                                    stroke.bounds;
                                              }
                                              final area = historyBounds
                                                  ?.inflate(1)
                                                  .intersect(stage);
                                              return Stack(
                                                fit: StackFit.expand,
                                                children: [
                                                  if (area != null &&
                                                      !area.isEmpty)
                                                    Positioned.fromRect(
                                                      rect: area.shift(
                                                        -stage.topLeft,
                                                      ),
                                                      child: RepaintBoundary(
                                                        child: CustomPaint(
                                                          isComplex: true,
                                                          painter: _InkScene(
                                                            history,
                                                            area,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  RepaintBoundary(
                                                    child: CustomPaint(
                                                      painter: _InkScene(
                                                        tail == 0
                                                            ? ink
                                                            : ink.sublist(tail),
                                                        stage,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              );
                                            },
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            Positioned.fill(
                              child: IgnorePointer(
                                child: RepaintBoundary(
                                  child: CustomPaint(
                                    painter: _InkTail(
                                      document: d,
                                      points: () =>
                                          _shapePreview ??
                                          (_predicted.isEmpty
                                              ? _points
                                              : [
                                                  ..._points.skip(_prefixEnd),
                                                  ..._predicted,
                                                ]),
                                      start: () =>
                                          _predicted.isEmpty ? _prefixEnd : 0,
                                      color: () =>
                                          _dark &&
                                              !studyOnPrintedPage(
                                                d.cards
                                                    .where(
                                                      (c) => c.id == _anchor,
                                                    )
                                                    .firstOrNull
                                                    ?.type,
                                              )
                                          ? inkOnDark(
                                              _gestureColor,
                                              _tool == StudyTool.highlighter
                                                  ? 'highlighter'
                                                  : 'pen',
                                            )
                                          : _gestureColor,
                                      width: () => _gestureWidth,
                                      brush: () => _gestureBrush,
                                      darkPaper: () =>
                                          _dark &&
                                          !studyOnPrintedPage(
                                            d.cards
                                                .where((c) => c.id == _anchor)
                                                .firstOrNull
                                                ?.type,
                                          ),
                                      tool: () => _tool,
                                      repaint: Listenable.merge([
                                        _live,
                                        _scene,
                                        _camera,
                                      ]),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            key: const ValueKey('study-feedback'),
                            painter: _InteractionFeedback(
                              this,
                              Listenable.merge([_cursor, _scene, _camera]),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned.fill(child: CanvasTraceOverlay(traces: _canvasTraces, document: d, camera: _camera)),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            key: const ValueKey('study-evidence'),
                            painter: _EvidencePainter(this),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (Platform.isMacOS)
              const Positioned(
                top: 0,
                left: 80,
                right: 0,
                height: 22,
                child: DragToMoveArea(child: SizedBox.expand()),
              ),
            _assetDropTarget(),
            _dropOutline(),
            if (_draftReview.busy) const Positioned.fill(child: AbsorbPointer(child: SizedBox.expand())),
            Positioned.fill(child: _ghosts(d)),
            _HoldCue(at: _holdCue),
            _DockGroup(
              topInset: _topBarsBottom + 8,
              children: [
                _penDock(),
              ],
            ),
            if (_tool != StudyTool.pan &&
                (_tool == StudyTool.select ||
                    _tool == StudyTool.region ||
                    (_wholeCardSelected && _drawingPointer == null)))
              _rotationHandle(),
            _cardLinkPreview(d),
            if (_editingConnectionId != null && _tool == StudyTool.select)
              _connectionControls(d),
            StudyCanvasTopBar(
              width: _viewport.width,
              barKey: _topBarKey,
              toolsKey: _toolbarKey,
              navigationKey: _moduleKey,
              navigationActions: _navigationActions(),
              toolbarActions: _toolbarActions(),
              menu: _canvasMenu(),
              assistant: _assistantCapsule(),
            ),
            _agentStage(),
            if (!widget.standalone) _reviewPanel(),
            if (!_selectionToolbarDocked) _selectionToolbar(),
            _shelf(),
            if (_showZoomControls)
              Positioned(
                right: studyZoomInset,
                bottom: studyZoomInset,
                child: GlassSurface(
                  key: _zoomKey,
                  radius: Corners.full,
                  padding: const EdgeInsets.symmetric(horizontal: Space.xxs),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: l10n.studyZoomOut,
                        style: _canvasToolFeedback(context),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _zoomBy(1 / 1.2),
                        icon: const Icon(Icons.remove_rounded, size: 18),
                      ),
                      ValueListenableBuilder<int>(
                        valueListenable: _camera,
                        builder: (_, value, child) => SizedBox(
                          width: 44,
                          child: Text(
                            '${(d.zoom * 100).round()}%',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.studyZoomIn,
                        style: _canvasToolFeedback(context),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _zoomBy(1.2),
                        icon: const Icon(Icons.add_rounded, size: 18),
                      ),
                      IconButton(
                        tooltip: l10n.studyFit,
                        style: _canvasToolFeedback(context),
                        visualDensity: VisualDensity.compact,
                        onPressed: _fit,
                        icon: const Icon(Icons.fit_screen_outlined, size: 18),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _setCardCollapsed(StudyCard card, bool collapsed) {
    if (collapsed) card.expandedH = card.rect.height;
    final minHeight = card.type == 'conversation' ? 160.0 : 240.0;
    card
      ..collapsed = collapsed
      ..rect = Rect.fromLTWH(
        card.rect.left,
        card.rect.top,
        card.rect.width,
        collapsed ? 60 : math.max(minHeight, card.expandedH),
      );
  }

  Widget _card(StudyCard c) {
    final d = document!,
        selected = !_snapshotting && _selection.contains(c.id),
        chrome = StudyChrome.of(context),
        cs = Theme.of(context).colorScheme;
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(Corners.lg),
      side: BorderSide(
        color: selected
            ? chrome.accent
            : cs.onSurface.withValues(alpha: _dark ? .12 : .08),
        width: selected ? 2 : 1,
      ),
    );
    Widget action(String tooltip, IconData icon, VoidCallback? onPressed) =>
        IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          iconSize: 16,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 32, height: 32),
          padding: EdgeInsets.zero,
          color: cs.onSurfaceVariant,
          icon: Icon(icon),
        );
    final pdfColumn = c.type == 'pdfdoc' && c.pdfColumn.isNotEmpty;
    final compactHeader = c.rect.width < 240;
    // Rare actions live in one menu so the header never runs out of room.
    final more = <(String, IconData, VoidCallback?)>[
      if (compactHeader && c.type != 'conversation')
        (c.passageNote ? l10n.studyThreadNew : l10n.studyCardAsk, Icons.add_comment_outlined,
            () => _chooseConversation(c, newConversation: c.passageNote)),
      if (compactHeader && c.type == 'lecture')
        (l10n.studyShelfFromVideo, Icons.subtitles_outlined, () => _toggleShelf(_ShelfTab.transcript)),
      if (d.editable(c.layer)) (l10n.commonRename, Icons.drive_file_rename_outline, () => _renameCard(c)),
      (l10n.cardMemory,Icons.psychology_outlined,()=>_cardMemory(c)),
      if(c.origin case final origin?) (l10n.canvasOrigin,Icons.call_split,()=>openCardLocation(context,widget.api,origin['canvas_id'],origin['card_id'])),
      if (!c.generated)
        for (final source in c.sources.skip(c.passageLinked ? 1 : 0))
          (
            l10n.studySelectionSource(
              source.page > 0 ? '${source.kind} · ${source.page}' : source.kind,
            ),
            Icons.link,
            () => _focusSource(source),
          ),
      if (!pdfColumn && c.quarterTurns == 0)
        (
          c.collapsed ? l10n.studyCardExpand : l10n.studyCardCollapse,
          c.collapsed ? Icons.unfold_more_rounded : Icons.unfold_less_rounded,
          () {
            setState(() => _setCardCollapsed(c, !c.collapsed));
            _scheduleViewport();
            _scene.value++;
          },
        ),
      if (c.pdfColumn.isNotEmpty)
        (
          l10n.studyCardFoldColumn,
          Icons.vertical_align_center_rounded,
          _importing ? null : () => _collapsePDFColumn(c.pdfColumn),
        ),
      if (c.generated)
        (
          l10n.studyCardEditKnowledge,
          Icons.edit_outlined,
          () => _editKnowledge(c),
        ),
      if (c.type == 'text' && !c.passageNote)
        (
          c.markdownReader ? l10n.studyEditMarkdown : l10n.studyEditText,
          Icons.edit_outlined,
          () => _text(c),
        ),
      if (d.canRemoveCard(c))
        (
          l10n.studyCardDelete,
          Icons.delete_outline_rounded,
          () => _removeCards({c.id}),
        ),
    ];
    return IgnorePointer(
      ignoring: !d.editable(c.layer),
      child: Container(
        decoration: ShapeDecoration(
          color: chrome.paper,
          shape: shape,
          // Dark cards separate by a tonal step; a shadow would only muddy.
          shadows: _dark
              ? null
              : [
                  BoxShadow(
                    color: chrome.shadow.withValues(
                      alpha: selected ? .045 : .08,
                    ),
                    blurRadius: selected ? 8 : 14,
                    offset: const Offset(0, 3),
                  ),
                ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            SizedBox(
              height: 36,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: (c.type == 'lecture' || c.type == 'video')
                      ? chrome.accentSoft
                      : Colors.transparent,
                  border: Border(
                    bottom: BorderSide(
                      color: cs.onSurface.withValues(alpha: .08),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: Space.md),
                    if (!compactHeader && c.type != 'text') ...[
                      Icon(
                        switch (c.type) {
                          'lecture' || 'video' => Icons.smart_display_outlined,
                          'conversation' => Icons.forum_outlined,
                          'image' => Icons.image_outlined,
                          'note' ||
                          'explanation' ||
                          'knowledge' => Icons.lightbulb_outline_rounded,
                          'practice' => Icons.quiz_outlined,
                          _ => Icons.description_outlined,
                        },
                        size: 16,
                        color: c.type == 'conversation'
                            ? cs.primary
                            : cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: Space.sm),
                    ],
                    Expanded(
                      child: Tooltip(
                        message: _cardHeader(c),
                        ignorePointer: true,
                        waitDuration: const Duration(milliseconds: 600),
                        child: Text(
                          _cardHeader(c),
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(color: chrome.ink),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    Row(
                      key: _cardHeaderActions.putIfAbsent(
                        c.id,
                        () => GlobalKey(),
                      ),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!compactHeader && c.type == 'lecture')
                          KeyedSubtree(
                            key: const ValueKey('study-video-shelf'),
                            child: action(l10n.studyShelfFromVideo, Icons.subtitles_outlined, () => _toggleShelf(_ShelfTab.transcript)),
                          ),
                        if (_canOpenMaterial(c))
                          action(l10n.studyOpenMaterial, Icons.open_in_full_rounded, () => _openMaterialReader(c)),
                        if (_inlinePDF && c.type == 'pdfdoc')
                          PopupMenuButton<String>(
                            tooltip: l10n.pdfCardView,
                            style: _canvasToolFeedback(context),
                            iconSize: 17,
                            icon: const Icon(Icons.view_carousel_outlined),
                            enabled: !_importing,
                            onSelected: (view) => _setPDFView(c, view),
                            itemBuilder: (_) => [
                              for (final entry in {
                                'scroll': l10n.pdfCardScroll,
                                'paged': l10n.pdfCardPaged,
                                'column': l10n.pdfCardColumns,
                              }.entries)
                                CheckedPopupMenuItem(
                                  value: entry.key,
                                  checked:
                                      entry.key ==
                                      (pdfColumn
                                          ? 'column'
                                          : c.pdfPaged
                                          ? 'paged'
                                          : 'scroll'),
                                  child: Text(entry.value),
                                ),
                            ],
                          ),
                        if (!_inlinePDF &&
                            c.type == 'pdfdoc' &&
                            (c.pdfColumn.isEmpty ||
                                d.pdfPages(c.id).length < c.pageCount))
                          action(
                            c.pdfColumn.isEmpty ? '在画布展开为一列' : '继续展开整列',
                            Icons.view_agenda_outlined,
                            _importing ? null : () => _expandPDFColumn(c),
                          ),
                        if (c.passageLinked && c.sources.isNotEmpty)
                          action(
                            l10n.studyBackToPassage,
                            Icons.reply_rounded,
                            () => _focusSource(c.sources.first),
                          ),
                        if (c.passageNote)
                          action(
                            _editingPassage == c.id
                                ? l10n.commonSave
                                : l10n.studyEditAnnotation,
                            _editingPassage == c.id
                                ? Icons.check
                                : Icons.edit_outlined,
                            () => _update(() {
                              _editingPassage = _editingPassage == c.id
                                  ? null
                                  : c.id;
                              _passageEditCheckpoint = null;
                            }),
                          ),
                        if (!compactHeader && c.type != 'conversation')
                          Draggable<String>(
                            data: c.id,
                            feedback: Material(
                              type: MaterialType.transparency,
                              child: GlassSurface(
                                depth: GlassDepth.float,
                                radius: Corners.full,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: Space.md,
                                  vertical: Space.sm,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.add_comment_outlined,
                                      size: 16,
                                      color: cs.primary,
                                    ),
                                    const SizedBox(width: Space.sm),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 220,
                                      ),
                                      child: Text(
                                        _cardHeader(c),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            child: action(
                              c.passageNote
                                  ? l10n.studyThreadNew
                                  : l10n.studyCardAsk,
                              Icons.add_comment_outlined,
                              () => _chooseConversation(
                                c,
                                newConversation: c.passageNote,
                              ),
                            ),
                          ),
                        if (more.isNotEmpty)
                          MenuAnchor(
                            menuChildren: [
                              for (final (label, icon, run) in more)
                                MenuItemButton(
                                  leadingIcon: Icon(icon, size: 18),
                                  onPressed: run,
                                  child: Text(label),
                                ),
                            ],
                            builder: (context, menu, _) => action(
                              l10n.studyCardMore,
                              Icons.more_horiz_rounded,
                              () => menu.isOpen ? menu.close() : menu.open(),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(width: Space.sm),
                  ],
                ),
              ),
            ),
            Expanded(
              child: OverflowBox(
                minHeight: c.collapsed ? math.max(480, c.expandedH) - 56 : null,
                maxHeight: c.collapsed ? math.max(480, c.expandedH) - 56 : null,
                child: Offstage(
                  offstage: c.collapsed,
                  child: IgnorePointer(
                    ignoring:
                        _tool == StudyTool.region ||
                        (_tool == StudyTool.pan && c.readingSurface),
                    child: _readerOwnsBody(c) ? const SizedBox.shrink() : switch (c.type) {
                      'widget' => StudyLiveCard(card:c,canvas:widget.host.id,locate:_focusSource,stateChanged:(patch){
                        final live=c.widget;if(live==null)return;
                        final state=Map<String,dynamic>.from(live['state'] as Map);
                        final next={...state,...patch,'view_id':state['view_id']};
                        if(jsonEncode(next).length>16000)return;
                        document!.checkpoint();live['state']=next;document!.changed();
                      }),
                      'pdfdoc' when _inlinePDF && !c.collapsed => _CanvasPdf(
                        key: _pdfBodies.putIfAbsent(
                          c.id,
                          () => GlobalKey<_CanvasPdfState>(),
                        ),
                        owner: this,
                        card: c,
                      ),
                      'pdfdoc' when _inlinePDF => const SizedBox.shrink(),
                      'pdfdoc' => _PDFBody(owner: this, card: c),
                      'conversation' when c.passageAside => _ConversationBody(
                        key: _conversationKeys.putIfAbsent(c.id, () => GlobalKey<_ConversationBodyState>()),
                        owner: this, thread: _CanvasThread.fromCard(c), active: false,
                        initial: _initialConversations[c.id],
                      ),
                      'text' when c.passageNote && _editingPassage == c.id => _passageEditor(c),
                      'lecture' => _snapshotVideo(c, _videoInput(widget.video)),
                      'pdf' when _pdfPageCard(c) => _CanvasPdf(
                        key: _pdfBodies.putIfAbsent(
                          c.id,
                          () => GlobalKey<_CanvasPdfState>(),
                        ),
                        owner: this,
                        card: c,
                        root: document!.cards.firstWhere(
                          (p) => p.id == c.pdfColumn,
                        ),
                      ),
                      'image' || 'pdf' => Image(
                        image: ResizeImage(
                          NetworkImage(widget.api.fileUrl(c.path)),
                          width: 1500,
                          height: 1500,
                          policy: ResizeImagePolicy.fit,
                        ),
                        fit: BoxFit.contain,
                        errorBuilder: (_, error, stack) =>
                            Center(child: Text(l10n.studyImageFailed)),
                      ),
                      'video' => _recordingSurface(d, c),
                      'text' when c.readerCard => SingleChildScrollView(
                        key: PageStorageKey('study-reader/${c.id}'),
                        primary: false,
                        physics: _pdfPinching
                            ? const NeverScrollableScrollPhysics()
                            : null,
                        padding: const EdgeInsets.all(18),
                        child: _markdownPassage(c, c.text),
                      ),
                      'note' ||
                      'explanation' ||
                      'knowledge' ||
                      'practice' => KeyedSubtree(
                        key: ValueKey('${c.id}:$_cardTextEpoch'),
                        child: _KnowledgeBody(
                          card: c,
                          markdown: c.handout
                              ? (index, body) =>
                                    _markdownPassage(c, body, block: index)
                              : null,
                          onSource: _focusSource,
                          editable: d.editable(c.layer),
                          onBeginAnswer: d.checkpoint,
                          onExercise: c.handout
                              ? (index, review) =>
                                    _askAboutHandout(c, index, review: review)
                              : null,
                          onAnswer: (i, value) {
                            if (d.editable(c.layer)) {
                              c.responses['$i'] = value;
                              d.changed();
                            }
                          },
                        ),
                      ),
                      _ => SingleChildScrollView(
                        key: ValueKey('${c.id}:$_cardTextEpoch'),
                        padding: const EdgeInsets.all(20),
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: SelectableText(
                            c.text,
                            onSelectionChanged: (selection, cause) {
                              if (!selection.isCollapsed) {
                                _selection
                                  ..clear()
                                  ..add(c.id);
                                _detail.clear();
                                _detail
                                  ..objectId = c.id
                                  ..start = selection.start
                                  ..end = selection.end;
                              }
                            },
                            style: TextStyle(
                              fontSize: 16,
                              height: 1.65,
                              color: chrome.paperInk,
                            ),
                          ),
                        ),
                      ),
                    },
                  ),
                ),
              ),
            ),
            SizedBox(
              height: 16,
              child: Align(
                alignment: Alignment.bottomRight,
                child: c.quarterTurns != 0
                    ? null
                    : Icon(
                        Icons.south_east,
                        size: 12,
                        color: selected ? chrome.accent : chrome.inkFaint,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The paper colour as shown: in dark mode each paper keeps a trace of its
/// hue over the scheme's low container surface.
Color studyPaperTone(int color, ColorScheme cs) =>
    cs.brightness == Brightness.dark
    ? Color.alphaBlend(
        Color(color).withValues(alpha: color == 0xffffffff ? 0 : .06),
        cs.surfaceContainerLow,
      )
    : Color(color);

class _Paper extends CustomPainter {
  _Paper({
    this.document,
    Listenable? repaint,
    this.style = 'ruled',
    this.color = 0xffffffff,
    this.scheme,
  }) : super(repaint: repaint);
  final String style;
  final int color;
  final StudyDocument? document;

  /// Tones the paper for dark mode; null paints [color] as stored.
  final ColorScheme? scheme;
  @override
  void paint(Canvas c, Size s) {
    final tone = scheme == null ? Color(color) : studyPaperTone(color, scheme!);
    c.drawRect(Offset.zero & s, Paint()..color = tone);
    if (style == 'blank') return;
    var spacing = document == null ? 14.0 : 36 * document!.zoom;
    while (document != null && spacing < 22) {
      spacing *= 2;
    }
    final camera = document?.camera ?? Offset.zero;
    final line = Paint()
      ..color = tone.computeLuminance() > .5
          ? const Color(0x1826354a)
          : const Color(0x1fffffff)
      ..strokeWidth = .7;
    for (var y = camera.dy % spacing; y < s.height; y += spacing) {
      if (style == 'ruled' || style == 'grid') {
        c.drawLine(Offset(0, y), Offset(s.width, y), line);
      } else {
        for (var x = camera.dx % spacing; x < s.width; x += spacing) {
          c.drawCircle(Offset(x, y), .8, line);
        }
      }
    }
    if (style == 'grid') {
      for (var x = camera.dx % spacing; x < s.width; x += spacing) {
        c.drawLine(Offset(x, 0), Offset(x, s.height), line);
      }
    }
  }

  @override
  bool shouldRepaint(_Paper old) => true;
}

class _InkScene extends CustomPainter {
  _InkScene(this.ink, this.stage);
  final List<(StudyStroke, bool)> ink;
  final Rect stage;

  // Capture both stroke identity and paper color: card visibility and the
  // document can change in place between paints, including after undo.
  static List<(StudyStroke, bool)> visible(
    StudyDocument d,
    Iterable<StudyStroke> strokes,
    Rect viewport,
    bool inlinePDF,
    bool dark,
  ) {
    if (strokes is List<StudyStroke> && strokes.isEmpty) return const [];
    final cards = {for (final card in d.cards) card.id: card};
    final layers = {
      for (final l in d.layers)
        if (l.visible) l.id,
    };
    final printed = dark
        ? {
            for (final card in d.cards)
              if (studyOnPrintedPage(card.type)) card.id,
          }
        : const <String>{};
    final inCard = inlinePDF
        ? {
            for (final card in d.cards)
              if ((card.type == 'pdfdoc' && !card.collapsed) ||
                  (card.type == 'pdf' &&
                      card.pdfColumn.isNotEmpty &&
                      cards[card.pdfColumn]?.type == 'pdfdoc'))
                card.id,
          }
        : const <String>{};
    final visible = <(StudyStroke, bool)>[];
    for (final stroke in strokes) {
      if (!stroke.bounds.overlaps(viewport) ||
          !layers.contains(stroke.layer) ||
          inCard.contains(stroke.anchor))
        continue;
      final card = cards[stroke.anchor];
      if (card != null &&
          (card.collapsed || (stroke.page != 0 && stroke.page != card.page)))
        continue;
      visible.add((stroke, dark && !printed.contains(stroke.anchor)));
    }
    return visible;
  }

  @override
  void paint(Canvas c, Size s) {
    c.save();
    c.translate(-stage.left, -stage.top);
    for (final (stroke, dark) in ink) {
      stroke.paint(c, dark: dark);
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_InkScene old) =>
      old.stage != stage || !listEquals(ink, old.ink);
  @override
  bool shouldRebuildSemantics(_InkScene old) => false;
}

class _InkTail extends CustomPainter {
  _InkTail({
    required this.document,
    required this.points,
    required this.start,
    required this.color,
    required this.width,
    required this.tool,
    required this.brush,
    required this.darkPaper,
    required Listenable repaint,
  }) : super(repaint: repaint);
  final StudyDocument document;
  final List<InkPoint> Function() points;
  final int Function() start, color;
  final double Function() width;
  final StudyTool Function() tool;
  final StudyBrush Function() brush;
  final bool Function() darkPaper;
  @override
  void paint(Canvas c, Size s) {
    final p = points();
    if (p.isEmpty) return;
    c.save();
    c.translate(document.camera.dx, document.camera.dy);
    c.scale(document.zoom);
    paintInk(
      c,
      p.sublist(start()),
      color(),
      width(),
      tool() == StudyTool.highlighter ? 'highlighter' : 'pen',
      brush: brush(),
      darkPaper: darkPaper(),
    );
    c.restore();
  }

  @override
  bool shouldRepaint(_InkTail old) => true;
  @override
  bool shouldRebuildSemantics(_InkTail old) => false;
}
