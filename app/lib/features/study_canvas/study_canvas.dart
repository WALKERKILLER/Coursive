import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:gpt_markdown/gpt_markdown.dart' show GptMarkdownTheme, TableOverflow, TableStyle;
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/open_path.dart' show revealPath, openStudyOriginal;
import 'package:window_manager/window_manager.dart';

import '../../core/api.dart';
import '../../core/android_bridge.dart';
import '../../core/clipboard_files.dart';
import '../../core/ink_curve.dart';
import '../../core/format.dart';
import '../../core/models.dart' hide Source;
import '../../core/plugins.dart';
import '../../core/ui_slots.dart';
import '../../theme/glass.dart';
import '../../theme/tokens.dart';
import '../../core/study_reference.dart';
import '../../widgets/coursive_markdown.dart';
import '../../widgets/md_reader.dart' show MdReaderController;
import '../../widgets/pickers.dart';
import '../../widgets/reading_selection_menu.dart';
import '../../l10n/l10n.dart';
import '../player/lecture_player.dart';
import '../player/recording_page_builder.dart';
import '../player/player_view.dart';
import '../player/playback_focus.dart';
import '../../theme/prefs.dart';
import '../../core/reference_navigation.dart';
import '../library/note_reader.dart' show NotePage;
import '../plugins/canvas_fallback.dart';
import '../plugins/plugin_actions.dart' show PluginViewPatch;
import '../plugins/plugin_contributions.dart' show PluginViewPatchScope;
import '../player/pdf_dock.dart';
import '../settings/models_page.dart' show AssistantModelButton;
import '../assistant/assistant_controller.dart';

import 'package:path/path.dart' as filePath;

import '../player/video_card_hold.dart';
import '../practice/quiz_models.dart';
import '../library/canvas_folder_browser.dart';
import 'study_document.dart';
import 'study_recovery_draft.dart';
import 'study_query.dart';
import 'study_visual.dart';
import 'study_attachment.dart';
import 'study_pdf_column.dart';
import 'study_shape.dart';
import 'outline_document.dart';
import 'outline_pdf.dart';
import 'reading_glow.dart';
import 'study_selection_geometry.dart';
import 'study_transform.dart';
import 'study_input_router.dart';

import 'package:val_latex_flutter/val_latex_flutter.dart' hide Segment;

part 'study_assistant.dart';
part 'study_import.dart';
part 'study_clip_transcript.dart';
part 'study_audio.dart';
part 'study_export.dart';
part 'study_desk.dart';
part 'study_agent_ui.dart';
part 'study_connection_tools.dart';
part 'study_snapshot_capture.dart';
part 'study_source_navigation.dart';
part 'study_agent_stage.dart';
part 'study_shelf_ui.dart';
part 'study_brush_ui.dart';
part 'study_interaction.dart';
part 'study_markdown_reader.dart';
part 'study_material_reader.dart';
part 'study_lesson.dart';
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
part 'study_card_fork.dart';
part 'study_card_memory.dart';
part 'study_viewport.dart';
part 'study_transforms.dart';
part 'study_evidence.dart';
part 'study_outline_review.dart';
part 'study_outline_export.dart';
part 'study_plugin_ui.dart';

enum StudyTool { pan, select, pen, highlighter, eraser, region }

enum _RecoveryBaseRead { reopenedDraft, rejectedSave }

const double _cardHeaderHeight = 36;
const double _asideCollapsedHeight = 40;
const double _passageActionWidth = 40;
const double _asideOpeningHeight = 160;
const double _asideMinHeight = 120;
const double _asideMaxHeight = 440;

class StudyCanvas extends StatefulWidget {
  const StudyCanvas({
    super.key,
    required this.api,
    required LecturePlayer ctl,
    required this.video,
    required this.panel,
    required this.onClassic,
    this.buildLectureReader,
    this.pdfLibraryRoot,
    this.openCanvasPDF = DockPDF.open,
    this.readClipboardFiles = readMacClipboardFiles,
    this.readClipboardImage = _readClipboardImage,
    required this.onAsk,
    required this.onBack,
    this.fullscreen = false,
    this.startLesson = false,
    this.initialCardId,
    this.onInitialCardShown,
    this.onNewCanvas,
    this.seedLessonMaterials = false,
  }) : _player = ctl,
       notebookId = null,
       title = null,
       initialFiles = const [];

  const StudyCanvas.notebook({
    super.key,
    required this.api,
    required String id,
    required String name,
    this.initialCardId,
    this.initialFiles = const [],
    this.pdfLibraryRoot,
    this.openCanvasPDF = DockPDF.open,
    this.readClipboardFiles = readMacClipboardFiles,
    this.readClipboardImage = _readClipboardImage,
    required this.onBack,
  }) : notebookId = id,
       title = name,
       _player = null,
       video = const SizedBox.shrink(),
       panel = const SizedBox.shrink(),
       onAsk = null,
       onClassic = null,
       buildLectureReader = null,
       fullscreen = false,
       startLesson = false,
       onInitialCardShown = null,
       onNewCanvas = null,
       seedLessonMaterials = false;
  final String? notebookId, title;
  bool get standalone => notebookId != null;
  String get workspaceId => notebookId ?? ctl.lectureId;
  String get apiWorkspace => standalone ? 'notebook:$notebookId' : ctl.lectureId;
  Map<String,String> get agentWorkspace => standalone ? {'notebook_id':notebookId!} : {'lecture_id':ctl.lectureId};
  int get playheadMs => _player?.position.value.inMilliseconds ?? 0;
  String get draftKey => standalone
      ? 'notebook-draft-$notebookId'
      : 'study-draft-${ctl.lectureId}';
  Future<dynamic> load() => standalone
      ? api.get('/api/notebooks/$notebookId/canvas')
      : api.studyCanvas(ctl.lectureId);
  Future<dynamic> save(Map<String, dynamic> document) => standalone
      ? api.put('/api/notebooks/$notebookId/canvas', document)
      : api.saveStudyCanvas(ctl.lectureId, document);
  final Api api;
  final LecturePlayer? _player;
  LecturePlayer get ctl => _player!;
  final Widget video, panel;
  final Widget Function(VoidCallback close)? buildLectureReader;
  final VoidCallback? onClassic, onNewCanvas;
  final bool seedLessonMaterials;
  final String? pdfLibraryRoot;
  final Future<List<String>> Function() readClipboardFiles;
  final Future<Uint8List?> Function() readClipboardImage;
  final Future<DockPDF> Function(String, String) openCanvasPDF;
  final VoidCallback onBack;
  final ValueChanged<String>? onAsk;
  final bool fullscreen, startLesson;
  final String? initialCardId;

  /// Files dropped on the home screen to start this canvas with.
  final List<XFile> initialFiles;
  final VoidCallback? onInitialCardShown;
  @override
  State<StudyCanvas> createState() => StudyCanvasState();
}

class StudyCanvasState extends State<StudyCanvas>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  Future<void> openLesson() => _openLesson();
  List<Map> _deskDrafts = [];
  // Cards a desk assistant is reading, with who reads them.
  final _deskReading = <String, String>{};
  final _deskReadTimers = <String, Timer>{};
  String? _deskRun, _deskPreview;
  String? _deskRetry;
  Timer? _deskPoll;
  bool _deskBusy = false, _deskChecking = false;
  int _deskListGeneration = 0;
  StudyCard? _focusedMaterial;
  String? _readerAsideId, _positionedReaderAside;
  bool? _readerWideLayout;
  bool _readerFollowingPassage = false;
  final _focusedMarkdown = MdReaderController();
  final _readerEvidence = ValueNotifier<Map?>(null);
  bool get readingDocument => _focusedMaterial != null && _focusedMaterial?.type != 'lecture';
  StudyCard? _returnToMaterial;
  final _documentReaders = <String, GlobalKey>{};
  final _materialReaders = <String, GlobalKey>{};
  var _seedingMaterials = false;
  int? _initialMaterialsEdit;

  /// Theme-derived chrome colours for the whole workspace.
  StudyChrome get chrome => StudyChrome.of(context);

  /// Dark paper: ink and paper are toned for the dark scheme.
  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  StudyDocument? document;
  StudyDocument? _markdownMarksDocument;
  int _markdownMarksEdit = -1;
  Map<String, Map<int, List<_MarkdownMark>>> _markdownMarks = {};
  Object? _loadError, _saveError;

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
  List<StudyPenPreset> _presets = StudyPenPreset.defaults();
  String _eraserMode = 'partial', _paperStyle = 'ruled';
  int _paperColor = 0xffffffff;
  StudyDockPlacement _penPlacement = const StudyDockPlacement(
    StudyDockEdge.bottom,
  );
  StudyDockPlacement _aiPlacement = const StudyDockPlacement(
    StudyDockEdge.right,
    .34,
  );
  StudyCard? _textCard;
  final _textInput = TextEditingController();
  final _textFocus = FocusNode();
  String _textBase = '';
  int _textOpenRequest = 0;
  bool _newText = false, _textSaving = false;
  String? _editingPassage, _passageEditCheckpoint;
  bool _dockSmall = false;
  final _penItemKeys = <int, GlobalKey>{};
  final _eraserKey = GlobalKey();
  final _eraserLasso = <Offset>[], _lasso = <Offset>[];
  int? _cameraFrame;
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
  double _stageZoom = 0;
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
  bool _keyboardFramePending = false;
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
  final _conversationKeys = <String, GlobalKey<_ConversationBodyState>>{};
  final _initialConversations = <String, Map>{};
  String? _activeConversation;

  /// Conversations mounted this session; a hidden one keeps its run going.
  final _liveThreads = <String>{};

  /// Last known turn count and question per conversation, for thread nodes.
  final _threadSummary = <String, Map>{};
  final _threadTick = ValueNotifier(0);
  final _stageKeys = <GlobalKey>{};
  bool get _inlinePDF =>
      widget.pdfLibraryRoot != null &&
      (Platform.isMacOS ||
          Platform.isWindows ||
          Platform.isAndroid ||
          widget.openCanvasPDF != DockPDF.open);
  final _pdfBodies = <String, GlobalKey<_CanvasPdfState>>{};
  final _pdfFiles = <String, Future<DockPDF>>{};
  bool _pdfPageCard(StudyCard c) =>
      _inlinePDF &&
      c.type == 'pdf' &&
      c.pdfColumn.isNotEmpty &&
      document!.cards.any((p) => p.id == c.pdfColumn && p.type == 'pdfdoc');
  Future<DockPDF> _openPaper(StudyCard root) {
    final base = filePath.normalize(widget.pdfLibraryRoot!);
    final source = filePath.normalize(filePath.join(base, root.source));
    final scope = widget.standalone
        ? 'notebooks/${widget.notebookId}'
        : widget.ctl.lecture!.dir;
    final folder = filePath.normalize(filePath.join(base, scope, 'courseware'));
    if (!filePath.isWithin(base, source) || !filePath.isWithin(base, folder))
      throw StateError(l10n.pdfDockChanged);
    final title = filePath.basenameWithoutExtension(root.title);
    final output = filePath.join(folder, title + l10n.pdfDockSuffix + '.pdf');
    return _pdfFiles.putIfAbsent(source + '\n' + output, () async {
      await Directory(folder).create(recursive: true);
      try {
        return await widget.openCanvasPDF(source, output);
      } catch (_) {
        _pdfFiles.remove(source + '\n' + output);
        rethrow;
      }
    });
  }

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
  AudioRecorder? _microphone;
  String? _recordingCard;
  bool _recordingTransition = false;
  DateTime? _recordingStarted;
  final _importProgress = <String, ValueNotifier<double?>>{};
  Timer? _saveTimer;
  Timer? _cullTimer;
  Timer? _viewportTimer;
  Timer? _syncCheck;
  StreamSubscription? _syncSubscription;
  bool _remotePending = false, _refreshing = false;
  Map? _remoteDocument;
  bool _adoptingRemote = false, _keepingLocal = false;
  _RecoveryBaseRead? _recoveryBaseRead;
  late final _recoveryDraft = StudyRecoveryDraft(widget.draftKey);
  Future<bool>? _saving;
  int _savedEdit = 0;
  final _scene = ValueNotifier(0), _live = ValueNotifier(0);
  final _selection = <String>{};
  final _detail = StudySelection();
  final _capture = GlobalKey();
  final _dockKey = GlobalKey(), _zoomKey = GlobalKey();
  bool _multipleLocalVideos = false;
  String? _activeLocalVideo, _previewVideoId;
  final _localVideoKeys = <String, GlobalKey<_LocalVideoState>>{};
  final _recordings = <(String, String), Future<({int duration, int position})?>>{};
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
  final _pinching = ValueNotifier(false);
  bool get _pdfPinching => _pinching.value;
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
  Map<String,dynamic> _lessonState = {};
  bool _lessonBusy = false, _lessonStarted = false;
  Future<void> _lessonWrites = Future.value();
  Size _viewport = const Size(1000, 700);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!Platform.isIOS) {
      FocusManager.instance.addEarlyKeyEventHandler(_onFilePaste);
    }
    if (widget.standalone) _tool = StudyTool.pen;
    _load();
    unawaited(_restoreDesk());
    _syncCheck = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_touchExternalDesk());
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
      final data = e['data'] as Map?;
      if (data?['kind'] == _deskKind && data?['id'] == widget.workspaceId) {
        if (e['type'] == 'desk_changed') unawaited(_deskChanged(data!));
        if (e['type'] == 'desk_reading') _deskRead(data!);
        if (e['type'] == 'desk_locate' && data?['anchor'] is Map && !_editingCanvas) {
          unawaited(_focusSource(StudyAnchor.fromJson(data!['anchor'] as Map)));
        }
      }
      if (e['type'] == 'notes_changed' && !widget.standalone) {
        if (data?['card_id'] != null && data?['lecture_id'] == widget.ctl.lectureId) {
          unawaited(_refreshFromSync());
        }
        final d = document;
        if (data?['id'] is String && d != null) {
          unawaited(_refreshLinkedNotes(d, noteId: data!['id'] as String));
        }
      }
      if (e['type'] == 'sync_done' &&
          (data?['downloaded'] as num? ?? 0) > 0) {
        unawaited(_refreshFromSync(refreshNotes: true));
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
  void didChangeMetrics() => _revealKeyboardComposer();

  void _revealKeyboardComposer() {
    if (!mounted || document == null || _keyboardFramePending) return;
    final view = View.of(context);
    if (view.viewInsets.bottom == 0 && document!.keyboardLift == 0) return;
    _keyboardFramePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _keyboardFramePending = false;
      if (!mounted || document == null) return;
      final doc = document!;
      final stage = FocusManager.instance.primaryFocus?.context
          ?.findAncestorStateOfType<_StageViewState>();
      final inset = view.viewInsets.bottom;
      var lift = 0.0;
      if (inset > 0 && stage?.owner == this && stage?.widget.thread?.canvasAside == true &&
          _focusedMaterial == null && !widget.fullscreen) {
        Rect? bounds(GlobalKey key) {
          final box = key.currentContext?.findRenderObject();
          return box is RenderBox && box.attached && box.hasSize
              ? MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size)
              : null;
        }
        final input = bounds(stage!._composer);
        final surface = bounds(_inputSurface);
        if (input != null && surface != null) {
          var bottom = math.min(surface.bottom, (view.physicalSize.height - inset) / view.devicePixelRatio);
          final dock = bounds(_dockKey);
          if (_penPlacement.edge == StudyDockEdge.bottom && dock != null &&
              dock.left < input.right && input.left < dock.right) {
            bottom = math.min(bottom, dock.top);
          }
          lift = math.max(0.0, doc.keyboardLift + input.bottom + Space.sm - bottom);
        }
      }
      if ((lift - doc.keyboardLift).abs() < .5) return;
      doc.keyboardLift = lift;
      setState(() => _camera.value++);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_hasUnsavedEdits && !_remotePending && _saving == null) {
        _saveWhenIdle();
      } else {
        unawaited(_refreshFromSync());
      }
    }
    if (state == AppLifecycleState.paused && _recordingCard != null) unawaited(_finishRecording());
    if (state != AppLifecycleState.resumed) {
      _focusedMarkdown.saveVisiblePosition();
      _finishTransform(cancel: true);
      _cancelCardHold();
      _cancelShapeHold();
      _clearPrediction();
    } else {
      unawaited(_configureStylus());
    }
    if ((state == AppLifecycleState.inactive ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused) &&
        _hasUnsavedEdits) {
      unawaited(_checkpointRecoveryDraft(document!));
    }
  }

  /// Whether everything shown is saved on the daemon, with nothing kept only
  /// in a local recovery draft.
  bool get settled =>
      document != null && _loadError == null && !_hasUnsavedEdits && !_remotePending;

  bool get _hasUnsavedEdits => document != null &&
      document!.edit != _savedEdit &&
      document!.edit != _initialMaterialsEdit;

  bool get _editingCanvas =>
      _textCard != null ||
      _transformSession != null ||
      _lessonBusy ||
      _importing ||
      _selectionBusy ||
      (document != null && document!.edit != _savedEdit) ||
      _saving != null ||
      _drawingPointer != null ||
      _erasing ||
      _dragCard != null ||
      _rotatePivot != null ||
      _pdfPinching;

  bool get _wholeCardSelected =>
      _selection.isNotEmpty && _detail.objectId == null;

  late final String _externalView = List.generate(
    16, (_) => _viewRandom.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  final _viewRandom = math.Random.secure();
  bool _externalAttached = false, _externalRefreshing = false;

  Future<void> _touchExternalDesk() async {
    if (!(Platform.isMacOS || Platform.isWindows || Platform.isLinux) ||
        !mounted || _externalRefreshing || document == null) return;
    final visible = ModalRoute.of(context)?.isCurrent != false;
    if (!visible && !_externalAttached) return;
    final path = '$_deskPath/focus/$_externalView', api = widget.api;
    _externalRefreshing = true;
    try {
      final action = visible ? (_externalAttached ? 'renew' : 'open') : 'close';
      await api.post('$path/$action');
      _externalAttached = visible;
      if (!mounted && visible) await api.post('$path/close');
    } catch (_) {
      _externalAttached = false;
    } finally {
      _externalRefreshing = false;
    }
  }

  bool _visitRecorded = false;
  bool _initialFilesImported = false;

  Future<void> _recordVisit() async {
    if (_visitRecorded) return;
    _visitRecorded = true;
    final kind = widget.standalone ? 'notebook' : 'lecture';
    final id = widget.notebookId ?? widget.ctl.lectureId;
    try {
      await widget.api.post('/api/recent/canvases/$kind/${Uri.encodeComponent(id)}');
    } catch (_) {
      _visitRecorded = false;
    }
  }

  Future<void> _load({
    Map? synced,
    int? replacingSeed,
    bool adoptingRemote = false,
  }) async {
    try {
      final rawDraft = !adoptingRemote && synced == null && document == null
          ? await _recoveryDraft.read()
          : null;
      final view = synced == null && document == null && widget.initialCardId == null
          ? await _savedViewport()
          : null;
      if (!mounted) return;
      final data = rawDraft == null
          ? (synced ?? await widget.load()) as Map
          : jsonDecode(rawDraft) as Map;
      if (!mounted) return;
      if (synced == null) unawaited(_recordVisit());
      if (replacingSeed != null) {
        if (document?.edit != replacingSeed || _pointers.isNotEmpty || _textCard != null) return;
      } else if (synced != null && _editingCanvas) {
        return;
      }
      final d = StudyDocument.fromJson(data);
      if (adoptingRemote) {
        try {
          await _recoveryDraft.clear();
        } catch (_) {
          d.dispose();
          rethrow;
        }
        if (!mounted) {
          d.dispose();
          return;
        }
        _remoteDocument = null;
        _remotePending = false;
      }
      if (document case final previous?) {
        d.camera = previous.camera;
        d.zoom = previous.zoom;
      } else if (view case (final camera, final zoom)) {
        d.camera = camera;
        d.zoom = zoom;
      }
      document?.dispose();
      document = d;
      final restoring = rawDraft != null;
      _recoveryBaseRead = restoring ? _RecoveryBaseRead.reopenedDraft : null;
      if (restoring) d.edit = 1;
      _focusedMaterial = d.cards.where((c) => c.id == _focusedMaterial?.id).firstOrNull;
      _returnToMaterial = d.cards.where((c) => c.id == _returnToMaterial?.id).firstOrNull;
      _adoptThreads(d);
      if (!restoring && !widget.standalone && !_lessonStarted && (widget.startLesson || d.cards.any((c)=>c.lessonNote))) {
        _lessonStarted = true;
        WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) unawaited(_openLesson(reveal:widget.startLesson)); });
      }
      d.addListener(_changed);
      _savedEdit = restoring ? 0 : d.edit;
      _initialMaterialsEdit = null;
      if (!restoring && !widget.standalone) unawaited(_refreshLinkedNotes(d));
      if (!restoring && widget.seedLessonMaterials && synced == null &&
          d.revision == 0 && d.baseHash.isEmpty) {
        unawaited(_seedLessonMaterials(d));
      }
      if (!restoring && !_initialFilesImported && widget.initialFiles.isNotEmpty) {
        _initialFilesImported = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && document == d) unawaited(_import(dropped: widget.initialFiles));
        });
      }
      final initial = widget.initialCardId;
      if (initial != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || document != d) return;
          _showExportTarget(initial);
          widget.onInitialCardShown?.call();
        });
      }
      setState(() {
        _loadError = null;
        _status = restoring ? l10n.studyPendingSave : l10n.studySaved;
      });
      if (restoring) unawaited(flush(commitEditor: false));
    } catch (e) {
      if (adoptingRemote) {
        _showSaveError(e);
      } else if (mounted) {
        setState(() => _loadError = e);
      }
    }
  }

  Future<void> _refreshFromSync({bool refreshNotes = false}) async {
    if (_refreshing || !mounted || _editingCanvas || _pointers.isNotEmpty) return;
    _refreshing = true;
    try {
      final d = document;
      if (d == null) return;
      final path = widget.standalone ? '/api/notebooks/${widget.notebookId}/canvas' :
          '/api/lectures/${Uri.encodeComponent(widget.workspaceId)}/study-canvas';
      final remote = (d.inkPointCount >= 50000 && d.baseHash.isNotEmpty
          ? await widget.api.get(path, {'known':d.baseHash}) : await widget.load()) as Map;
      if (!mounted || document != d || _editingCanvas || _pointers.isNotEmpty) return;
      if ((remote['base_hash'] as String? ?? '') == d.baseHash) {
        if (!widget.standalone && !_editingCanvas && refreshNotes) {
          await _refreshLinkedNotes(d);
        }
        return;
      }
      await _load(synced: remote);
    } catch (_) {
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _resolveRemote(bool keepLocal) async {
    final remote = _remoteDocument;
    final local = document;
    if (remote == null ||
        local == null ||
        !_remotePending ||
        _adoptingRemote ||
        _keepingLocal) {
      return;
    }
    if (keepLocal) {
      _keepingLocal = true;
      unawaited(_checkpointRecoveryDraft(local));
      local.revision = (remote['revision'] as num).toInt();
      local.baseHash = remote['base_hash'] as String? ?? '';
      _remotePending = false;
      var saved = false;
      try {
        saved = await flush();
      } catch (error) {
        _showSaveError(error);
      } finally {
        _keepingLocal = false;
      }
      if (!saved) {
        _remotePending = true;
        if (!_disposed && identical(document, local)) {
          await _checkpointRecoveryDraft(local);
        }
        return;
      }
      _remoteDocument = null;
      if (mounted) setState(() {});
    } else {
      _adoptingRemote = true;
      try {
        await _load(adoptingRemote: true);
      } finally {
        _adoptingRemote = false;
        if (mounted && _remotePending && identical(document, local)) {
          unawaited(_checkpointRecoveryDraft(local));
        }
      }
    }
  }

  Future<bool> _checkpointRecoveryDraft(StudyDocument d) async {
    if (_adoptingRemote) return false;
    try {
      await _recoveryDraft.checkpoint(d);
      return true;
    } catch (error) {
      if (_isOpenDocument(d)) _showSaveError(error);
      return false;
    }
  }

  void _showSaveError(Object error) {
    if (mounted && !_disposed) {
      setState(() {
        _saveError = error;
        _status = l10n.studySaveFailed;
      });
    }
  }

  void _changed() {
    if (_disposed) return;
    // Undo and canvas operations may replace card instances while preserving IDs.
    final editing = _textCard;
    if (editing != null && !_newText) {
      _textCard = _liveTextCard(document!, editing) ?? editing;
    }
    final focused = _focusedMaterial;
    if (focused != null && focused.markdownReader) {
      _focusedMaterial = _liveTextCard(document!, focused);
    }
    if (_selectionReady) {
      final strokes = document!.strokes.map((s) => s.id).toSet();
      final cards = document!.cards.map((c) => c.id).toSet();
      _detail.strokeIds.removeWhere((id) => !strokes.contains(id));
      _selection.removeWhere((id) => !cards.contains(id));
      _selectionBounds = _regionSelection ?? _boundsOfSelection();
      if (_selectionBounds == null && _detail.objectId == null)
        _selectionReady = false;
    }
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 1000), _saveWhenIdle);
    _scene.value++;
    if (_status != l10n.studyPendingSave ||
        (!_committingPlainInk && !_erasing)) {
      setState(() => _status = l10n.studyPendingSave);
    }
  }

  void _saveWhenIdle() {
    if (_drawingPointer != null || _erasing || _dragCard != null) {
      _saveTimer = Timer(const Duration(seconds: 1), _saveWhenIdle);
    } else {
      unawaited(flush(commitEditor: false));
    }
  }

  Future<bool> flush({
    bool commitEditor = true,
    bool allowLocalRecovery = false,
  }) async {
    if (_adoptingRemote || _disposed) return false;
    if (commitEditor && !await _saveText()) return false;
    if (_transformSession != null) return false;
    _saveTimer?.cancel();
    for (final key in _pdfBodies.values.toList()) {
      if (!(await key.currentState?.flush() ?? true)) return false;
    }
    while (_saving != null) {
      final current = _saving!;
      final saved = await current;
      if (identical(_saving, current)) _saving = null;
      if (!saved && !_remotePending) {
        return allowLocalRecovery && await _checkpointBeforeLeaving();
      }
    }
    final d = document;
    if (_adoptingRemote || _disposed) return false;
    if (_remotePending) {
      if (d != null) await _checkpointRecoveryDraft(d);
      return false;
    }
    if (d == null || d.edit == _savedEdit) return true;
    final future = _saveLoop(d);
    _saving = future;
    try {
      return await future ||
          (allowLocalRecovery && await _checkpointBeforeLeaving());
    } finally {
      if (identical(_saving, future)) _saving = null;
    }
  }

  Future<bool> _checkpointBeforeLeaving() async {
    final d = document;
    if (d == null) return false;
    bool canLeave() => _isOpenDocument(d) &&
        !_adoptingRemote &&
        !_remotePending &&
        _recoveryBaseRead != _RecoveryBaseRead.rejectedSave;
    while (canLeave()) {
      if (d.edit == _savedEdit) return true;
      if (!_hasUnsavedEdits) return false;
      final edit = d.edit;
      if (!await _checkpointRecoveryDraft(d)) return false;
      if (canLeave() && d.edit == edit) return true;
    }
    return false;
  }

  bool _isOpenDocument(StudyDocument d) =>
      mounted && !_disposed && identical(document, d);

  StudyRecoveryBase _compareRecoveryBase(StudyDocument d, Map remote) {
    final current = StudyDocument.fromJson(remote);
    try {
      final match = StudyRecoveryDraft.compare(d, current);
      _recoveryBaseRead = null;
      _remotePending = match == StudyRecoveryBase.changed;
      _remoteDocument = _remotePending ? remote : null;
      if (match == StudyRecoveryBase.alreadySaved) {
        d.revision = current.revision;
        d.baseHash = current.baseHash;
        d.formatVersion = math.max(d.formatVersion, current.formatVersion);
        _savedEdit = d.edit;
      }
      return match;
    } finally {
      current.dispose();
    }
  }

  Future<bool> _saveLoop(StudyDocument d) async {
    try {
      if (_recoveryBaseRead != null) {
        final remote = await widget.load() as Map;
        if (!_isOpenDocument(d)) return false;
        if (_compareRecoveryBase(d, remote) == StudyRecoveryBase.changed) {
          setState(() => _status = l10n.studyPendingSave);
          await _checkpointRecoveryDraft(d);
          return false;
        }
      }
      do {
        while (d.edit != _savedEdit) {
          if (!_isOpenDocument(d)) return false;
          final edit = d.edit;
          setState(() => _status = l10n.studySaving);
          final payload = d.json(includeView: false);
          Map out;
          try {
            out = await widget.save(payload) as Map;
          } on ApiError catch (e) {
            if (e.status != 409 || !_isOpenDocument(d)) rethrow;
            _recoveryBaseRead = _RecoveryBaseRead.rejectedSave;
            final remote = await widget.load() as Map;
            if (!_isOpenDocument(d)) return false;
            if (edit == _initialMaterialsEdit) {
              // A first-open layout may race a newer canvas from another device.
              await _load(synced: remote, replacingSeed: edit);
              if (!identical(document, d)) return true;
              if (!_isOpenDocument(d)) return false;
            }
            if (_compareRecoveryBase(d, remote) == StudyRecoveryBase.alreadySaved) {
              continue;
            }
            rethrow;
          }
          if (!_isOpenDocument(d)) return false;
          d.formatVersion = math.max(d.formatVersion, payload['version'] as int);
          d.revision = (out['revision'] as num).toInt();
          d.baseHash = out['base_hash'] as String? ?? '';
          _savedEdit = edit;
        }
        if (!_isOpenDocument(d)) return false;
        await _recoveryDraft.clear();
        if (!_isOpenDocument(d)) return false;
      } while (d.edit != _savedEdit);
      setState(() {
        _saveError = null;
        _status = l10n.studySaved;
      });
      return true;
    } catch (e) {
      if (!_isOpenDocument(d)) return false;
      _showSaveError(e);
      if (_hasUnsavedEdits) {
        await _checkpointRecoveryDraft(d);
      }
      return false;
    }
  }

  /// The system back action first returns from a followed citation.
  bool returnFromSource() {
    if (_focusedMaterial != null && !widget.fullscreen) {
      if (_readerAsideId != null && _focusedMaterial!.markdownReader) {
        _update(_dismissReaderAside);
      } else {
        _closeMaterialReader();
      }
      return true;
    }
    return document != null && _goBack();
  }

  // macOS text-selection shortcuts can consume Paste before the player Focus
  // receives it. Route only the active canvas gesture before normal dispatch.
  KeyEventResult _onFilePaste(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyV ||
        !_commandOnly() ||
        !mounted ||
        document == null ||
        widget.fullscreen ||
        _focusedMaterial != null ||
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
    if (_focusedMaterial != null) {
      if (widget.fullscreen) return false;
      if (k != LogicalKeyboardKey.escape) return false;
      return returnFromSource();
    }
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
    final recorder = _microphone;
    _microphone = null;
    if (recorder != null) unawaited(_closeMicrophone(recorder));
    _cancelCardHold();
    unawaited(_titlebar(false));
    if (!Platform.isIOS) {
      FocusManager.instance.removeEarlyKeyEventHandler(_onFilePaste);
    }
    WidgetsBinding.instance.removeObserver(this);
    if (_externalAttached) {
      unawaited(widget.api.post('$_deskPath/focus/$_externalView/close').then<void>((_) {}, onError: (_) {}));
    }
    _deskPoll?.cancel();
    _syncCheck?.cancel();
    _cullTimer?.cancel();
    if (_viewportTimer?.isActive ?? false) _saveViewport();
    for (final timer in _deskReadTimers.values) {
      timer.cancel();
    }
    _disposed = true;
    _saveTimer?.cancel();
    if (_hasUnsavedEdits) {
      unawaited(_checkpointRecoveryDraft(document!));
    }
    _syncSubscription?.cancel();
    _pressureTimer?.cancel();
    _shapeTimer?.cancel();
    _predictionExpiry?.cancel();
    unawaited(_stylusEvents?.cancel());
    _fly.dispose();
    _holdCue.dispose();
    if (_cameraFrame case final frame?) WidgetsBinding.instance.cancelFrameCallbackWithId(frame);
    _camera.dispose();
    _cursor.dispose();
    _threadTick.dispose();
    _textInput.dispose();
    _textFocus.dispose();
    _composerFocus.dispose();
    _idleInput.dispose();
    _quickInput.dispose();
    _evidenceFocus.dispose();
    _readerEvidence.dispose();
    _focusedMarkdown.dispose();
    _evidenceSweep.dispose();
    _evidenceLanding.dispose();
    _gesturing.dispose();
    _cardLinkTip.dispose();
    _pinching.dispose();
    _dropHint.dispose();
    for (final file in _pdfFiles.values) {
      unawaited(
        file
            .then((doc) async {
              await doc.close();
            })
            .catchError((_) {}),
      );
    }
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
  // Pointer samples can arrive several times before the display paints.
  // Keep the world transform current for hit testing, publish once per vsync.
  @visibleForTesting
  Listenable get cameraUpdates => _camera;

  void _queueCameraChange() {
    if (_cameraFrame != null) return;
    _cameraFrame = WidgetsBinding.instance.scheduleFrameCallback((_) {
      _cameraFrame = null;
      if (mounted && document != null) _publishCamera();
    });
  }

  void _cameraChanged() => _publishCamera();

  void _publishCamera() {
    _camera.value++;
    _scheduleViewportSave();
    final stage = _stageRect, view = _visibleWorld;
    if (stage == null ||
        !stage.contains(view.topLeft) ||
        !stage.contains(view.bottomRight)) {
      setState(() {});
    }
    _cullTimer?.cancel();
    _cullTimer = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() {}); // Re-cull once the view settles.
    });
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
      if (_fly.isCompleted) {
        d.zoom = zoom;
        d.camera = camera;
      } else {
        final t = Motion.emphasized.transform(_fly.value);
        d.zoom = z0 * math.pow(zoom / z0, t);
        d.camera = centre - Offset.lerp(from, to, t)! * d.zoom;
      }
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
    if (_textCard?.containsWorld(point) == true) return;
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
      final selecting = _selectionDragging || _marquee != null;
      _finishTransform();
      _marquee = null;
      _lasso.clear();
      _selectionDragging = false;
      final touches = _touchPointers.map((id) => _pointers[id]!).toList();
      _pinchDistance = (touches.first - touches.last).distance;
      _pinchZoom = d.zoom;
      _pinchWorld = _world((touches.first + touches.last) / 2);
      _panCamera = null;
      _pinching.value = true;
      if (selecting) setState(() {});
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
      _saveTimer?.cancel();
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
      if (switchToPen) _tool = _brushTool;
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
      final remaining = 499900 - used;
      _pointBudget = _tool == StudyTool.highlighter ? remaining :
          math.min(remaining * 64 ~/ 65, (29999 - d.strokes.length) * 64);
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
      final hadSelection = _selection.isNotEmpty ||
          _selectionReady ||
          _selectionBounds != null ||
          _detail.objectId != null ||
          _detail.region != null ||
          _detail.strokeIds.isNotEmpty;
      _selection.clear();
      _detail.clear();
      _selectionReady = false;
      _selectionBounds = null;
      if (hadSelection) {
        _scene.value++;
        setState(() {});
      }
    }
    _panCamera = d.camera;
    _start = e.localPosition;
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
      _queueCameraChange();
      return;
    }
    if (_pointers.length > 1) return;
    if (_readingContacts.contains(e.pointer)) return;
    final p = _world(e.localPosition);
    if (_pdfPinching) return;
    if (_panCamera != null) {
      d.camera = _panCamera! + e.localPosition - _start!;
      _queueCameraChange();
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
      _pinching.value = false;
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

  void _fit({bool animate = true}) {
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
    _fitBounds(r, animate: animate);
  }

  void _fitBounds(Rect r, {bool animate = true}) {
    final d = document!;
    final zoom = math
        .min(
          (_viewport.width - 100) / r.width,
          (_viewport.height - 100) / r.height,
        )
        .clamp(.05, 1.5)
        .toDouble();
    final camera = _viewport.center(Offset.zero) - r.center * zoom;
    if (animate) {
      _flyTo(camera, zoom);
    } else {
      d.camera = camera;
      d.zoom = zoom;
      _cameraChanged();
    }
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

  Future<dynamic> _loadPDFPage(StudyCard card, int page) => widget.standalone
      ? widget.api.get('/api/notebooks/${widget.notebookId}/pdf-page', {
          'source': card.source,
          'page': '$page',
        })
      : widget.api.studyPDFPage(widget.ctl.lectureId, card.source, page);

  Future<Map> _expandedPage(StudyCard root, int page) async {
    try {
      return await _loadPDFPage(root, page) as Map;
    } catch (_) {
      if (!_inlinePDF) rethrow;
    }
    final pdf = await _openPaper(root);
    final rel = filePath.join(
      filePath.dirname(root.source),
      'canvas-page-$page.png',
    );
    final target = File(filePath.join(widget.pdfLibraryRoot!, rel));
    await target.parent.create(recursive: true);
    if (!await target.exists()) {
      final tmp = File('${target.path}.${studyId()}.tmp');
      try {
        await tmp.writeAsBytes(await pdf.render(page), flush: true);
        await tmp.rename(target.path);
      } finally {
        if (await tmp.exists()) await tmp.delete();
      }
    }
    final size = pdf.sizes[page - 1];
    return {
      'file': rel,
      'width': size.width,
      'height': size.height,
      'text': page == root.page ? root.text : '',
    };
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
        final data = await _expandedPage(root, page);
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

  StudyCard? _liveTextCard(StudyDocument doc, StudyCard card) =>
      doc.cards.where((c) => c.id == card.id && c.type == card.type &&
          c.documentId == card.documentId && c.generation == card.generation).firstOrNull;

  Future<Map> _readEditableNote(StudyCard card) async {
    final current = await widget.api.get('/api/notes/${Uri.encodeComponent(card.documentId)}') as Map;
    final scope = card.lessonNote ? widget._player?.lectureId : widget._player?.course?.id;
    if (scope == null || current[card.lessonNote ? 'lecture_id' : 'course_id'] != scope) {
      throw StateError(l10n.studyEvidenceMissing);
    }
    return current;
  }

  Future<void> _text([StudyCard? card, TextRange? passage]) async {
    if (_textSaving) return;
    final request = ++_textOpenRequest;
    if (card != null && _textCard?.id == card.id) {
      _textFocus.requestFocus();
      return;
    }
    if (_textCard != null && !await _saveText()) return;
    if (!mounted || request != _textOpenRequest) return;
    final d = document!;
    if (card != null) {
      final shown = card.text;
      if (card.linkedNote || card.lessonNote) {
        try {
          final note = await _readEditableNote(card);
          if (!mounted || document != d || request != _textOpenRequest) return;
          card = _liveTextCard(d, card);
          if (card == null) return;
          final body = note['body'] as String? ?? '';
          if (body != shown) passage = null;
          if (card.text != body) {
            _rebaseMarkdownNotes(card, body);
            card.text = body;
            d.changed();
          }
        } catch (e) {
          if (mounted && request == _textOpenRequest) _toast('$e');
          return;
        }
      } else {
        card = _liveTextCard(d, card);
        if (card == null) return;
      }
    }
    if (!d.editable(card?.layer ?? d.activeLayer)) {
      _toast(l10n.studyLocked);
      return;
    }
    final center = _world(_viewport.center(Offset.zero));
    final target = card ?? StudyCard(
      id: studyId(), type: 'text', layer: d.activeLayer,
      rect: Rect.fromCenter(center: center, width: 480, height: 360),
      title: l10n.studyTextCard, text: '',
    );
    if (target != _textCard) {
      _textBase = target.text;
      _textInput.value = TextEditingValue(
        text: target.text,
        selection: TextSelection.collapsed(offset: target.markdownReader ? 0 : target.text.length),
      );
    }
    if (passage != null && passage.isValid && passage.end <= _textInput.text.length) {
      _textInput.selection = TextSelection(baseOffset: passage.start, extentOffset: passage.end);
    }
    _clearSelection();
    _update(() {
      _textCard = target;
      _newText = card == null;
      _tool = StudyTool.select;
      if (target.collapsed) _setCardCollapsed(target, false);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _textCard == target) _textFocus.requestFocus();
    });
  }

  void _endText() {
    _textFocus.unfocus();
    _update(() {
      _textCard = null;
      _newText = false;
    });
  }

  Future<bool> _saveText() async {
    final editing = _textCard;
    if (editing == null) return true;
    if (_textSaving) return false;
    final d = document!;
    var text = _textInput.text;
    if (text == _textBase) {
      _endText();
      return true;
    }
    var card = _newText ? editing : _liveTextCard(d, editing);
    if (card == null) {
      _toast(l10n.studyEvidenceMissing);
      return false;
    }
    if (!card.linkedNote && !card.lessonNote && card.text != _textBase) {
      _toast('这张卡片的正文已更新，当前输入已保留');
      return false;
    }
    if (!d.editable(card.layer)) {
      _toast(l10n.studyLocked);
      return false;
    }
    if (utf8.encode(text).length > 800000) {
      _toast(l10n.studyTextSizeLimit);
      return false;
    }
    if (card.lessonNote || card.linkedNote) {
      _update(() => _textSaving = true);
      try {
        final current = await _readEditableNote(card);
        if (!mounted || document != d || _liveTextCard(d, card) == null) return false;
        if ((current['body'] ?? '') != _textBase) {
          _toast('讲义原文已更新，当前输入已保留。可复制草稿后重新编辑。');
          return false;
        }
        final saved = await widget.api.put('/api/notes', {
          ...current.cast<String, dynamic>(),
          'body': text,
          'base_body': _textBase,
          'base_title': ?(current['title'] as String?),
        }) as Map;
        text = saved['body'] as String? ?? '';
      } catch (e) {
        if (mounted) _toast('$e');
        return false;
      } finally {
        if (mounted) _update(() => _textSaving = false);
      }
      if (!mounted || document != d) return false;
      card = _liveTextCard(d, card);
      if (card == null) return false;
    } else {
      d.checkpoint();
    }
    _rebaseMarkdownNotes(card, text);
    card.text = text;
    if (_newText) d.cards.add(card);
    _endText();
    d.changed();
    return true;
  }

  Widget _textEditor(StudyCard card) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () => unawaited(_saveText()),
      const SingleActivator(LogicalKeyboardKey.keyS, control: true): () => unawaited(_saveText()),
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (!_textSaving && _textInput.value.composing.isCollapsed) _endText();
      },
    },
    child: Column(children: [
      Expanded(child: TextField(
        key: const ValueKey('study-inline-text'),
        controller: _textInput, focusNode: _textFocus, autofocus: true,
        readOnly: _textSaving, maxLines: null, minLines: null, expands: true,
        textAlignVertical: TextAlignVertical.top,
        maxLength: card.markdownReader ? 800000 : 200000,
        decoration: InputDecoration(
          border: InputBorder.none, counterText: '',
          contentPadding: const EdgeInsets.all(12), hintText: l10n.studyTextHint,
        ),
      )),
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        IconButton(tooltip: l10n.commonCancel, icon: const Icon(Icons.close, size: 18),
          onPressed: _textSaving ? null : _endText),
        IconButton(tooltip: l10n.commonSave, icon: const Icon(Icons.check, size: 18),
          onPressed: _textSaving ? null : _saveText),
      ]),
    ]),
  );

  Future<void> _ask() async {
    final single = _singleFrameCard;
    if (single != null && !_selectionReady && !widget.standalone) {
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
        task: action == _QuickStudyAction.outline ? 'propose_outline' : null,
        selectionBounds: action == null ? _regionSelection : null,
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
    final current = document;
    if (current == null) return;
    try {
      final saved = await _saveCanvasText(
        jsonEncode(current.json()),
        name: '学习画布-${widget.notebookId ?? widget.ctl.lectureId}.json',
        mime: 'application/json',
      );
      if (saved && mounted) _toast(l10n.studyRecoverySaved);
    } catch (e) {
      if (mounted) _toast(l10n.studyExportError('$e'));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loadError != null)
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('画布打开失败：$_loadError'),
            TextButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      );
    final d = document;
    if (d == null) return const Center(child: CircularProgressIndicator());
    for (final card in d.cards) {
      if (card.passageLinked && card.collapsed && card.unfoldedLayoutWidth == null) {
        _fitFoldedAside(card);
      }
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
        final reader = _focusedMaterial;
        final previousReader = _returnToMaterial;
        final canvas = Column(
          children: [
            Expanded(
              child: ValueListenableBuilder<bool>(
                valueListenable: _pinching,
                child: _canvas(d),
                builder: (context, pinching, canvas) => GlassBackdropScope(
                  enabled: defaultTargetPlatform != TargetPlatform.android ||
                      (!_writing && !pinching && !_denseAndroidScene(d)),
                  child: canvas!,
                ),
              ),
            ),
            if (_selectionToolbarDocked)
              SizedBox(height: 56, child: _selectionToolbar(docked: true)),
          ],
        );
        final overlay = widget.fullscreen
            ? widget.video
            : reader != null ? _materialReader(reader) : null;
        return Stack(fit: StackFit.expand, children: [
          TickerMode(enabled: overlay == null, child: ExcludeFocus(
            excluding: overlay != null,
            child: Offstage(
              offstage: overlay != null,
              child: DropTarget(
                enable: overlay == null && !_importing &&
                    ModalRoute.isCurrentOf(context) == true,
                onDragDone: (details) {
                  final files = details.files.whereType<DropItemFile>().toList();
                  if (files.isNotEmpty) {
                    unawaited(_importDroppedFiles(files, _world(details.localPosition)));
                  }
                },
                child: canvas,
              ),
            ),
          )),
          if (previousReader != null)
            TickerMode(enabled: false, child: ExcludeFocus(
              child: Offstage(offstage: true, child: _materialReader(previousReader)),
            )),
          if (overlay != null)
            if (Platform.isMacOS && !widget.fullscreen)
              ColoredBox(
                color: Theme.of(context).colorScheme.surface,
                child: Column(children: [
                  SizedBox(height: _topBarsInset, child: const _MacWindowDragStrip()),
                  Expanded(child: overlay),
                ]),
              )
            else
              overlay,
        ]);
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

  bool _denseAndroidScene(StudyDocument d) => defaultTargetPlatform == TargetPlatform.android &&
      (d.cards.length >= 32 || d.strokes.length >= 512);

  Widget _canvas(StudyDocument d) {
    final view = _visibleWorld;
    final videos = d.cards.where((c) => c.type == 'video');
    _multipleLocalVideos = videos.take(2).length == 2;
    _previewVideoId = _multipleLocalVideos ? null : videos.where((card) =>
        !card.collapsed && d.visible(card.layer) && card.visualBounds.overlaps(view)).firstOrNull?.id;
    final cardIds = d.cards.map((c) => c.id).toSet();
    _cardHeaderActions.removeWhere((id, _) => !cardIds.contains(id));
    _pdfBodies.removeWhere((id, _) => !cardIds.contains(id));
    _localVideoKeys.removeWhere((id, _) => !cardIds.contains(id));
    _documentReaders.removeWhere((id, _) => !cardIds.contains(id));
    _localVideoTimes.removeWhere((id, _) => !cardIds.contains(id));
    final denseScene = _denseAndroidScene(d);
    final cachedStage = _stageRect;
    final retainStage = denseScene && cachedStage != null &&
        cachedStage.contains(view.topLeft) && cachedStage.contains(view.bottomRight) &&
        (_pdfPinching || (d.zoom >= _stageZoom * .72 && d.zoom <= _stageZoom * 1.45));
    final stage = retainStage ? cachedStage : view.inflate(
      math.max(_viewport.width, _viewport.height) / d.zoom * (denseScene ? .35 : 1),
    );
    if (!retainStage) _stageZoom = d.zoom;
    _stageRect = stage;
    // Budget the temporary textures together. Very large or offscreen cards
    // stay live. Video textures stay attached to their own compositor.
    var remainingPixels = 6 * 1024 * 1024.0;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    // A dense, paused scene can be sampled once at display resolution.
    // Keep the original live tree mounted for text focus and scroll state.
    // Hardware video stays on its own texture while playing.
    final cachedInkScene = denseScene && d.inkPointCount >= 200000;
    final freezeWorld = denseScene && widget._player?.playing != true &&
        !_localVideoKeys.values.any((k) => k.currentState?.isPlaying == true);
    final worldRatio = math.min(pixelRatio * (denseScene ? _stageZoom : d.zoom),
        math.min(3072 / stage.longestSide,
            math.sqrt(6 * 1024 * 1024 / (stage.width * stage.height))));
    // Keep the recorded ink sharp. The temporary gesture texture can be
    // smaller, since the live layers reappear as soon as the gesture ends.
    final previewRatio = math.min(worldRatio,
      math.sqrt(1.25 * 1024 * 1024 / (stage.width * stage.height)));
    Widget cardContents(StudyCard c) {
      final child = _card(c);
      if (freezeWorld || cachedInkScene || defaultTargetPlatform != TargetPlatform.android ||
          !(const {'text', 'pdf', 'pdfdoc', 'conversation'}.contains(c.type))) {
        return child;
      }
      final size = c.contentRect.size / c.contentScale;
      // A zoomed-out card needs only its on-screen resolution. Freeze the
      // raster scale for the gesture so each pointer sample can reuse it.
      final ratio = pixelRatio * math.min(1.0, (_pinchZoom ?? d.zoom) * c.contentScale);
      final pixels = size.width * size.height * ratio * ratio;
      final capture = c.visualBounds.overlaps(view) &&
          pixels <= remainingPixels && size.longestSide * ratio <= 4096;
      if (capture) remainingPixels -= pixels;
      return ValueListenableBuilder<bool>(
        valueListenable: _pinching,
        child: child,
        builder: (_, pinching, body) => _PinchCardPreview(
          active: capture && pinching,
          pixelRatio: ratio,
          child: body!,
        ),
      );
    }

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
                                child: _PinchWorldPreview(
                                  enabled: freezeWorld,
                                  pinching: _pinching,
                                  panning: _tool == StudyTool.pan ? _gesturing : null,
                                  ratio: previewRatio,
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
                                    for (final c in [...d.cards, if (_newText) _textCard!].where(
                                      (a) =>
                                          a.onCanvas &&
                                          d.visible(a.layer) &&
                                          (a.type == 'lecture' ||
                                              (a.canvasAside && _conversationKeys[a.id]?.currentState?.busy == true) ||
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
                                                    child: cardContents(c),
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
                                              if (ink.isEmpty) return const SizedBox.shrink();
                                              final tail = ink.length ~/ 64 * 64;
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
                                                      child: _StoredInkLayer(
                                                        painter: _InkScene(history, area),
                                                        cache: defaultTargetPlatform == TargetPlatform.android &&
                                                            (preview ? history.length >= 64 : d.inkPointCount >= 50000),
                                                        pixelRatio: worldRatio,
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
                                )),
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
                left: 0,
                right: 0,
                height: 22,
                child: _MacWindowDragStrip(),
              ),
            if (!widget.standalone) _assetDropTarget(),
            _dropOutline(),
            if (_activeDeskDraft case final draft?) _deskOverlay(draft, d),
            if (_deskReading.isNotEmpty) _deskReadingOverlay(d),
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
            _fixedTopBars(),
            _agentStage(),
            if (!widget.standalone) _reviewPanel(),
            if (!_selectionToolbarDocked) _selectionToolbar(),
            if (!widget.standalone) _shelf(),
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

  String _cardHeader(StudyCard card) {
    if (card.headerTitle.isNotEmpty) return card.headerTitle;
    // Older local recordings were imported under their private recovery filename.
    if (card.type == 'video' && card.title.length == 68 && card.title.endsWith('.m4a') &&
        card.title == '${_takeKey(widget.apiWorkspace, card.id)}.m4a') {
      final micros = int.tryParse(card.id.split('-').first, radix: 36);
      if (micros != null && micros > 0 && micros <= 8640000000000000000) {
        return _recordingTitle(DateTime.fromMicrosecondsSinceEpoch(micros));
      }
    }
    if (card.canvasAside) return _asideLabel(card);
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
    if (card.collapsed && card.passageLinked) _fitFoldedAside(card);
    d.changed();
  }

  String _asideLabel(StudyCard card) {
    final question = _threadSummary[card.id]?['first'] as String?;
    return question == null || question.isEmpty
        ? l10n.studyHandoutAside
        : '${l10n.studyHandoutAside} · $question';
  }

  void _fitFoldedAside(StudyCard card) {
    card.rect = StudyCardTransform(card).withLayoutHeight(_asideCollapsedHeight);
    final expanded = card.unfoldedLayoutWidth ??= card.contentRect.width / card.contentScale;
    final title = TextPainter(
      text: TextSpan(text: _cardHeader(card), style: Theme.of(context).textTheme.labelLarge),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout(maxWidth: 288);
    // Reserve the same button widths the header lays out on every platform.
    final chrome = Space.md + 16 + Space.sm * 2 + _passageActionWidth * (card.sources.isEmpty ? 2 : 3);
    final width = math.min(expanded, title.width.ceilToDouble() + chrome + 2);
    title.dispose();
    if ((width * card.contentScale - card.contentRect.width).abs() > .01) {
      card.rect = card.withLayoutWidth(width);
    }
  }

  void _setCardCollapsed(StudyCard card, bool collapsed) {
    if (card.passageLinked) {
      if (collapsed && _editingPassage == card.id) {
        _editingPassage = null;
        _passageEditCheckpoint = null;
      }
      if (!collapsed && card.unfoldedLayoutWidth != null) {
        card.rect = card.withLayoutWidth(card.unfoldedLayoutWidth!);
        card.unfoldedLayoutWidth = null;
      }
      card.rect = StudyCardTransform(card).withLayoutHeight(
        collapsed
            ? _asideCollapsedHeight
            : card.fitsAsideHeight
            ? _asideOpeningHeight
            : card.expandedH / card.contentScale,
      );
      card.collapsed = collapsed;
      if (collapsed) _fitFoldedAside(card);
      return;
    }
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

  void _fitAsideHeight(StudyCard card, double bodyHeight) {
    final d = document;
    if (!mounted ||
        _disposed ||
        _transformSession != null ||
        card.collapsed ||
        !card.fitsAsideHeight ||
        d?.cards.contains(card) != true) {
      return;
    }
    final transform = StudyCardTransform(card);
    final rect = transform.withLayoutHeight(
      (_cardHeaderHeight + bodyHeight).clamp(card.passageNote ? _cardHeaderHeight + 24 : _asideMinHeight, _asideMaxHeight),
    );
    final fittedHeight = card.quarterTurns.isEven ? rect.height : rect.width;
    if ((card.contentRect.height - fittedHeight).abs() <= .5 * card.contentScale) {
      return;
    }
    _update(() {
      card.rect = rect;
      if (_selection.contains(card.id)) {
        _selectionBounds = _boundsOfSelection();
        if (_selectionReady) _regionSelection = _selectionBounds;
      }
    });
    _scene.value++;
  }

  Widget _plainCardText(StudyCard c) => SingleChildScrollView(
    key: ValueKey('${c.id}:$_cardTextEpoch'),
    padding: EdgeInsets.all(c.passageNote ? Space.md : 20),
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
          color: StudyChrome.of(context).paperInk,
        ),
      ),
    ),
  );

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
    Widget action(String tooltip, IconData icon, VoidCallback? onPressed) {
      final button = IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        iconSize: 16,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 32, height: 32),
        padding: EdgeInsets.zero,
        style: _canvasToolFeedback(context, color: cs.onSurfaceVariant),
        icon: Icon(icon),
      );
      return c.passageLinked
          ? SizedBox(width: _passageActionWidth, child: button)
          : button;
    }
    final pdfColumn = c.type == 'pdfdoc' && c.pdfColumn.isNotEmpty;
    final aside = c.canvasAside;
    final fitAside = !c.collapsed && c.fitsAsideHeight;
    Widget titleLabel(String label, {String? tooltip}) => Tooltip(
      message: tooltip ?? label,
      ignorePointer: true,
      waitDuration: const Duration(milliseconds: 600),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelLarge
            ?.copyWith(color: chrome.ink),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
    // Rare actions live in one menu so the header never runs out of room.
    final more = <(String, IconData, VoidCallback?)>[
      if (c.type == 'video' || c.type == 'lecture')
        (l10n.studyTranscribeClip, Icons.record_voice_over_outlined, () => _transcribeClip(d,c)),
      (l10n.commonRename, Icons.drive_file_rename_outline, () => _renameCard(c)),
      if (c.origin case final origin?)
        (l10n.studyCardOrigin, Icons.call_split_rounded, () => _openOrigin(origin)),
      (l10n.studyCardMemory, Icons.psychology_alt_outlined, () => _editCardMemory(c)),
      if (!c.generated)
        for (final source in c.sources.skip(c.passageLinked ? 1 : 0))
          (
            l10n.studySelectionSource(
              source.page > 0 ? '${source.kind} · ${source.page}' : source.kind,
            ),
            Icons.link,
            () => _focusSource(source),
          ),
      if (c.passageLinked && !c.fitsAsideHeight && !c.collapsed && d.canTransformCard(c))
        (
          l10n.studyCardFitContent,
          Icons.fit_screen_outlined,
          () {
            d.checkpoint();
            c.expandedH = 0;
            d.changed();
          },
        ),
      if (!c.passageLinked && !pdfColumn && c.quarterTurns == 0)
        (
          c.collapsed ? l10n.studyCardExpand : l10n.studyCardCollapse,
          c.collapsed ? Icons.unfold_more_rounded : Icons.unfold_less_rounded,
          () {
            d.checkpoint();
            _setCardCollapsed(c, !c.collapsed);
            d.changed();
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
      if (c.passageNote) ...[
        (l10n.studyEditAnnotation, Icons.edit_outlined, () {
          if (c.collapsed) {
            d.checkpoint();
            _setCardCollapsed(c, false);
            d.changed();
          }
          _update(() {
            _editingPassage = c.id;
            _passageEditCheckpoint = null;
          });
        }),
        (l10n.studyThreadNew, Icons.add_comment_outlined,
            () => _chooseConversation(c, newConversation: true)),
      ],
      if (c.type == 'text' && !c.passageNote && !c.importControl)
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
              height: _cardHeaderHeight,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.type == 'lecture' || c.type == 'video'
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
                    if (c.type != 'text' || c.passageNote) ...[
                      Icon(
                        switch (c.type) {
                          'lecture' || 'video' => Icons.smart_display_outlined,
                          'conversation' => Icons.forum_outlined,
                          'text' => Icons.sticky_note_2_outlined,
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
                      child: aside
                          ? ValueListenableBuilder<int>(
                              valueListenable: _threadTick,
                              builder: (_, _, _) {
                                return titleLabel(_cardHeader(c));
                              },
                            )
                          : titleLabel(_cardHeader(c)),
                    ),
                    Row(
                      key: _cardHeaderActions.putIfAbsent(
                        c.id,
                        () => GlobalKey(),
                      ),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_canOpenMaterial(c))
                          action(l10n.studyOpenMaterial, Icons.open_in_full_rounded,
                            () => _openMaterialReader(c)),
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
                        if (c.passageLinked)
                          action(
                            c.collapsed
                                ? l10n.studyCardExpand
                                : l10n.commonCollapse,
                            c.collapsed
                                ? Icons.keyboard_arrow_down_rounded
                                : Icons.keyboard_arrow_up_rounded,
                            () {
                              d.checkpoint();
                              _setCardCollapsed(c, !c.collapsed);
                              d.changed();
                            },
                          ),
                        if (c.type != 'conversation' && !c.passageNote)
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
                        if (aside || more.isNotEmpty)
                          MenuAnchor(
                            menuChildren: [
                              if (aside)
                                Builder(
                                  builder: (context) {
                                    final thread =
                                        _conversationKeys[c.id]?.currentState;
                                    final enabled =
                                        thread?.usesCourseSources ?? false;
                                    return MenuItemButton(
                                      leadingIcon: Icon(
                                        enabled
                                            ? Icons.check_box_outlined
                                            : Icons.check_box_outline_blank,
                                        size: 18,
                                      ),
                                      onPressed:
                                          thread == null ||
                                              thread.data == null ||
                                              thread.busy
                                          ? null
                                          : () => thread.setCourseScope(!enabled),
                                      child: Text(l10n.studyCourseScopeChip),
                                    );
                                  },
                                ),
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
                alignment: c.passageLinked ? Alignment.topCenter : Alignment.center,
                minHeight: fitAside
                    ? 0
                    : c.collapsed
                    ? math.max(480, c.expandedH) - 56
                    : null,
                maxHeight: fitAside
                    ? _asideMaxHeight - _cardHeaderHeight
                    : c.collapsed
                    ? math.max(480, c.expandedH) - 56
                    : null,
                child: Offstage(
                  offstage: c.collapsed,
                  child: IgnorePointer(
                    ignoring:
                        _tool == StudyTool.region ||
                        (_tool == StudyTool.pan && c.readingSurface),
                    child: switch (c.type) {
                      _ when _textCard == c && _focusedMaterial != c => _textEditor(c),
                      'lecture' || 'video' || 'pdfdoc' => _cardMaterial(c),
                      _ when _readerHostsAside(c) => const SizedBox.shrink(),
                      'conversation' when c.canvasAside => _passageConversation(c),
                      'text' when c.generation == 'audio-recording' => _recordingBody(c),
                      'text' when c.generation == 'import-pending' => _importBody(c),
                      'text' when c.generation == 'office-original' || c.generation == 'file-original' => Center(child: TextButton.icon(
                        onPressed: () => _openOffice(c), icon: const Icon(Icons.open_in_new),
                        label: Text(l10n.coursewareOpenOriginal))),
                      'text' when c.generation == 'web-link' => Center(child: TextButton.icon(
                        onPressed: () async {
                          final uri = _webAddress(c.text);
                          if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
                            if (mounted) _toast(l10n.studyOriginalUnavailable);
                          }
                        }, icon: const Icon(Icons.open_in_new), label: Text(c.text, maxLines: 1, overflow: TextOverflow.ellipsis))),
                      'text' when c.passageNote => _AnnotationMeasure(
                        onHeight: (height) => _fitAsideHeight(c, height),
                        child: _editingPassage == c.id ? _passageEditor(c) : _plainCardText(c),
                      ),
                      'conversation' => _ThreadNode(owner: this, card: c),
                      'pdf' when _pdfPageCard(c) => _cardMaterial(c),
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
                      'text' when c.markdownReader => _cardMaterial(c),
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
                      _ => _plainCardText(c),
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LocalVideo extends StatefulWidget {
  const _LocalVideo({
    super.key,
    required this.url,
    required this.initialMs,
    required this.prepare,
    required this.focused,
    required this.api,
    required this.title,
    required this.preview,
    required this.onPosition,
  });
  final String url, title;
  final Api api;
  final int initialMs;
  final bool preview, focused;
  final Future<bool> Function() prepare;
  final ValueChanged<int> onPosition;
  @override
  State<_LocalVideo> createState() => _LocalVideoState();
}

class _LocalVideoState extends State<_LocalVideo> {
  LecturePlayer? _session;
  StreamSubscription? _positions;
  bool _failed = false, _fullscreen = false;
  Future<bool>? _ready;
  bool get isPlaying => _session?.playing == true;
  int? get positionMs => _session?.positionMs;

  @override
  void initState() {
    super.initState();
    if (widget.preview) _ensureOpen();
  }

  @override
  void didUpdateWidget(covariant _LocalVideo old) {
    super.didUpdateWidget(old);
    if (widget.preview && _ready == null) _ensureOpen();
  }

  Future<bool> _ensureOpen() => _ready ??= _open();
  Future<bool> _open() async {
    try {
      if (!await widget.prepare()) throw const FormatException('Save failed');
      if (!mounted) return false;
      final prefs = context.read<UiPrefs?>() ?? await UiPrefs.load();
      if (!mounted) return false;
      final ctl = _session ??= LecturePlayer(api: widget.api, lectureId: '', prefs: prefs);
      _positions ??= ctl.player.stream.position.listen((p) => widget.onPosition(p.inMilliseconds));
      await ctl.openMaterial(Source(label: widget.title, uri: widget.url, local: true), widget.initialMs);
      if (mounted) setState(() {});
      return mounted && !_failed;
    } catch (_) {
      if (mounted) setState(() => _failed = true);
      return false;
    }
  }

  Future<void> pause() async => _session?.pause();

  Future<void> play({int? ticket}) async {
    final request = ticket ?? PlaybackFocus.instance.request();
    if (await _ensureOpen() && mounted) await _session?.play(ticket: request);
  }

  Future<void> seekPaused(int milliseconds) async {
    final pending = _ensureOpen();
    if (mounted) setState(() {});
    if (!await pending || !mounted || _failed)
      throw FormatException(l10n.studyVideoUnavailable);
    await _session!.player.seek(Duration(milliseconds: milliseconds));
    await _session!.pause();
  }

  @override
  void dispose() {
    _positions?.cancel();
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
          onPlay: play,
          onExpand: () async {
            if (await _ensureOpen() && mounted) await _openFullscreen();
          },
        )
      : !_failed
      ? _session == null || _fullscreen
          ? const SizedBox.shrink()
          : widget.focused
          ? CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.keyK): () => _session!.togglePlayback(),
                const SingleActivator(LogicalKeyboardKey.space): () => _session!.togglePlayback(),
                const SingleActivator(LogicalKeyboardKey.keyF): _openFullscreen,
              },
              child: Focus(autofocus: true, child: PlayerView(
                ctl: _session!, fullscreen: false, onBack: null,
                onFullscreen: _openFullscreen,
              )),
            )
          : PlayerView(
              ctl: _session!,
              embedded: true,
              fullscreen: false,
              onBack: null,
              onFullscreen: _openFullscreen,
            )
      : Center(child: Text(l10n.studyLocalVideoError));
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

/// Reuse the card pixels only while two fingers move the camera. Its live
/// widget tree stays mounted so scroll position, selection and editing survive.
class _PinchWorldPreview extends StatelessWidget {
  const _PinchWorldPreview({
    required this.enabled,
    required this.pinching,
    required this.ratio,
    required this.child,
    this.panning,
  });
  final bool enabled;
  final ValueListenable<bool> pinching;
  final ValueListenable<bool>? panning;
  final double ratio;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return ListenableBuilder(
      listenable: panning == null ? pinching : Listenable.merge([pinching, panning]),
      child: child,
      builder: (_, body) => _PinchCardPreview(
        active: pinching.value || (panning?.value ?? false),
        pixelRatio: ratio,
        child: body!,
      ),
    );
  }
}

class _PinchCardPreview extends StatefulWidget {
  const _PinchCardPreview({required this.active, required this.pixelRatio, required this.child});
  final double pixelRatio;
  final bool active;
  final Widget child;

  @override
  State<_PinchCardPreview> createState() => _PinchCardPreviewState();
}

class _PinchCardPreviewState extends State<_PinchCardPreview> {
  late final _controller = SnapshotController(allowSnapshotting: widget.active);

  @override
  void didUpdateWidget(_PinchCardPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.allowSnapshotting = widget.active;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(devicePixelRatio: widget.pixelRatio),
      child: SnapshotWidget(
        controller: _controller,
        mode: SnapshotMode.permissive,
        child: MediaQuery(data: media, child: widget.child),
      ),
    );
  }
}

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

/// A paused drawing is sampled once. Keep this separate from live ink so a
/// stylus move does not submit thousands of old brush paths to the GPU.
class _StoredInkLayer extends StatefulWidget {
  const _StoredInkLayer({required this.painter, required this.cache, required this.pixelRatio});
  final _InkScene painter;
  final bool cache;
  final double pixelRatio;
  @override State<_StoredInkLayer> createState() => _StoredInkLayerState();
}
class _StoredInkLayerState extends State<_StoredInkLayer> {
  late final controller = SnapshotController(allowSnapshotting: widget.cache);
  @override void didUpdateWidget(_StoredInkLayer old) {
    super.didUpdateWidget(old);
    controller.allowSnapshotting = widget.cache;
    if (widget.cache && (widget.painter.shouldRepaint(old.painter) ||
        (widget.pixelRatio-old.pixelRatio).abs()>.001)) controller.clear();
  }
  @override void dispose(){controller.dispose();super.dispose();}
  @override Widget build(BuildContext context) {
    final ink = RepaintBoundary(child:CustomPaint(isComplex:true,painter:widget.painter));
    if (!widget.cache) return ink;
    return MediaQuery(data:MediaQuery.of(context).copyWith(devicePixelRatio:widget.pixelRatio),
      child:SnapshotWidget(controller:controller,child:ink));
  }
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
      start() == 0 ? p : p.sublist(start()),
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
