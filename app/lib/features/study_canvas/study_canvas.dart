import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:pasteboard/pasteboard.dart';
import 'package:desktop_drop/desktop_drop.dart';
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
import '../../core/open_path.dart';
import '../../core/android_bridge.dart';
import '../../core/clipboard_files.dart';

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
import '../../widgets/reading_selection_menu.dart';
import '../../l10n/l10n.dart';
import '../player/lecture_player.dart';
import '../materials/unified_search.dart';
import '../library/canvas_folder_browser.dart';
import '../library/note_reader.dart' show openRef;
import '../plugins/canvas_fallback.dart';
import '../plugins/plugin_actions.dart' show PluginViewPatch;
import '../plugins/plugin_contributions.dart' show PluginViewPatchScope;
import '../player/pdf_dock.dart';
import '../assistant/assistant_controller.dart';
import '../assistant/assistant_panel.dart';

import 'package:path/path.dart' as file_path;

import '../player/video_card_hold.dart';
import '../practice/quiz.dart';
import 'study_pen_settings.dart';
import 'study_stroke_input.dart';
import 'study_eraser_gesture.dart';
import 'study_canvas_selection.dart';
import 'study_canvas_contacts.dart';
import 'study_transform_gesture.dart';
import 'study_canvas_camera.dart';
import 'study_aside_composer.dart';
import 'study_selection_capture.dart';
import 'study_page_tabs.dart';
import 'study_document.dart';
import 'study_query.dart';
import 'study_visual.dart';
import 'study_canvas_video.dart';
import 'study_canvas_papers.dart';
import 'study_image_reader.dart';
import 'study_paper_reader.dart';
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

export 'study_pen_settings.dart' show StudyTool;

part 'study_pointer_input.dart';
part 'study_canvas_navigation.dart';
part 'study_card_editing.dart';
part 'study_workspace_surface.dart';
part 'study_card_view.dart';
part 'study_ink_painters.dart';
part 'study_quick_composer.dart';
part 'study_interaction_feedback.dart';
part 'study_citation_view.dart';
part 'study_material_placement.dart';
part 'study_conversation_run.dart';
part 'study_connection_gesture.dart';
part 'study_chat_archive.dart';
part 'study_citation_navigation.dart';
part 'study_material_drawer.dart';
part 'study_control_layout.dart';
part 'study_import.dart';
part 'study_agent_ui.dart';
part 'study_draft_review.dart';
part 'study_memory_ui.dart';
part 'study_snapshot_capture.dart';
part 'study_source_navigation.dart';
part 'study_canvas_threads.dart';
part 'study_conversation_view.dart';
part 'study_conversation_sources.dart';
part 'study_conversation_widgets.dart';
part 'study_shelf_ui.dart';
part 'study_brush_ui.dart';
part 'study_interaction.dart';
part 'study_connection_tools.dart';
part 'study_material_reader.dart';
part 'study_clip_transcript.dart';
part 'study_original_reader.dart';
part 'study_block_editor.dart';
part 'study_markdown_reader.dart';
part 'study_passage_layout.dart';
part 'study_conversation_ui.dart';
part 'study_pdf_ui.dart';
part 'study_paper_focus.dart';
part 'study_group_frame.dart';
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
part 'study_outline_archive.dart';
part 'study_outline_export.dart';
part 'study_plugin_ui.dart';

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
    this.openRecording = false,
    this.pdfLibraryRoot,
    this.focusCard,
    this.onSelectTab,
    this.openCanvasPDF = DockPDF.open,
    this.readClipboardFiles = readMacClipboardFiles,
    this.readClipboardImage = _readClipboardImage,
    this.fullscreen = false,
  });
  final ValueChanged<Map>? onSelectTab;
  final CanvasHostAdapter host;
  final String? title, focusCard;
  final List<XFile> initialFiles;
  final List<String> packIds;
  final String initialIntent;
  bool get standalone => host.standalone;
  Api get api => host.api;
  LecturePlayer get ctl => host.player!;
  final Widget video, panel;
  final bool openRecording;
  final String? pdfLibraryRoot;
  final Future<Uint8List?> Function() readClipboardImage;
  final Future<List<String>> Function() readClipboardFiles;
  final Future<DockPDF> Function(String, String) openCanvasPDF;
  final VoidCallback onBack;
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
  final _palette = StudyPenPalette(_brushNames);
  final _stroke = StudyStrokeInput();
  final _eraser = StudyEraserGesture();
  final _selected = CanvasSelectionController();
  final _contacts = StudyCanvasContacts();
  final _grip = StudyTransformGesture();
  final _edges = _StudyConnectionGesture();
  late final _view = StudyCanvasCamera(this);
  final _composer = StudyAsideComposer();
  final _captureSession = StudySelectionCapture();
  final _archive = _CanvasConversationArchive();
  late final _citations = _StudyCitationNavigation(this);
  final _drawer = _StudyMaterialDrawer();
  final _chromeLayout = _StudyControlLayout();
  StudyDocument? document;
  final _passageMarks = _MarkdownPassageMarks();
  Object? _loadError, _saveError;
  bool _resolvingConflict = false;

  /// Enabled plugins and whether one offers a canvas tool, read in [build].
  Set<String> _enabledPlugins = const {};
  bool _hasCanvasTools = false;

  String _paperStyle = 'ruled';
  int _paperColor = 0xffffffff;

  String? _canvasTitle;
  String? _editingPassage, _passageEditCheckpoint;

  final _cursor = ValueNotifier(0);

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

  final _inputSurface = GlobalKey();
  StreamSubscription? _stylusEvents;

  bool get _inlinePDF =>
      widget.pdfLibraryRoot != null &&
      (Platform.isMacOS ||
          Platform.isWindows ||
          Platform.isAndroid ||
          widget.openCanvasPDF != DockPDF.open);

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

  String _status = l10n.studyOpening;
  bool _importing = false, _disposed = false;
  final _persistence = StudyCanvasPersistence();
  final _deviceView = DeviceViewportPersistence();
  String? _pendingStartIntent;
  bool _startConsumed = false;
  bool get _hasSaveError => _saveError != null || _deviceView.error != null;
  Timer? _syncCheck;
  StreamSubscription? _syncSubscription;
  bool _refreshing = false;
  final _scene = ValueNotifier(0);

  void _update(VoidCallback action) => setState(action);

  bool _overReader(Offset local) {
    final point = _world(local);
    final card = document!.cardAt(point);
    return card != null &&
        !card.collapsed &&
        card.readingSurface &&
        StudyCardTransform(card).toLocal(point).dy >= 36;
  }

  void _clearPaperCursor() {
    if (_eraser.cursor != null) {
      _eraser.cursor = null;
      _cursor.value++;
    }
  }

  int _cardTextEpoch = 0;

  // Repainting the ink is sufficient between consecutive strokes on the same
  // surface. A selection, sidebar, history change or tool switch needs chrome.
  bool _sameInkSurface(String anchor) =>
      !_selected.ready && !_selected.wholeCardSelected && !_composer.open && !_archive.open &&
      _drawer.tab == null &&
      (anchor.isEmpty ? _selected.cardIds.isEmpty :
          _selected.cardIds.length == 1 && _selected.cardIds.contains(anchor) && _selected.detail.objectId == anchor);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      FocusManager.instance.addEarlyKeyEventHandler(_onFilePaste);
    }
    if (widget.standalone) _palette.tool = StudyTool.pen;
    _load();
    unawaited(_draftReview.refresh());
    unawaited(_loadSidebarThreads());
    _syncCheck = Timer.periodic(const Duration(seconds: 5), (_) {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle == AppLifecycleState.paused ||
          lifecycle == AppLifecycleState.hidden ||
          lifecycle == AppLifecycleState.detached ||
          !mounted ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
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
      if (canvas && !mounted) {
        await windowManager.setTitleBarStyle(TitleBarStyle.normal);
      }
    } on PlatformException catch (_) {
      // Window chrome is optional; canvas navigation remains in the toolbar.
    } on MissingPluginException catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refreshFromSync());
    if (state != AppLifecycleState.resumed) {
      _finishTransform(cancel: true);
      _contacts.cancelCardHold();
      _stroke.cancelShapeHold();
      _stroke.clearPrediction();
    } else {
      unawaited(_configureStylus());
    }
  }

  bool get _editingCanvas =>
      _grip.session != null ||
      _importing ||
      _selected.busy ||
      (document != null && _persistence.hasChanges(document!)) ||
      _stroke.drawingPointer != null ||
      _eraser.active ||
      _grip.draggedCard != null ||
      _grip.rotatePivot != null ||
      _contacts.pdfPinching;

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
          if (widget.focusCard case final id?) {
            _locateMemoryCard(id);
          } else if (widget.openRecording) {
            openLectureReader(showTools: false);
          }
          if (widget.initialFiles.isNotEmpty) await _import(provided: widget.initialFiles);
          if (mounted && widget.initialIntent.isNotEmpty) {
            _pendingStartIntent = widget.initialIntent;
            await _openAssistantCapsule(submitIntent: true);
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
    if (_selected.ready) {
      final strokes = document!.strokes.map((s) => s.id).toSet();
      final cards = document!.cards.map((c) => c.id).toSet();
      _selected.detail.strokeIds.removeWhere((id) => !strokes.contains(id));
      _selected.cardIds.removeWhere((id) => !cards.contains(id));
      _selected.bounds = _selected.region ?? _boundsOfSelection();
      if (_selected.bounds == null && _selected.detail.objectId == null) {
        _selected.ready = false;
      }
    }
    _persistence.scheduleSave(
      busy: () => _stroke.drawingPointer != null || _eraser.active || _grip.draggedCard != null,
      flush: flush,
    );
    _scene.value++;
    if (_status != l10n.studyPendingSave ||
        (!_stroke.committingPlainInk && !_eraser.active)) {
      setState(() => _status = l10n.studyPendingSave);
    }
  }

  Future<CanvasExit> prepareToLeave() async {
    if (_archive.open && !_reader.isOpen) {
      _closeArchive();
      return CanvasExit.stay;
    }
    if (_reader.isOpen) {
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
    if (_grip.session != null) return false;
    if (!_deviceView.isSaved) {
      await _flushViewport();
      if (_grip.session != null) return false;
    }
    _persistence.cancelScheduledSave();
    for (final key in _reader.pdfBodies.values.toList()) {
      if (!(await key.currentState?.flush() ?? true)) return false;
    }
    if (!await _papers.flushIdle()) return false;
    final d = document;
    if (_persistence.hasConflict) return false;
    if (d == null || !_persistence.hasChanges(d)) return true;
    try {
      if (mounted) setState(() => _status = l10n.studySaving);
      await _persistence.save(widget.host, d);
      if (mounted) {
        setState(() {
          _saveError = null;
          _status = l10n.studySaved;
        });
      }
      return true;
    } catch (e) {
      if (mounted) {
        setState(() {
          _saveError = e;
          _status = l10n.studySaveFailed;
        });
      }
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
        widget.fullscreen || _reader.isOpen ||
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
    if (_archive.open && !_reader.isOpen) {
      if (e.logicalKey != LogicalKeyboardKey.escape) return false;
      if (ModalRoute.of(context)?.isCurrent != true) return false;
      _closeArchive();
      return true;
    }
    if (_reader.isOpen) {
      if (e.logicalKey != LogicalKeyboardKey.escape) return false;
      _closeMaterialReader();
      return true;
    }
    if (e.logicalKey == LogicalKeyboardKey.escape && _edges.editing != null) {
      _dismissConnection();
      return true;
    }
    // Typing in the composer or a card must not switch tools.
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus != null &&
        (focus.widget is EditableText ||
            focus.findAncestorWidgetOfExactType<EditableText>() != null)) {
      return false;
    }
    final k = e.logicalKey;
    final keys = HardwareKeyboard.instance;
    // Esc steps back one level: composer, selection, then a followed citation.
    if (k == LogicalKeyboardKey.escape) {
      if (_edges.drag != null) {
        _edges.press = null;
        _clearCardLink();
        return true;
      }
      if (_composer.open) {
        _update(() => _composer.open = false);
        return true;
      }
      if (_selected.ready || _selected.cardIds.isNotEmpty) {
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
        _palette.tool == StudyTool.region &&
        _selected.ready &&
        !_composer.open) {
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
    _eraser.cancelPressureHold();
    unawaited(_stylusEvents?.cancel());
    _contacts.dispose();
    _view.dispose();
    _cursor.dispose();
    _composer.input.dispose();
    _citations.dispose();
    _edges.tip.dispose();
    _drawer.dropHint.dispose();
    unawaited(_papers.close());
    document?.removeListener(_changed);
    document?.dispose();
    _scene.dispose();
    _stroke.dispose();
    super.dispose();
  }

  void _toast(String s) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
    }
  }

  /// Opens the lecture's own reading tools at the primary recording.
  void openLectureReader({bool showTools = true}) {
    final d = document, player = widget.host.player;
    if (d == null || player == null) return;
    final card = _primaryRecording(d, player.lectureId);
    _update(() {
      _reader.libraryRecording = card == null;
      _reader.current = card?.id;
      _reader.previous = _reader.aside = null;
      _reader.lectureTools = showTools;
      _drawer.tab = null;
    });
  }

  Future<void> askAboutLecture(String text) async {
    final d = document, player = widget.host.player;
    if (d == null || player == null) return;
    final card = _primaryRecording(d, player.lectureId);
    if (!_reader.libraryRecording && (card == null || _reader.current != card.id)) return;
    await _openAssistantCapsule(prompt: text, sourceQuery: {
      'objects': [if (card != null && !_reader.libraryRecording) card.id], 'include_video': true,
      'video_ms': player.position.value.inMilliseconds,
    });
  }

  Future<void> exportRecovery() async {
    if (document == null) return;
    try {
      final body = jsonEncode(document!.json());
      final saved = await _exportCanvasFile(
        name: '${l10n.studyTitle}-${widget.host.notebookId ?? widget.ctl.lectureId}.json',
        mime: 'application/json',
        write: (file) async { await file.writeAsString(body); },
      );
      if (saved && mounted) _toast(l10n.studyRecoverySaved);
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
        _view.size = Size(size.maxWidth, size.maxHeight);
        _measureSelectionControls();
        _chromeLayout.selectionToolbarDocked =
            !_captureSession.rendering &&
            !_selected.dragging && _grip.session == null &&
            _selected.ready &&
            !_composer.open &&
            _palette.tool == StudyTool.region &&
            _selected.bounds != null &&
            _selectionMenuRect() == null;
        if (_chromeLayout.selectionToolbarDocked) {
          _view.size = Size(size.maxWidth, math.max(0, size.maxHeight - 56));
        }
        return Column(
          children: [
            Expanded(
              child: GlassBackdropScope(
                enabled:
                    defaultTargetPlatform != TargetPlatform.android ||
                    !_palette.usesDrawingSurface,
                child: _withMaterialReader(d, _fileDropTarget(_canvas(d))),
              ),
            ),
            if (_chromeLayout.selectionToolbarDocked)
              if (!_reader.isOpen) SizedBox(height: 56, child: _selectionToolbar(docked: true)),
          ],
        );
      },
    );
  }

}
