import '../../core/api.dart';
import '../../l10n/l10n.dart';
import '../../widgets/states.dart';
import '../export/unsaved_draft.dart';
import 'canvas_workspace.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'study_assistant.dart';
import 'study_canvas.dart';
import 'study_document.dart';
import 'study_export.dart';
import 'study_interaction.dart';
import 'study_recovery_draft.dart';
import 'study_viewport.dart';

class DocumentRepository extends CanvasComponent {
  DocumentRepository(super.canvasScope);
  late final persistence = _CanvasPersistence(widget.draftKey, widget.api);
  bool get remotePending => persistence.remotePending;
  Object? get saveError => persistence.saveError;
  var seedingMaterials = false;
  int? initialMaterialsEdit;
  String status = l10n.studyOpening;
  bool importing = false, disposed = false;

  /// Whether everything shown is saved on the daemon, with nothing kept only
  /// in a local recovery draft.
  bool get settled =>
      document != null && persistence.loadError == null && !hasUnsavedEdits && !persistence.remotePending;
  bool get hasUnsavedEdits =>
      document != null && document!.edit != persistence.savedEdit && document!.edit != initialMaterialsEdit;
  late final String externalView = List.generate(
    16,
    (_) => _viewRandom.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  final _viewRandom = math.Random.secure();
  bool externalAttached = false, _externalRefreshing = false;
  bool _visitRecorded = false;
  bool _initialFilesImported = false;

  Map<String, Object>? get externalViewport {
    if (document == null) return null;
    final rect = canvasScope.viewport.visibleWorld;
    if (rect.isEmpty || !rect.isFinite) return null;
    return {
      'viewport': [rect.left, rect.top, rect.width, rect.height],
    };
  }

  Future<void> touchExternalDesk() async {
    if (!(Platform.isMacOS || Platform.isWindows || Platform.isLinux) ||
        !mounted ||
        _externalRefreshing ||
        document == null) {
      return;
    }
    final visible = ModalRoute.of(context)?.isCurrent != false;
    if (!visible && !externalAttached) return;
    final path = '${canvasScope.desk.deskPath}/focus/$externalView', api = widget.api;
    _externalRefreshing = true;
    try {
      final action = visible ? (externalAttached ? 'renew' : 'open') : 'close';
      await api.post('$path/$action', externalViewport);
      externalAttached = visible;
      if (!mounted && visible) await api.post('$path/close');
    } catch (_) {
      externalAttached = false;
    } finally {
      _externalRefreshing = false;
    }
  }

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

  Future<void> loadDocument({Map? synced, int? replacingSeed, bool adoptingRemote = false}) async {
    try {
      final rawDraft = !adoptingRemote && synced == null && document == null
          ? await persistence.recoveryDraft.read()
          : null;
      final view = synced == null && document == null && widget.initialCardId == null
          ? await canvasScope.viewport.savedViewport()
          : null;
      if (!mounted) return;
      final data = rawDraft == null ? (synced ?? await widget.load()) as Map : jsonDecode(rawDraft) as Map;
      if (!mounted) return;
      if (synced == null) unawaited(_recordVisit());
      if (replacingSeed != null) {
        if (document?.edit != replacingSeed ||
            canvasScope.input.contacts.active ||
            canvasScope.edits.textCard != null) {
          return;
        }
      } else if (synced != null && canvasScope.edits.editingCanvas) {
        return;
      }
      final d = StudyDocument.fromJson(data);
      if (adoptingRemote) {
        try {
          await persistence.recoveryDraft.clear();
        } catch (_) {
          d.dispose();
          rethrow;
        }
        if (!mounted) {
          d.dispose();
          return;
        }
        persistence.remoteDocument = null;
        persistence.remotePending = false;
      }
      if (document case final previous?) {
        d.camera = previous.camera;
        d.zoom = previous.zoom;
      } else if (view case (final camera, final zoom)) {
        d.camera = camera;
        d.zoom = zoom;
      }
      final previous = document;
      if (previous != null) {
        d.inheritUndo(previous, keepSnapshots: canvasScope.desk.changingDraft != null && !adoptingRemote);
        previous.dispose();
      }
      canvasScope.viewport.motion.interrupt();
      canvasScope.viewport.visibility.reset();
      canvasScope.evidence.bookmarks.clear();
      canvasScope.reader.readerEvidence.value = null;
      canvasScope.evidence.evidenceFocus.value = canvasScope.evidence.locatedEvidence = null;
      final oldControllers = canvasScope.reader.markdownScroll.values.toList();
      canvasScope.reader.markdownScroll.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final controller in oldControllers) {
          controller.dispose();
        }
      });
      canvasScope.edits.attach(d);
      canvasScope.viewport.motion.syncZoom(d);
      if (previous == null) unawaited(canvasScope.desk.restoreFolderUndo());
      final restoring = rawDraft != null;
      persistence.recoveryBaseRead = restoring ? RecoveryBaseRead.reopenedDraft : null;
      if (restoring) d.edit = 1;
      canvasScope.reader.focusedMaterial = d.cards
          .where((c) => c.id == canvasScope.reader.focusedMaterial?.id)
          .firstOrNull;
      canvasScope.reader.returnToMaterial = d.cards
          .where((c) => c.id == canvasScope.reader.returnToMaterial?.id)
          .firstOrNull;
      canvasScope.drawer.adoptThreads(d);
      d.addListener(changed);
      persistence.savedEdit = restoring ? 0 : d.edit;
      initialMaterialsEdit = null;
      if (!restoring && !widget.standalone) unawaited(canvasScope.drawer.refreshLinkedNotes(d));
      if (!restoring &&
          widget.seedLessonMaterials &&
          synced == null &&
          d.revision == 0 &&
          d.baseHash.isEmpty) {
        unawaited(canvasScope.transfer.seedLessonMaterials(d));
      }
      if (!restoring && !_initialFilesImported && widget.initialFiles.isNotEmpty) {
        _initialFilesImported = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && document == d) {
            unawaited(canvasScope.transfer.import(dropped: widget.initialFiles));
          }
        });
      }
      final initial = widget.initialCardId;
      if (initial != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || document != d) return;
          canvasScope.transfer.showExportTarget(initial);
          widget.onInitialCardShown?.call();
        });
      }
      update(() {
        persistence.loadError = null;
        status = restoring ? l10n.studyPendingSave : l10n.studySaved;
      });
      if (restoring) unawaited(canvasScope.mount.flush(commitEditor: false));
    } catch (e) {
      if (adoptingRemote) {
        showSaveError(e);
      } else if (mounted) {
        update(() => persistence.loadError = e);
      }
    }
  }

  Future<void> refreshFromSync({bool refreshNotes = false}) async {
    if (persistence.refreshing ||
        !mounted ||
        canvasScope.edits.editingCanvas ||
        canvasScope.input.contacts.active) {
      return;
    }
    persistence.refreshing = true;
    try {
      final d = document;
      if (d == null) return;
      final path = '${widget.canvasPath}/document';
      final remote =
          (d.inkPointCount >= 50000 && d.baseHash.isNotEmpty
                  ? await widget.api.get(path, {'known': d.baseHash})
                  : await widget.load())
              as Map;
      if (!mounted || document != d || canvasScope.edits.editingCanvas || canvasScope.input.contacts.active) {
        return;
      }
      if ((remote['base_hash'] as String? ?? '') == d.baseHash) {
        if (!widget.standalone && !canvasScope.edits.editingCanvas && refreshNotes) {
          await canvasScope.drawer.refreshLinkedNotes(d);
        }
        return;
      }
      await loadDocument(synced: remote);
    } catch (_) {
    } finally {
      persistence.refreshing = false;
    }
  }

  Future<void> resolveRemote(bool keepLocal) async {
    final remote = persistence.remoteDocument;
    final local = document;
    if (remote == null ||
        local == null ||
        !persistence.remotePending ||
        persistence.adoptingRemote ||
        persistence.keepingLocal) {
      return;
    }
    if (keepLocal) {
      persistence.keepingLocal = true;
      unawaited(checkpointRecoveryDraft(local));
      local.revision = (remote['revision'] as num).toInt();
      local.baseHash = remote['base_hash'] as String? ?? '';
      persistence.remotePending = false;
      var saved = false;
      try {
        saved = await canvasScope.mount.flush();
      } catch (error) {
        showSaveError(error);
      } finally {
        persistence.keepingLocal = false;
      }
      if (!saved) {
        persistence.remotePending = true;
        if (!disposed && identical(document, local)) {
          await checkpointRecoveryDraft(local);
        }
        return;
      }
      persistence.remoteDocument = null;
      if (mounted) update(() {});
    } else {
      persistence.adoptingRemote = true;
      try {
        await loadDocument(adoptingRemote: true);
      } finally {
        persistence.adoptingRemote = false;
        if (mounted && persistence.remotePending && identical(document, local)) {
          unawaited(checkpointRecoveryDraft(local));
        }
      }
    }
  }

  Future<bool> checkpointRecoveryDraft(StudyDocument d) async {
    if (persistence.adoptingRemote) return false;
    try {
      await persistence.recoveryDraft.checkpoint(d);
      return true;
    } catch (error) {
      if (_isOpenDocument(d)) showSaveError(error);
      return false;
    }
  }

  void showSaveError(Object error) {
    if (mounted && !disposed) {
      update(() {
        persistence.saveError = error;
        status = l10n.studySaveFailed;
      });
    }
  }

  void changed() {
    if (disposed) return;
    // Undo and canvas operations may replace card instances while preserving IDs.
    final editing = canvasScope.edits.textCard;
    if (editing != null && !canvasScope.edits.newText) {
      canvasScope.edits.textCard = canvasScope.edits.liveTextCard(document!, editing) ?? editing;
    }
    final focused = canvasScope.reader.focusedMaterial;
    if (focused != null && focused.markdownReader) {
      canvasScope.reader.focusedMaterial = canvasScope.edits.liveTextCard(document!, focused);
    }
    if (canvasScope.edits.selectionReady) {
      canvasScope.edits.detail.strokeIds.removeWhere((id) => document!.strokeById(id) == null);
      canvasScope.edits.selection.removeWhere((id) => document!.cardById(id) == null);
      canvasScope.edits.selectionBounds =
          canvasScope.edits.regionSelection ?? canvasScope.edits.boundsOfSelection();
      if (canvasScope.edits.selectionBounds == null && canvasScope.edits.detail.objectId == null) {
        canvasScope.edits.selectionReady = false;
      }
    }
    persistence.scheduleSave(saveWhenIdle);
    canvasScope.scene.invalidateScene();
    status = l10n.studyPendingSave;
    // A transform publishes geometry and controls once, after its commit.
    if (canvasScope.input.drawingPointer == null &&
        !canvasScope.input.erasing &&
        canvasScope.edits.transformSession == null) {
      update(() {});
    }
  }

  void saveWhenIdle() {
    if (canvasScope.input.contacts.active || canvasScope.edits.transformSession != null) {
      persistence.scheduleSave(saveWhenIdle);
    } else {
      unawaited(canvasScope.mount.flush(commitEditor: false));
    }
  }

  Future<bool> flushCanvas({bool commitEditor = true, bool allowLocalRecovery = false}) async {
    if (persistence.adoptingRemote || disposed) return false;
    if (commitEditor && !await canvasScope.edits.saveText()) return false;
    if (canvasScope.edits.selectionTransform.transformSession != null) return false;
    persistence.cancelSave();
    for (final key in canvasScope.reader.pdfBodies.values.toList()) {
      if (!(await key.currentState?.flush() ?? true)) return false;
    }
    if (!await canvasScope.reader.papers.flushIdle()) return false;
    while (persistence.saving != null) {
      final current = persistence.saving!;
      final saved = await current;
      if (identical(persistence.saving, current)) persistence.saving = null;
      if (!saved && !persistence.remotePending) {
        return allowLocalRecovery && await _checkpointBeforeLeaving();
      }
    }
    final d = document;
    if (persistence.adoptingRemote || disposed) return false;
    if (persistence.remotePending) {
      if (d != null) await checkpointRecoveryDraft(d);
      return false;
    }
    if (d == null || d.edit == persistence.savedEdit) return true;
    final future = _saveLoop(d);
    persistence.saving = future;
    try {
      return await future || (allowLocalRecovery && await _checkpointBeforeLeaving());
    } finally {
      if (identical(persistence.saving, future)) persistence.saving = null;
    }
  }

  Future<bool> _checkpointBeforeLeaving() async {
    final d = document;
    if (d == null) return false;
    bool canLeave() =>
        _isOpenDocument(d) &&
        !persistence.adoptingRemote &&
        !persistence.remotePending &&
        persistence.recoveryBaseRead != RecoveryBaseRead.rejectedSave;
    while (canLeave()) {
      if (d.edit == persistence.savedEdit) return true;
      if (!hasUnsavedEdits) return false;
      final edit = d.edit;
      if (!await checkpointRecoveryDraft(d)) return false;
      if (canLeave() && d.edit == edit) return true;
    }
    return false;
  }

  bool _isOpenDocument(StudyDocument d) => mounted && !disposed && identical(document, d);

  Future<StudyRecoveryBase> _compareRecoveryBase(StudyDocument d, Map remote) async {
    final current = StudyDocument.fromJson(remote);
    try {
      final edit = d.edit;
      final match = await persistence.recoveryDraft.compare(d, current);
      if (!_isOpenDocument(d)) return StudyRecoveryBase.changed;
      persistence.recoveryBaseRead = null;
      persistence.remotePending = match == StudyRecoveryBase.changed;
      persistence.remoteDocument = persistence.remotePending ? remote : null;
      if (match == StudyRecoveryBase.alreadySaved) {
        d.revision = current.revision;
        d.baseHash = current.baseHash;
        d.formatVersion = math.max(d.formatVersion, current.formatVersion);
        persistence.savedEdit = edit;
      }
      return match;
    } finally {
      current.dispose();
    }
  }

  Future<void> _saveRevision(StudyDocument d, int edit) async {
    // No results may cross a document replacement or acknowledge later edits.
    final payload = d.saveSnapshot();
    final out = await widget.save(payload) as Map;
    if (!_isOpenDocument(d)) return;
    d.formatVersion = math.max(d.formatVersion, payload['version'] as int);
    d.revision = (out['revision'] as num).toInt();
    d.baseHash = out['base_hash'] as String? ?? '';
    persistence.savedEdit = edit;
  }

  Future<bool> _saveLoop(StudyDocument d) async {
    try {
      if (persistence.recoveryBaseRead != null) {
        final remote = await widget.load() as Map;
        if (!_isOpenDocument(d)) return false;
        final match = await _compareRecoveryBase(d, remote);
        if (!_isOpenDocument(d)) return false;
        if (match == StudyRecoveryBase.changed) {
          update(() => status = l10n.studyPendingSave);
          await checkpointRecoveryDraft(d);
          return false;
        }
      }
      do {
        while (d.edit != persistence.savedEdit) {
          if (!_isOpenDocument(d)) return false;
          final edit = d.edit;
          // The menu reads status when opened. Only an error changes its icon.
          status = l10n.studySaving;
          try {
            await _saveRevision(d, edit);
          } on ApiError catch (e) {
            if (e.status != 409 || !_isOpenDocument(d)) rethrow;
            persistence.recoveryBaseRead = RecoveryBaseRead.rejectedSave;
            final remote = await widget.load() as Map;
            if (!_isOpenDocument(d)) return false;
            if (edit == initialMaterialsEdit) {
              // A first-open layout may race a newer canvas from another device.
              await loadDocument(synced: remote, replacingSeed: edit);
              if (!identical(document, d)) return true;
              if (!_isOpenDocument(d)) return false;
            }
            final match = await _compareRecoveryBase(d, remote);
            if (!_isOpenDocument(d)) return false;
            if (match == StudyRecoveryBase.alreadySaved) {
              continue;
            }
            rethrow;
          }
        }
        if (!_isOpenDocument(d)) return false;
        await persistence.recoveryDraft.clear();
        if (!_isOpenDocument(d)) return false;
      } while (d.edit != persistence.savedEdit);
      status = l10n.studySaved;
      if (persistence.saveError != null) update(() => persistence.saveError = null);
      return true;
    } catch (e) {
      if (!_isOpenDocument(d)) return false;
      showSaveError(e);
      if (hasUnsavedEdits) {
        await checkpointRecoveryDraft(d);
      }
      return false;
    }
  }

  Future<void> exportRecovery() async {
    final current = document;
    if (current == null) return;
    try {
      final saved = await canvasScope.transfer.saveCanvasText(
        UnsavedDraft.capture(current).json,
        name: '学习画布-${widget.notebookId ?? widget.ctl.lectureId}.json',
        mime: 'application/json',
      );
      if (saved && mounted) toast(l10n.studyRecoverySaved, kind: ToastKind.success);
    } catch (e) {
      if (mounted) toast(l10n.studyExportError('$e'), kind: ToastKind.error);
    }
  }
}

class _CanvasPersistence {
  _CanvasPersistence(String key, Api api) : recoveryDraft = StudyRecoveryDraft(key, api.encodeCanvasText);
  Object? loadError, saveError;
  Timer? _saveTimer;
  Timer? syncCheck;
  StreamSubscription? syncSubscription;
  bool remotePending = false, refreshing = false;
  Map? remoteDocument;
  bool adoptingRemote = false, keepingLocal = false;
  RecoveryBaseRead? recoveryBaseRead;
  final StudyRecoveryDraft recoveryDraft;
  Future<bool>? saving;
  int savedEdit = 0;

  void scheduleSave(VoidCallback save, {Duration delay = const Duration(seconds: 1)}) {
    cancelSave();
    _saveTimer = Timer(delay, save);
  }

  void cancelSave() => _saveTimer?.cancel();
}
