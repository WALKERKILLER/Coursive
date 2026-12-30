import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/api.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/prefs.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/states.dart';
import '../../player/lecture_player.dart';
import '../../player/pdf_dock.dart';
import '../model/study_card.dart' show cardHeaderHeight;
import '../model/study_content.dart';
import '../model/study_recovery_draft.dart';

export '../model/canvas_pointer_policy.dart' show StudyTool;
export '../model/study_card.dart' show cardHeaderHeight;
export '../model/study_citations.dart';
export '../model/study_theme.dart' show StudyChrome;
export '../readers/material_shelf.dart' show StudyAsset;
export '../readers/study_canvas_local_video.dart' show CanvasVideoPlayerBuilder;
export 'canvas_toolbar_layout.dart'
    show StudyDockEdge, studyDockMargin, StudyDockPlacement, StudyEdgeDock, studyDockRect;
export 'study_canvas_paint.dart' show studyPaperTone;

const studyZoomInset = Space.md;

const studyZoomWidth = 172.0;

enum RecoveryBaseRead { reopenedDraft, rejectedSave }

enum CanvasEdgePanel { label, color, direction }

typedef CanvasMarkdownMark = ({StudyAnchor anchor, bool highlight, String? term, String? style});

// At less than half a touch target, offer the selected card's actions at
// screen scale as well. This affects only input and floating controls.
bool compactCardControls(double scale) => cardHeaderHeight * scale < kMinInteractiveDimension / 2;

const double asideCollapsedHeight = 40;

const double passageActionWidth = 40;

const double asideOpeningHeight = 160;

const double asideMinHeight = 120;

const double asideMaxHeight = 440;

String drawerHash(String text) => sha256.convert(utf8.encode(text)).toString().substring(0, 32);

class StudyImportFile {
  StudyImportFile(this.name, this.length, this.openRead);
  factory StudyImportFile.local(XFile file) => StudyImportFile(file.name, file.length, file.openRead);
  final String name;
  final Future<int> Function() length;
  final Stream<List<int>> Function() openRead;
}

Uri? webAddress(String? raw) {
  if (raw == null || raw.length > 8192) return null;
  final uri = Uri.tryParse(raw.trim());
  return uri != null && const {'https', 'http'}.contains(uri.scheme) && uri.host.isNotEmpty && uri.userInfo.isEmpty
      ? uri
      : null;
}

class CanvasPersistence {
  CanvasPersistence(String key, Api api) : recoveryDraft = StudyRecoveryDraft(key, api.encodeCanvasText);
  Object? loadError, saveError;
  Timer? _saveTimer;
  Timer? syncCheck, syncRetry;
  StreamSubscription? syncSubscription;
  bool remotePending = false, refreshing = false;
  Map? remoteDocument;
  bool adoptingRemote = false, keepingLocal = false;
  RecoveryBaseRead? recoveryBaseRead;
  final StudyRecoveryDraft recoveryDraft;
  Future<bool>? saving;
  int savedEdit = 0;

  void scheduleSave(VoidCallback save, {Duration delay = const Duration(milliseconds: 240)}) {
    cancelSave();
    _saveTimer = Timer(delay, save);
  }

  void cancelSave() => _saveTimer?.cancel();
}

abstract interface class StudyCanvasConfig {
  String? get notebookId;
  String? get title;
  bool get standalone;
  String get workspaceId;
  String get canvasId;
  String get apiWorkspace;
  Map<String, String> get agentWorkspace;
  int get playheadMs;
  String get draftKey;
  String get canvasPath;
  Future<dynamic> load();
  Future<dynamic> save(Map<String, dynamic> document);
  Api get api;
  LecturePlayer? get player;
  LecturePlayer get ctl;
  Widget get video;
  Widget get panel;
  Widget Function(VoidCallback close)? get buildLectureReader;
  VoidCallback? get onClassic;
  VoidCallback? get onNewCanvas;
  bool get seedLessonMaterials;
  String? get pdfLibraryRoot;
  Future<List<String>> Function() get readClipboardFiles;
  Future<Uint8List?> Function() get readClipboardImage;
  Future<DockPDF> Function(String, String) get openCanvasPDF;
  VoidCallback get onBack;
  ValueChanged<String>? get onAsk;
  bool get fullscreen;
  String? get initialCardId;
  List<XFile> get initialFiles;
  VoidCallback? get onInitialCardShown;
}

/// Only the Flutter lifecycle boundary depends on a mounted widget.
abstract interface class CanvasMount implements TickerProvider {
  StudyCanvasConfig get widget;
  BuildContext get context;
  bool get mounted;
  void update(VoidCallback action);

  /// The selection, page or viewport may differ from what was last reported.
  void viewChanged();
  void toast(String message, {ToastKind kind});
  Future<bool> flush({bool commitEditor, bool allowLocalRecovery});
}

class StudyPaperLease {
  StudyPaperLease(this.document, this._release);
  final Future<DockPDF> document;
  Future<void> Function()? _release;

  Future<void> release() async {
    final action = _release;
    _release = null;
    await action?.call();
  }
}

class _SharedPaper {
  _SharedPaper(this.document);
  final Future<DockPDF> document;
  int readers = 0;
}

/// A canvas shares one native working copy between a PDF card and its pages.
class StudyCanvasPapers {
  final _files = <(String, String), _SharedPaper>{};
  final _closing = <(String, String), Future<void>>{};
  bool _closed = false;

  StudyPaperLease acquire(String source, String output, Future<DockPDF> Function() open) {
    if (_closed) throw StateError(l10n.pdfDockChanged);
    final key = (source, output);
    final shared = _files.putIfAbsent(key, () {
      final previous = _closing[key];
      return _SharedPaper(() async {
        await previous;
        return open();
      }());
    });
    shared.readers++;
    return StudyPaperLease(shared.document, () async {
      shared.readers--;
      await _retire(key, shared);
    });
  }

  Future<bool> _retire((String, String) key, _SharedPaper shared) async {
    if (shared.readers != 0 || _files[key] != shared) return true;
    late final DockPDF pdf;
    try {
      pdf = await shared.document;
    } catch (_) {
      if (_files[key] == shared) _files.remove(key);
      return true;
    }
    try {
      while (shared.readers == 0 && pdf.dirty) {
        await pdf.save();
      }
    } catch (_) {
      // Keep unsaved ink available when the reader returns to retry the save.
      return false;
    }
    if (shared.readers != 0 || _files[key] != shared) return true;
    _files.remove(key);
    final closing = _closing[key] = pdf.close();
    try {
      await closing;
      return true;
    } finally {
      if (_closing[key] == closing) _closing.remove(key);
    }
  }

  Future<bool> flushIdle() async {
    final results = await Future.wait([
      for (final entry in _files.entries.toList())
        if (entry.value.readers == 0) _retire(entry.key, entry.value),
    ]);
    return results.every((ok) => ok);
  }

  Future<void> releaseForLibrarySwitch() async {
    _closed = true;
    for (final entry in _files.entries.toList()) {
      entry.value.readers = 0;
      if (!await _retire(entry.key, entry.value)) throw StateError(l10n.pdfDockChanged);
    }
    await Future.wait(_closing.values.toList());
  }

  Future<void> close() async {
    _closed = true;
    await flushIdle();
    await Future.wait(_closing.values.toList());
  }
}

/// The study canvas follows the app's theme: paper, cards and ink are toned
/// for dark mode (see studyPaperTone and inkOnDark); printed pages (PDF,
/// images) keep their own light background.
class StudyCanvasSurface extends StatelessWidget {
  const StudyCanvasSurface({super.key, required this.prefs, required this.child, this.fullscreen = false});

  final UiPrefs prefs;
  final Widget child;
  final bool fullscreen;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = cs.brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: fullscreen || dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Material(
        color: fullscreen ? Colors.black : cs.surfaceContainerLow,
        child: SafeArea(
          top: !fullscreen,
          bottom: !fullscreen,
          left: !fullscreen,
          right: !fullscreen,
          // The canvas's glass panes share one backdrop capture.
          child: BackdropGroup(child: child),
        ),
      ),
    );
  }
}
