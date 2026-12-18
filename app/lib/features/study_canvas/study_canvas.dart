import '../../core/api.dart';
import '../../core/clipboard_files.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/states.dart';
import '../player/lecture_player.dart';
import '../player/pdf_dock.dart';
import '../plugins/plugin_contributions.dart' show PluginViewPatchScope;
import 'canvas_workspace.dart';

import 'dart:async';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'study_assistant.dart';
import 'study_audio.dart';
import 'study_conversation_ui.dart';
import 'study_document.dart';
import 'study_plugin_ui.dart';
import 'study_source_navigation.dart';
import 'study_stylus.dart';
import 'study_theme.dart';
import 'study_viewport.dart';
export 'material_shelf.dart' show StudyAsset;
export 'study_citations.dart';
export 'study_canvas_local_video.dart' show CanvasVideoPlayerBuilder;
export 'study_canvas_paint.dart' show studyPaperTone;
export 'study_shelf_ui.dart' show studyBlocksFromMarkdown;
export 'study_pdf_ui.dart' show studySlidePage;
export 'study_edge_dock.dart'
    show StudyDockEdge, studyDockMargin, StudyDockPlacement, StudyEdgeDock, studyDockRect;
export 'study_theme.dart' show StudyChrome;

const studyZoomInset = Space.md;

const studyZoomWidth = 172.0;

enum StudyTool { pan, select, pen, highlighter, eraser, region }

enum RecoveryBaseRead { reopenedDraft, rejectedSave }

const double cardHeaderHeight = 36;

const double asideCollapsedHeight = 40;

const double passageActionWidth = 40;

const double asideOpeningHeight = 160;

const double asideMinHeight = 120;

const double asideMaxHeight = 440;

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
    this.readClipboardImage = readClipboardBitmap,
    required this.onAsk,
    required this.onBack,
    this.fullscreen = false,
    this.initialCardId,
    this.onInitialCardShown,
    this.onNewCanvas,
    this.seedLessonMaterials = false,
  }) : player = ctl,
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
    this.readClipboardImage = readClipboardBitmap,
    this.onNewCanvas,
    required this.onBack,
  }) : notebookId = id,
       title = name,
       player = null,
       video = const SizedBox.shrink(),
       panel = const SizedBox.shrink(),
       onAsk = null,
       onClassic = null,
       buildLectureReader = null,
       fullscreen = false,
       onInitialCardShown = null,
       seedLessonMaterials = false;
  final String? notebookId, title;
  bool get standalone => notebookId != null;
  String get workspaceId => notebookId ?? ctl.lectureId;
  String get canvasId => notebookId ?? ctl.canvasId;
  String get apiWorkspace => canvasId;
  Map<String, String> get agentWorkspace => {
    'canvas_id': canvasId,
    if (standalone) 'notebook_id': canvasId else 'lecture_id': ctl.lectureId,
  };
  int get playheadMs => player?.position.value.inMilliseconds ?? 0;
  String get draftKey => standalone ? 'notebook-draft-$notebookId' : 'study-draft-${ctl.lectureId}';
  String get canvasPath => api.canvasPath(canvasId);
  Future<dynamic> load() => api.studyCanvas(canvasId);
  Future<dynamic> save(Map<String, dynamic> document) => api.saveStudyCanvas(canvasId, document);
  final Api api;
  final LecturePlayer? player;
  LecturePlayer get ctl => player!;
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
  final bool fullscreen;
  final String? initialCardId;

  /// Files dropped on the home screen to start this canvas with.
  final List<XFile> initialFiles;
  final VoidCallback? onInitialCardShown;
  @override
  State<StudyCanvas> createState() => StudyCanvasState();
}

class StudyCanvasState extends State<StudyCanvas>
    with WidgetsBindingObserver, TickerProviderStateMixin
    implements CanvasMount {
  late final _canvasScope = CanvasWorkspace(this);

  bool get readingDocument => _canvasScope.reader.readingDocument;
  bool get settled => _canvasScope.repository.settled;
  bool returnFromSource() => _canvasScope.evidence.returnFromSource();
  bool handleKey(KeyEvent event) => _canvasScope.bars.handleKey(event);
  DocumentModel? get document => _canvasScope.document;
  Future<bool> runAssistantCommand(Map<String, dynamic> op) => _canvasScope.drawer.runAssistantCommand(op);

  /// Theme-derived chrome colours for the whole workspace.
  StudyChrome get chrome => StudyChrome.of(context);
  @override
  void update(VoidCallback action) => setState(action);
  @override
  void initState() {
    super.initState();
    _detachLibrary = widget.api.leases.register(
      flush: () async {
        for (final session in _canvasScope.drawer.threadSessions.values.toList()) {
          if (!await session.flush()) throw StateError(l10n.upgradeSaveFailed);
        }
        if (!_canvasScope.repository.disposed && !await _canvasScope.repository.flushCanvas()) {
          throw StateError(l10n.upgradeSaveFailed);
        }
      },
      release: _canvasScope.reader.papers.releaseForLibrarySwitch,
    );
    _canvasScope.input.pinching.addListener(_canvasScope.viewport.releaseOverviewReaders);
    WidgetsBinding.instance.addObserver(this);
    widget.player?.position.addListener(_canvasScope.media.lessonPosition);
    if (widget.player?.playing == true || widget.playheadMs > 0) {
      _canvasScope.media.lessonPosition();
    }
    FocusManager.instance.addEarlyKeyEventHandler(_canvasScope.bars.earlyCanvasKey);
    _canvasScope.repository.loadDocument();
    unawaited(_canvasScope.desk.restoreDesk());
    _canvasScope.repository.persistence.syncCheck = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_canvasScope.repository.touchExternalDesk());
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle == AppLifecycleState.paused ||
          lifecycle == AppLifecycleState.hidden ||
          lifecycle == AppLifecycleState.detached ||
          !mounted ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      unawaited(_canvasScope.repository.refreshFromSync());
    });
    _canvasScope.repository.persistence.syncSubscription = widget.api.sse('/api/events').listen((e) {
      final data = e['data'] as Map?;
      if (e['type'] == 'desk_folder_receipt' && data?['canvas_id'] == (widget.canvasId)) {
        _canvasScope.desk.folderReceipt(data!);
      }
      if (data?['kind'] == _canvasScope.desk.deskKind && data?['id'] == widget.workspaceId) {
        if (e['type'] == 'desk_changed') unawaited(_canvasScope.desk.deskChanged(data!));
        if (e['type'] == 'desk_reading') _canvasScope.desk.deskRead(data!);
        if (e['type'] == 'desk_locate' && data?['anchor'] is Map && !_canvasScope.edits.editingCanvas) {
          unawaited(_canvasScope.evidence.focusSource(StudyAnchor.fromJson(data!['anchor'] as Map)));
        }
      }
      if (e['type'] == 'notes_changed' && !widget.standalone) {
        if (data?['card_id'] != null && data?['lecture_id'] == widget.ctl.lectureId) {
          unawaited(_canvasScope.repository.refreshFromSync());
        }
        final d = _canvasScope.document;
        if (data?['id'] is String && d != null) {
          unawaited(_canvasScope.drawer.refreshLinkedNotes(d, noteId: data!['id'] as String));
        }
      }
      if (e['type'] == 'sync_done' && (data?['downloaded'] as num? ?? 0) > 0) {
        unawaited(_canvasScope.repository.refreshFromSync(refreshNotes: true));
      }
    }, onError: (_) {});
    unawaited(_canvasScope.bars.titlebar(true));
    unawaited(_canvasScope.input.startStylus());
    _canvasScope.tools.loadBrushSettings();
    _canvasScope.drawer.loadLayout();
  }

  @override
  void didChangeMetrics() => _canvasScope.bars.revealKeyboardComposer();
  @override
  Future<ui.AppExitResponse> didRequestAppExit() async {
    // A cancelable exit can wait for the same save barrier as navigation.
    // Forced disposal only has time to enqueue a detached local checkpoint.
    try {
      final saved = await flush(allowLocalRecovery: true);
      if (saved) return ui.AppExitResponse.exit;
    } catch (error) {
      _canvasScope.repository.showSaveError(error);
    }
    return ui.AppExitResponse.cancel;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _canvasScope.drawer.panelKey.currentState?.persistDraft();
    }
    if (state == AppLifecycleState.resumed) {
      if (_canvasScope.repository.hasUnsavedEdits &&
          !_canvasScope.repository.persistence.remotePending &&
          _canvasScope.repository.persistence.saving == null) {
        _canvasScope.repository.saveWhenIdle();
      } else {
        unawaited(_canvasScope.repository.refreshFromSync());
      }
    }
    if (state == AppLifecycleState.paused && _canvasScope.media.recordingCard != null) {
      unawaited(_canvasScope.media.finishRecording());
    }
    if (state != AppLifecycleState.resumed) {
      _canvasScope.reader.focusedMarkdown.saveVisiblePosition();
      _canvasScope.input.cancelInteraction();
      if (_canvasScope.repository.hasUnsavedEdits) {
        unawaited(_canvasScope.repository.checkpointRecoveryDraft(_canvasScope.document!));
      }
    } else {
      unawaited(_canvasScope.input.configureStylus());
    }
  }

  @override
  void didUpdateWidget(StudyCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.canvasId != widget.canvasId || oldWidget.api != widget.api) {
      _canvasScope.drawer.endConversations();
    }
    if (oldWidget.player != widget.player || oldWidget.notebookId != widget.notebookId) {
      oldWidget.player?.position.removeListener(_canvasScope.media.lessonPosition);
      widget.player?.position.addListener(_canvasScope.media.lessonPosition);
      _canvasScope.media.lecturePosition.value = null;
      _canvasScope.media.hasLecturePosition.value = false;
      _canvasScope.media.documentLinks = null;
      _canvasScope.media.receiptLectures.clear();
      _canvasScope.media.receiptReads.clear();
      if (widget.player?.playing == true || widget.playheadMs > 0) {
        _canvasScope.media.lessonPosition();
      }
    }
  }

  late final void Function() _detachLibrary;
  @override
  void dispose() {
    _canvasScope.drawer.endConversations();
    _detachLibrary();
    unawaited(widget.api.flushSync());
    widget.player?.position.removeListener(_canvasScope.media.lessonPosition);
    _canvasScope.media.lecturePosition.dispose();
    _canvasScope.media.hasLecturePosition.dispose();
    final recorder = _canvasScope.media.microphone;
    _canvasScope.media.microphone = null;
    if (recorder != null) unawaited(_canvasScope.media.closeMicrophone(recorder));
    unawaited(_canvasScope.bars.titlebar(false));
    FocusManager.instance.removeEarlyKeyEventHandler(_canvasScope.bars.earlyCanvasKey);
    WidgetsBinding.instance.removeObserver(this);
    if (_canvasScope.repository.externalAttached) {
      unawaited(
        widget.api
            .post(
              '${_canvasScope.desk.deskPath}/focus/${_canvasScope.repository.externalView}/close',
              _canvasScope.repository.externalViewport,
            )
            .then<void>((_) {}, onError: (_) {}),
      );
    }
    _canvasScope.desk.deskPoll?.cancel();
    _canvasScope.repository.persistence.syncCheck?.cancel();
    if (_canvasScope.viewport.viewportTimer?.isActive ?? false) _canvasScope.viewport.saveViewport();
    for (final timer in _canvasScope.desk.deskReadTimers.values) {
      timer.cancel();
    }
    _canvasScope.edits.finishErase(cancel: true);
    _canvasScope.repository.disposed = true;
    _canvasScope.repository.persistence.cancelSave();
    if (_canvasScope.repository.hasUnsavedEdits) {
      unawaited(_canvasScope.repository.checkpointRecoveryDraft(_canvasScope.document!));
    }
    _canvasScope.repository.persistence.syncSubscription?.cancel();
    _canvasScope.input.shapeTimer?.cancel();
    _canvasScope.input.predictionExpiry?.cancel();
    unawaited(_canvasScope.input.stylusEvents?.cancel());
    _canvasScope.edits.selectionTransform.dispose();
    _canvasScope.input.pinching.removeListener(_canvasScope.viewport.releaseOverviewReaders);
    _canvasScope.viewport.visibility.dispose();
    _canvasScope.viewport.motion.dispose();
    _canvasScope.input.contacts.dispose();
    _canvasScope.input.cursor.dispose();
    _canvasScope.drawer.threadTick.dispose();
    _canvasScope.edits.textInput.dispose();
    _canvasScope.edits.textFocus.dispose();
    for (final c in _canvasScope.reader.markdownScroll.values) {
      c.dispose();
    }
    _canvasScope.evidence.evidenceFocus.dispose();
    _canvasScope.reader.readerEvidence.dispose();
    _canvasScope.reader.focusedMarkdown.dispose();
    _canvasScope.evidence.evidenceSweep.dispose();
    _canvasScope.evidence.evidenceLanding.dispose();
    _canvasScope.edits.links.dispose();
    _canvasScope.transfer.dropHint.dispose();
    unawaited(_canvasScope.reader.papers.close());
    _canvasScope.document?.removeListener(_canvasScope.repository.changed);
    _canvasScope.document?.dispose();
    _canvasScope.input.inkGesture.dispose();
    _canvasScope.scene.dispose();
    super.dispose();
  }

  @visibleForTesting
  Listenable get cameraUpdates => _canvasScope.viewport.cameraRevision;
  @override
  void toast(String s, {ToastKind kind = ToastKind.info}) {
    if (mounted) showToast(context, s, kind: kind);
  }

  @override
  Future<bool> flush({bool commitEditor = true, bool allowLocalRecovery = false}) async {
    final drawer = _canvasScope.drawer.panelKey.currentState;
    if (drawer != null) {
      drawer.persistDraft();
      await drawer.writes[drawer.session];
    }
    return _canvasScope.repository.flushCanvas(
      commitEditor: commitEditor,
      allowLocalRecovery: allowLocalRecovery,
    );
  }

  Future<void> exportRecovery() => _canvasScope.repository.exportRecovery();
  @override
  Widget build(BuildContext context) {
    final workspace = PluginViewPatchScope(
      onPatch: _canvasScope.scene.pluginPatch,
      child: _canvasScope.scene.buildWorkspace(context),
    );
    if (!widget.standalone) return workspace;
    return Focus(
      autofocus: true,
      onKeyEvent: (_, event) =>
          _canvasScope.bars.handleKey(event) ? KeyEventResult.handled : KeyEventResult.ignored,
      child: workspace,
    );
  }
}
