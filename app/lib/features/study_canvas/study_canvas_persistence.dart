import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api.dart';
import '../player/lecture_player.dart';
import 'study_document.dart';

class UnsupportedStoredCanvas extends FormatException {
  UnsupportedStoredCanvas(super.message);
}

class CanvasHostAdapter {
  CanvasHostAdapter.lecture(this.api, LecturePlayer controller)
    : player = controller,
      id = 'lec:${controller.lectureId}';
  const CanvasHostAdapter.notebook(this.api, this.id) : player = null;

  final Api api;
  final String id;
  final LecturePlayer? player;
  static final _notebook = RegExp(r'^nb:([0-9a-f]{32})$');

  bool get standalone => player == null;
  String? get notebookId => _notebook.firstMatch(id)?.group(1);
  String? get storageDirectory {
    if (!standalone) return player?.lecture?.dir;
    final directory = notebookId;
    return directory == null ? null : 'notebooks/$directory';
  }
  String get _draftKey => 'canvas-draft-v${StudyDocument.currentFormatVersion}-$id';

  Future<Map> load() async {
    final Map data;
    try {
      data = await api.readCanvasDocument(id) as Map;
    } on ApiError catch (error) {
      if (error.status == 422) throw UnsupportedStoredCanvas(error.message);
      rethrow;
    }
    try {
      StudyDocument.checkVersion(data);
    } on FormatException catch (error) {
      throw UnsupportedStoredCanvas(error.message);
    }
    return data;
  }

  Future<String?> recoveryDraft() async =>
      (await SharedPreferences.getInstance()).getString(_draftKey);
  Future<void> clearDraft() async =>
      (await SharedPreferences.getInstance()).remove(_draftKey);
}

/// Serializes this device's view independently of shared document revisions.
class DeviceViewportPersistence {
  Timer? _timer;
  int _generation = 0;
  int _queuedGeneration = 0;
  int _savedGeneration = 0;
  Future<bool> _lastWrite = Future.value(true);
  Object? error;
  bool get isSaved => _generation == _savedGeneration;

  void schedule(void Function() onIdle) {
    _generation++;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 800), onIdle);
  }

  Future<bool> flush(CanvasHostAdapter host, Map Function() snapshot) {
    _timer?.cancel();
    final generation = _generation;
    if (generation == _queuedGeneration) return _lastWrite;
    final view = snapshot();
    _queuedGeneration = generation;
    _lastWrite = _lastWrite.then((_) async {
      try {
        await host.api.saveCanvasViewport(host.id, view);
        _savedGeneration = generation;
        if (_generation == generation) error = null;
        return true;
      } catch (e) {
        if (_generation == generation) {
          error = e;
          _queuedGeneration = -1; // Retry the current view on the next flush.
        }
        return false;
      }
    });
    return _lastWrite;
  }

  void cancelTimer() => _timer?.cancel();
}

/// Owns the shared document baseline. Pan, zoom and card folding belong to the
/// device and are never taken from the displayed document when saving edits.
class StudyCanvasPersistence {
  int _savedEdit = 0;
  Map _sharedCamera = {};
  Set<String> _sharedCollapsed = {};
  Map? _conflict;
  Future<void>? _writing;
  Timer? _timer;

  bool get hasConflict => _conflict != null;
  bool hasChanges(StudyDocument doc) =>
      _writing != null || _savedEdit != doc.edit;

  void _rememberSharedView(Map remote) {
    _sharedCamera = Map.from(remote['camera'] as Map);
    _sharedCollapsed = {
      for (final card in remote['objects'] as List)
        if (card['collapsed'] == true) card['id'] as String,
    };
  }

  void loaded(Map remote, StudyDocument doc, {required bool recovered}) {
    _rememberSharedView(remote);
    _savedEdit = recovered ? 0 : doc.edit;
    _conflict = recovered ? remote : null;
  }

  void cancelScheduledSave() => _timer?.cancel();

  void scheduleSave({
    required bool Function() busy,
    required Future<bool> Function() flush,
  }) {
    cancelScheduledSave();
    void saveWhenIdle() {
      if (busy()) {
        _timer = Timer(const Duration(seconds: 1), saveWhenIdle);
      } else {
        unawaited(flush());
      }
    }

    _timer = Timer(const Duration(seconds: 1), saveWhenIdle);
  }

  Map<String, dynamic> _payload(StudyDocument doc) {
    final data = doc.json()..['camera'] = _sharedCamera;
    for (final card in data['objects'] as List) {
      if (card['pdf_column'] != null) continue;
      final shared = _sharedCollapsed.contains(card['id']);
      if (shared == card['collapsed']) continue;
      if (shared) card['expanded_h'] = card['h'];
      card['h'] = shared ? 60.0 : card['expanded_h'];
      card['collapsed'] = shared;
    }
    return data;
  }

  void _rebase(StudyDocument doc, Map remote) {
    _rememberSharedView(remote);
    doc.revision = (remote['revision'] as num).toInt();
    doc.baseHash = remote['base_hash'] as String? ?? '';
  }

  Future<bool> keepLocal(
    StudyDocument doc,
    Future<bool> Function() flush,
  ) async {
    final remote = _conflict;
    if (remote == null) return true;
    _rebase(doc, remote);
    _conflict = null;
    try {
      if (await flush()) return true;
    } catch (_) {
      _conflict ??= remote;
      rethrow;
    }
    _conflict ??= remote;
    return false;
  }

  Future<void> save(CanvasHostAdapter host, StudyDocument doc) async {
    while (_writing != null) {
      await _writing;
    }
    if (_conflict != null || doc.edit == _savedEdit) return;
    final write = _writeEdits(host, doc);
    _writing = write;
    try {
      await write;
    } finally {
      _writing = null;
    }
  }

  Future<void> _writeEdits(CanvasHostAdapter host, StudyDocument doc) async {
    var retries = 0;
    while (doc.edit != _savedEdit) {
      final edit = doc.edit;
      final data = _payload(doc);
      Map result;
      try {
        result = await host.api.saveCanvasDocument(host.id, data) as Map;
      } on ApiError catch (e) {
        if (e.status != 409 || retries++ >= 2) rethrow;
        final remote = await host.load();
        if (host.standalone) {
          _conflict = remote;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(host._draftKey, jsonEncode(doc.json()));
          rethrow;
        }
        await host.api.saveCanvasRecoveryCopy(host.id, remote);
        _rebase(doc, remote);
        continue;
      }
      doc.revision = (result['revision'] as num).toInt();
      doc.baseHash = result['base_hash'] as String? ?? '';
      _savedEdit = edit;
    }
  }
}
