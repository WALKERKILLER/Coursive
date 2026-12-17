part of 'study_canvas.dart';

extension _CanvasStorage on StudyCanvasState {
  Map<String, Object>? get _externalViewport {
    if (document == null) return null;
    final rect = _visibleWorld;
    if (rect.isEmpty || !rect.isFinite) return null;
    return {'viewport': [rect.left, rect.top, rect.width, rect.height]};
  }

  Future<void> _touchExternalDesk() async {
    if (!(Platform.isMacOS || Platform.isWindows || Platform.isLinux) ||
        !mounted ||
        _externalRefreshing ||
        document == null) {
      return;
    }
    final visible = ModalRoute.of(context)?.isCurrent != false;
    if (!visible && !_externalAttached) return;
    final path = '$_deskPath/focus/$_externalView', api = widget.api;
    _externalRefreshing = true;
    try {
      final action = visible ? (_externalAttached ? 'renew' : 'open') : 'close';
      await api.post('$path/$action', _externalViewport);
      _externalAttached = visible;
      if (!mounted && visible) await api.post('$path/close');
    } catch (_) {
      _externalAttached = false;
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
      await widget.api.post(
        '/api/recent/canvases/$kind/${Uri.encodeComponent(id)}',
      );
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
          ? await _storage.recoveryDraft.read()
          : null;
      final view =
          synced == null && document == null && widget.initialCardId == null
          ? await _savedViewport()
          : null;
      if (!mounted) return;
      final data = rawDraft == null
          ? (synced ?? await widget.load()) as Map
          : jsonDecode(rawDraft) as Map;
      if (!mounted) return;
      if (synced == null) unawaited(_recordVisit());
      if (replacingSeed != null) {
        if (document?.edit != replacingSeed ||
            _contacts.active ||
            _textCard != null) {
          return;
        }
      } else if (synced != null && _editingCanvas) {
        return;
      }
      final d = StudyDocument.fromJson(data);
      if (adoptingRemote) {
        try {
          await _storage.recoveryDraft.clear();
        } catch (_) {
          d.dispose();
          rethrow;
        }
        if (!mounted) {
          d.dispose();
          return;
        }
        _storage.remoteDocument = null;
        _storage.remotePending = false;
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
        d.inheritUndo(previous, keepSnapshots: _changingDraft != null && !adoptingRemote);
        previous.dispose();
      }
      _motion.interrupt();
      _visibility.reset();
      _bookmarks.clear();
      _readerEvidence.value = null;
      _evidenceFocus.value = _locatedEvidence = null;
      final oldControllers = _markdownScroll.values.toList();
      _markdownScroll.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final controller in oldControllers) {
          controller.dispose();
        }
      });
      document = d;
      _motion.syncZoom(d);
      if (previous == null) unawaited(_restoreFolderUndo());
      final restoring = rawDraft != null;
      _storage.recoveryBaseRead = restoring
          ? _RecoveryBaseRead.reopenedDraft
          : null;
      if (restoring) d.edit = 1;
      _focusedMaterial = d.cards
          .where((c) => c.id == _focusedMaterial?.id)
          .firstOrNull;
      _returnToMaterial = d.cards
          .where((c) => c.id == _returnToMaterial?.id)
          .firstOrNull;
      _adoptThreads(d);
      d.addListener(_changed);
      _storage.savedEdit = restoring ? 0 : d.edit;
      _initialMaterialsEdit = null;
      if (!restoring && !widget.standalone) unawaited(_refreshLinkedNotes(d));
      if (!restoring &&
          widget.seedLessonMaterials &&
          synced == null &&
          d.revision == 0 &&
          d.baseHash.isEmpty) {
        unawaited(_seedLessonMaterials(d));
      }
      if (!restoring &&
          !_initialFilesImported &&
          widget.initialFiles.isNotEmpty) {
        _initialFilesImported = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && document == d) {
            unawaited(_import(dropped: widget.initialFiles));
          }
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
      _update(() {
        _storage.loadError = null;
        _status = restoring ? l10n.studyPendingSave : l10n.studySaved;
      });
      if (restoring) unawaited(flush(commitEditor: false));
    } catch (e) {
      if (adoptingRemote) {
        _showSaveError(e);
      } else if (mounted) {
        _update(() => _storage.loadError = e);
      }
    }
  }

  Future<void> _refreshFromSync({bool refreshNotes = false}) async {
    if (_storage.refreshing ||
        !mounted ||
        _editingCanvas ||
        _contacts.active) {
      return;
    }
    _storage.refreshing = true;
    try {
      final d = document;
      if (d == null) return;
      final path = widget.standalone
          ? '${widget.api.notebookCanvasPath(widget.notebookId!)}/document'
          : '${widget.api.lectureCanvasPath(widget.workspaceId)}/document';
      final remote =
          (d.inkPointCount >= 50000 && d.baseHash.isNotEmpty
                  ? await widget.api.get(path, {'known': d.baseHash})
                  : await widget.load())
              as Map;
      if (!mounted ||
          document != d ||
          _editingCanvas ||
          _contacts.active) {
        return;
      }
      if ((remote['base_hash'] as String? ?? '') == d.baseHash) {
        if (!widget.standalone && !_editingCanvas && refreshNotes) {
          await _refreshLinkedNotes(d);
        }
        return;
      }
      await _load(synced: remote);
    } catch (_) {
    } finally {
      _storage.refreshing = false;
    }
  }

  Future<void> _resolveRemote(bool keepLocal) async {
    final remote = _storage.remoteDocument;
    final local = document;
    if (remote == null ||
        local == null ||
        !_storage.remotePending ||
        _storage.adoptingRemote ||
        _storage.keepingLocal) {
      return;
    }
    if (keepLocal) {
      _storage.keepingLocal = true;
      unawaited(_checkpointRecoveryDraft(local));
      local.revision = (remote['revision'] as num).toInt();
      local.baseHash = remote['base_hash'] as String? ?? '';
      _storage.remotePending = false;
      var saved = false;
      try {
        saved = await flush();
      } catch (error) {
        _showSaveError(error);
      } finally {
        _storage.keepingLocal = false;
      }
      if (!saved) {
        _storage.remotePending = true;
        if (!_disposed && identical(document, local)) {
          await _checkpointRecoveryDraft(local);
        }
        return;
      }
      _storage.remoteDocument = null;
      if (mounted) _update(() {});
    } else {
      _storage.adoptingRemote = true;
      try {
        await _load(adoptingRemote: true);
      } finally {
        _storage.adoptingRemote = false;
        if (mounted && _storage.remotePending && identical(document, local)) {
          unawaited(_checkpointRecoveryDraft(local));
        }
      }
    }
  }

  Future<bool> _checkpointRecoveryDraft(StudyDocument d) async {
    if (_storage.adoptingRemote) return false;
    try {
      await _storage.recoveryDraft.checkpoint(d);
      return true;
    } catch (error) {
      if (_isOpenDocument(d)) _showSaveError(error);
      return false;
    }
  }

  void _showSaveError(Object error) {
    if (mounted && !_disposed) {
      _update(() {
        _storage.saveError = error;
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
      _detail.strokeIds.removeWhere((id) => document!.strokeById(id) == null);
      _selection.removeWhere((id) => document!.cardById(id) == null);
      _selectionBounds = _regionSelection ?? _boundsOfSelection();
      if (_selectionBounds == null && _detail.objectId == null) {
        _selectionReady = false;
      }
    }
    _storage.scheduleSave(_saveWhenIdle);
    _scene.value++;
    _status = l10n.studyPendingSave;
    // A transform publishes geometry and controls once, after its commit.
    if (_drawingPointer == null && !_erasing && _transformSession == null) {
      _update(() {});
    }
  }

  void _saveWhenIdle() {
    if (_contacts.active || _transformSession != null) {
      _storage.scheduleSave(_saveWhenIdle);
    } else {
      unawaited(flush(commitEditor: false));
    }
  }

  Future<bool> _flushCanvas({
    bool commitEditor = true,
    bool allowLocalRecovery = false,
  }) async {
    if (_storage.adoptingRemote || _disposed) return false;
    if (commitEditor && !await _saveText()) return false;
    if (_transform.transformSession != null) return false;
    _storage.cancelSave();
    for (final key in _pdfBodies.values.toList()) {
      if (!(await key.currentState?.flush() ?? true)) return false;
    }
    if (!await _papers.flushIdle()) return false;
    while (_storage.saving != null) {
      final current = _storage.saving!;
      final saved = await current;
      if (identical(_storage.saving, current)) _storage.saving = null;
      if (!saved && !_storage.remotePending) {
        return allowLocalRecovery && await _checkpointBeforeLeaving();
      }
    }
    final d = document;
    if (_storage.adoptingRemote || _disposed) return false;
    if (_storage.remotePending) {
      if (d != null) await _checkpointRecoveryDraft(d);
      return false;
    }
    if (d == null || d.edit == _storage.savedEdit) return true;
    final future = _saveLoop(d);
    _storage.saving = future;
    try {
      return await future ||
          (allowLocalRecovery && await _checkpointBeforeLeaving());
    } finally {
      if (identical(_storage.saving, future)) _storage.saving = null;
    }
  }

  Future<bool> _checkpointBeforeLeaving() async {
    final d = document;
    if (d == null) return false;
    bool canLeave() =>
        _isOpenDocument(d) &&
        !_storage.adoptingRemote &&
        !_storage.remotePending &&
        _storage.recoveryBaseRead != _RecoveryBaseRead.rejectedSave;
    while (canLeave()) {
      if (d.edit == _storage.savedEdit) return true;
      if (!_hasUnsavedEdits) return false;
      final edit = d.edit;
      if (!await _checkpointRecoveryDraft(d)) return false;
      if (canLeave() && d.edit == edit) return true;
    }
    return false;
  }

  bool _isOpenDocument(StudyDocument d) =>
      mounted && !_disposed && identical(document, d);

  Future<StudyRecoveryBase> _compareRecoveryBase(StudyDocument d, Map remote) async {
    final current = StudyDocument.fromJson(remote);
    try {
      final edit = d.edit;
      final match = await _storage.recoveryDraft.compare(d, current);
      if (!_isOpenDocument(d)) return StudyRecoveryBase.changed;
      _storage.recoveryBaseRead = null;
      _storage.remotePending = match == StudyRecoveryBase.changed;
      _storage.remoteDocument = _storage.remotePending ? remote : null;
      if (match == StudyRecoveryBase.alreadySaved) {
        d.revision = current.revision;
        d.baseHash = current.baseHash;
        d.formatVersion = math.max(d.formatVersion, current.formatVersion);
        _storage.savedEdit = edit;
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
    _storage.savedEdit = edit;
  }

  Future<bool> _saveLoop(StudyDocument d) async {
    try {
      if (_storage.recoveryBaseRead != null) {
        final remote = await widget.load() as Map;
        if (!_isOpenDocument(d)) return false;
        final match = await _compareRecoveryBase(d, remote);
        if (!_isOpenDocument(d)) return false;
        if (match == StudyRecoveryBase.changed) {
          _update(() => _status = l10n.studyPendingSave);
          await _checkpointRecoveryDraft(d);
          return false;
        }
      }
      do {
        while (d.edit != _storage.savedEdit) {
          if (!_isOpenDocument(d)) return false;
          final edit = d.edit;
          // The menu reads status when opened. Only an error changes its icon.
          _status = l10n.studySaving;
          try {
            await _saveRevision(d, edit);
          } on ApiError catch (e) {
            if (e.status != 409 || !_isOpenDocument(d)) rethrow;
            _storage.recoveryBaseRead = _RecoveryBaseRead.rejectedSave;
            final remote = await widget.load() as Map;
            if (!_isOpenDocument(d)) return false;
            if (edit == _initialMaterialsEdit) {
              // A first-open layout may race a newer canvas from another device.
              await _load(synced: remote, replacingSeed: edit);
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
        await _storage.recoveryDraft.clear();
        if (!_isOpenDocument(d)) return false;
      } while (d.edit != _storage.savedEdit);
      _status = l10n.studySaved;
      if (_storage.saveError != null) _update(() => _storage.saveError = null);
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

  Future<void> _exportRecovery() async {
    final current = document;
    if (current == null) return;
    try {
      final saved = await _saveCanvasText(
        await widget.api.encodeCanvasText(current.saveSnapshot(includeView: true)),
        name: '学习画布-${widget.notebookId ?? widget.ctl.lectureId}.json',
        mime: 'application/json',
      );
      if (saved && mounted) _toast(l10n.studyRecoverySaved, kind: ToastKind.success);
    } catch (e) {
      if (mounted) _toast(l10n.studyExportError('$e'), kind: ToastKind.error);
    }
  }
}

class _CanvasPersistence {
  _CanvasPersistence(String key, Api api)
      : recoveryDraft = StudyRecoveryDraft(key, api.encodeCanvasText);
  Object? loadError, saveError;
  Timer? _saveTimer;
  Timer? syncCheck;
  StreamSubscription? syncSubscription;
  bool remotePending = false, refreshing = false;
  Map? remoteDocument;
  bool adoptingRemote = false, keepingLocal = false;
  _RecoveryBaseRead? recoveryBaseRead;
  final StudyRecoveryDraft recoveryDraft;
  Future<bool>? saving;
  int savedEdit = 0;

  void scheduleSave(VoidCallback save, {Duration delay = const Duration(seconds: 1)}) {
    cancelSave();
    _saveTimer = Timer(delay, save);
  }

  void cancelSave() => _saveTimer?.cancel();
}
