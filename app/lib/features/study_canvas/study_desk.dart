part of 'study_canvas.dart';

String _deskDraftOrigin(Map draft) => switch (draft['origin']) {
  'built_in' => l10n.botDefaultName,
  'external' => l10n.deskOriginExternal,
  _ => l10n.deskOriginUnknown,
};

/// Who proposed a decided draft, what became of it and when.
String _deskDecisionLabel(Map draft) {
  final decision = draft['decision'] as Map;
  final at = (decision['at'] as num? ?? 0).toInt();
  final kept = (decision['retained'] as List? ?? []).length;
  return [
    _deskDraftOrigin(draft),
    if (decision['state'] == 'accepted') l10n.deskApplied,
    if (decision['state'] == 'undone')
      kept == 0 ? l10n.commonUndone : l10n.deskUndoneKept(kept),
    if (at > 0 && decision['state'] != 'pending')
      fmtRelative(DateTime.fromMillisecondsSinceEpoch(at * 1000)),
  ].join(' · ');
}

extension _StudyDesk on StudyCanvasState {
  String get _deskKind => widget.standalone ? 'notebook' : 'lecture';
  String get _deskPath => '/api/desk/$_deskKind/${widget.workspaceId}';
  String get _deskRunPref => 'desk-task:$_deskPath';

  Map? get _activeDeskDraft => _deskDrafts
      .where(
        (d) => d['id'] == _deskPreview && d['decision']?['state'] == 'pending',
      )
      .firstOrNull;

  Future<void> _manageDeskSessions() async {
    final canvas = _canvasId;
    try {
      final sessions = await widget.api.get('/api/desk-bridge/sessions', {'canvas_id': canvas}) as List;
      if (!mounted || canvas != _canvasId) return;
      final id = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(l10n.bridgeSessions),
          children: [
            if (sessions.isEmpty)
              Padding(padding: const EdgeInsets.all(24), child: Text(l10n.bridgeSessionsEmpty)),
            if (sessions.isNotEmpty)
              Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: Text(l10n.deskTrustRevoke)),
            for (final session in sessions)
              ListTile(
                title: Text(session['caller'] as String),
                trailing: TextButton(
                  onPressed: () => Navigator.pop(ctx, session['id'] as String),
                  child: Text(l10n.bridgeRevoke),
                ),
              ),
            Align(alignment: Alignment.centerRight, child: TextButton(
              onPressed: () => Navigator.pop(ctx), child: Text(l10n.commonClose),
            )),
          ],
        ),
      );
      if (!mounted || id == null) return;
      await widget.api.delete('/api/desk-bridge/sessions/${Uri.encodeComponent(id)}');
      if (mounted) _toast(l10n.bridgeRevoked);
    } catch (error) {
      if (mounted) _toast('$error', kind: ToastKind.error);
    }
  }

  Future<void> _restoreDesk() async {
    await _loadDeskDrafts();
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || _deskRun != null) return;
    final (task, prompt, recoverUntil) = _savedDeskTask(prefs, _deskRunPref);
    _deskRetry = prompt;
    if (task != null) _trackDesk(task, recoverUntil: recoverUntil);
  }

  (String?, String?, int?) _savedDeskTask(SharedPreferences prefs, String key) {
    final saved = prefs.getString(key);
    if (saved == null || !saved.startsWith('{')) return (saved, null, null);
    try {
      final record = jsonDecode(saved);
      if (record is! Map) return (null, null, null);
      final task = record['task'], prompt = record['prompt'];
      final until = record['recoverUntil'];
      return (task is String ? task : null, prompt is String ? prompt : null, until is int ? until : null);
    } on FormatException {
      return (null, null, null);
    }
  }

  Future<bool> _loadDeskDrafts() async {
    final generation = ++_deskListGeneration;
    try {
      final list = await widget.api.get('$_deskPath/drafts');
      if (!mounted || generation != _deskListGeneration || list is! List) {
        return false;
      }
      final drafts = list.whereType<Map>().toList();
      if (drafts.isEmpty && _deskDrafts.isEmpty) return true;
      _update(() {
        _deskDrafts = drafts;
        if (_activeDeskDraft == null) {
          _deskPreview =
              drafts
                      .where((d) => d['decision']?['state'] == 'pending')
                      .firstOrNull?['id']
                  as String?;
        }
      });
      return true;
    } catch (_) {
      // Reading the board still works with an older daemon or while offline.
      return false;
    }
  }

  Future<void> _deskChanged(Map event) async {
    if (_changingDraft != null && _changingDraft == event['task']) return;
    await _loadDeskDrafts();
    if (mounted && ['accepted', 'undone'].contains(event['state'])) {
      await _refreshFromSync();
    }
  }

  void _trackDesk(String task, {int? recoverUntil}) {
    _deskPoll?.cancel();
    _update(() => _deskRun = task);
    _deskPoll = Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(_checkDesk(task, recoverUntil)),
    );
    unawaited(_checkDesk(task, recoverUntil));
  }

  Future<void> _checkDesk(String task, int? recoverUntil) async {
    if (_deskChecking || _deskRun != task || !mounted) return;
    _deskChecking = true;
    try {
      final status = await widget.api.get('/agent/desk/runs/$task');
      if (!mounted || _deskRun != task || status['state'] == 'running') return;
      if (!await _loadDeskDrafts() || !mounted || _deskRun != task) return;
      final staged = _deskDrafts.any((v) => v['id'] == task);
      await _finishDesk(task, keepPrompt: !staged && status['state'] == 'failed');
      if (!mounted) return;
      if (staged) {
        _update(() => _deskPreview = task);
      } else {
        final message = '${status['message'] ?? ''}'.trim();
        _toast(message.isEmpty ? l10n.deskFinished : message);
      }
    } on ApiError catch (e) {
      if (recoverUntil != null && DateTime.now().millisecondsSinceEpoch < recoverUntil) return;
      if (e.status == 404 && mounted && _deskRun == task &&
          await _loadDeskDrafts() && mounted && _deskRun == task) {
        final staged = _deskDrafts.any((v) => v['id'] == task);
        await _finishDesk(task, keepPrompt: !staged);
      }
    } catch (_) {
      // A suspended tablet can reconnect to the same task on resume.
    } finally {
      _deskChecking = false;
    }
  }

  Future<void> _finishDesk(String task, {bool keepPrompt = false}) async {
    if (!mounted || _deskRun != task) return;
    _deskPoll?.cancel();
    final path = _deskPath, pref = _deskRunPref;
    final api = widget.api;
    final prefs = await SharedPreferences.getInstance();
    if (_savedDeskTask(prefs, pref).$1 == task) {
      if (keepPrompt && _deskRetry != null) {
        await prefs.setString(pref, jsonEncode({'prompt': _deskRetry}));
      } else {
        await prefs.remove(pref);
      }
    }
    try {
      await api.delete('$path/sessions/$task');
    } catch (_) {}
    if (mounted && _deskRun == task) {
      _update(() {
        _deskRun = null;
        if (!keepPrompt) _deskRetry = null;
      });
    }
  }

  Future<void> _startDesk(String prompt) async {
    if (_deskBusy || _deskRun != null) throw StateError(l10n.deskAlreadyRunning);
    _update(() => _deskBusy = true);
    final path = _deskPath, pref = _deskRunPref, api = widget.api;
    String? task;
    var submitted = false;
    // A status lookup can reach the host just before the original POST.
    final recoverUntil = DateTime.now().add(const Duration(seconds: 30)).millisecondsSinceEpoch;
    try {
      if (!await flush() || !mounted) throw StateError(l10n.deskSaveFirst);
      final grant = await api.post('$path/sessions', {});
      task = grant['task'] as String;
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(pref, jsonEncode({'task': task, 'prompt': prompt, 'recoverUntil': recoverUntil}))) {
        throw StateError(l10n.deskSaveFailed);
      }
      submitted = true;
      await api.post('/agent/desk/runs', {
        'key': grant['key'],
        'task': task,
        'assistant': 'pi',
        'prompt': prompt,
      });
      if (mounted) {
        _deskRetry = prompt;
        _trackDesk(task);
      }
    } catch (e) {
      if (submitted && task != null &&
          (e is! ApiError || const {408, 502, 504}.contains(e.status))) {
        // The host may already be running the task. Recover its status or
        // staged draft before returning the instruction to the user for retry.
        if (mounted) {
          _deskRetry = prompt;
          _trackDesk(task, recoverUntil: recoverUntil);
        }
        return;
      }
      if (task != null) {
        final prefs = await SharedPreferences.getInstance();
        if (_savedDeskTask(prefs, pref).$1 == task) {
          await prefs.setString(pref, jsonEncode({'prompt': prompt}));
        }
        try {
          await api.delete('$path/sessions/$task');
        } catch (_) {}
      }
      rethrow;
    } finally {
      if (mounted) _update(() => _deskBusy = false);
    }
  }

  Future<void> _openDesk() async {
    await _loadDeskDrafts();
    if (!mounted) return;
    final run = _deskRun;
    final choice = await showDialog<(String, String)?>(
      context: context,
      builder: (ctx) => _DeskDialog(
        drafts: _deskDrafts,
        retry: _deskRetry,
        running: run != null,
        submit: _startDesk,
        desktop: Platform.isMacOS || Platform.isWindows || Platform.isLinux,
      ),
    );
    if (!mounted) return;
    if (choice == null) return;
    if (choice.$1 == 'close') {
      if (run == null && _deskRun == null && !_deskBusy) {
        final pref = _deskRunPref;
        final prefs = await SharedPreferences.getInstance();
        if (mounted && _deskRun == null && _savedDeskTask(prefs, pref).$1 == null) {
          _deskRetry = null;
          await prefs.remove(pref);
        }
      }
      return;
    }
    final (action, value) = choice;
    if (action == 'preview') {
      _update(() => _deskPreview = value);
      final draft = _activeDeskDraft, d = document;
      if (draft != null && d != null) {
        final region = _DeskLayout(draft, d).bounds;
        if (region != null) {
          final zoom = math
              .min(
                d.zoom,
                math.min(
                  (_viewport.width - 96) / math.max(1, region.width),
                  (_viewport.height - 180) / math.max(1, region.height),
                ),
              )
              .clamp(.08, 4.0)
              .toDouble();
          _flyTo(_viewport.center(Offset.zero) - region.center * zoom, zoom);
        }
      }
    } else if (action == 'undone') {
      await _decideDesk(value, action);
    } else if (action == 'cancel' && run != null) {
      try {
        await widget.api.delete('/agent/desk/runs/$run');
        await _finishDesk(run);
        await _loadDeskDrafts();
      } catch (e) {
        if (mounted) _toast(l10n.deskCancelFailed('$e'), kind: ToastKind.error);
      }
    }
  }

  String _deskContent(StudyDocument d) {
    final data = d.json(includeView: false)
      ..remove('base_hash')
      ..remove('revision')
      ..remove('version');
    return sha256.convert(utf8.encode(jsonEncode(data))).toString();
  }

  Future<void> _restoreFolderUndo() async {
    try {
      final receipts = await widget.api.get('$_deskPath/folder-undo') as List;
      if (mounted) {
        for (final r in receipts.whereType<Map>()) {
          _folderReceipt(r);
        }
      }
    } catch (_) {
      /* Older daemons do not expose folder receipts. */
    }
  }

  void _folderReceipt(Map r) {
    final id = r['request_id'];
    if (id is! String || !mounted || document == null) return;
    final key = 'folder/$id';
    if (r['undone'] == true) {
      _undoneFolderReceipts.add(id);
      _update(() => document?.removeReceiptUndo(key));
      return;
    }
    if (_undoneFolderReceipts.contains(id)) return;
    _update(
      () => document?.addReceiptUndo(key, r['created_at'] as int, () async {
        if (_deskBusy) { _toast(l10n.deskRetryBusy, kind: ToastKind.warning); return; }
        _update(() => _deskBusy = true);
        try {
          final result =
              await widget.api.post('/api/desk-actions/$id/undo') as Map;
          if (!mounted) return;
          if (result['undone'] != true) throw StateError(l10n.deskUndoUnavailable);
          _undoneFolderReceipts.add(id);
          _update(() => document?.removeReceiptUndo(key));
          if ((result['changes'] as List? ?? []).any(
            (c) => c['state'] == 'retained',
          )) {
            _toast(l10n.bridgeRetained, kind: ToastKind.warning);
          }
        } catch (error) {
          if (mounted) {
            _undoneFolderReceipts.add(id);
            _update(() => document?.removeReceiptUndo(key));
            _toast(l10n.deskUndoFailed('$error'), kind: ToastKind.error);
          }
        } finally {
          if (mounted) _update(() => _deskBusy = false);
        }
      }),
    );
  }

  Future<void> _decideDesk(String task, String action) async {
    if (_deskBusy) { _toast(l10n.deskRetryBusy, kind: ToastKind.warning); return; }
    _update(() => _deskBusy = true);
    try {
      if (!await flush() || !mounted) { if (mounted) _toast(l10n.deskSaveFirst, kind: ToastKind.warning); return; }
      _changingDraft = task;
      final before = document;
      final baseline = action == 'accepted' && before != null && before.canUndo
          ? _deskContent(before)
          : null;
      final receipt = await widget.api.post(
        '$_deskPath/drafts/$task/$action',
        {},
      );
      await _refreshFromSync();
      await _loadDeskDrafts();
      if (!mounted) return;
      final kept = (receipt['retained'] as List?)?.length ?? 0;
      if (action == 'accepted') {
        if (baseline != null) _deskBaselines[task] = baseline;
        _update(
          () => document?.addReceiptUndo(
            'draft/$task',
            receipt['history_at'] as int? ??
                DateTime.now().microsecondsSinceEpoch,
            () => _decideDesk(task, 'undone'),
          ),
        );
        unawaited(_drawerSignal('proposal_accepted', task, quiet: true));
      } else if (action == 'undone') {
        final d = document;
        if (d != null) {
          final original = _deskBaselines.remove(task);
          if (kept != 0 || original != null && _deskContent(d) != original) {
            d.discardSnapshotUndo();
          }
          _update(() => d.removeReceiptUndo('draft/$task'));
        }
        _toast(kept == 0 ? l10n.deskUndoDone : l10n.deskUndoneKept(kept));
      }
    } catch (e) {
      if (mounted) {
        if (action == 'undone') { _deskBaselines.remove(task); _update(() => document?.removeReceiptUndo('draft/$task')); }
        _toast(l10n.deskUpdateFailed('$e'), kind: ToastKind.error);
      }
    } finally {
      _changingDraft = null;
      if (mounted) _update(() => _deskBusy = false);
    }
  }

  /// Lights a card while a desk assistant reads it. The host reports each
  /// read; the light fades when no read follows for a few seconds.
  void _deskRead(Map event) {
    final card = event['card'];
    if (card is! String) return;
    _deskReadTimers.remove(card)?.cancel();
    _update(() => _deskReading[card] = _deskDraftOrigin(event));
    _deskReadTimers[card] = Timer(const Duration(seconds: 6), () {
      _deskReadTimers.remove(card);
      if (mounted) _update(() => _deskReading.remove(card));
    });
  }

  Widget _deskReadingOverlay(StudyDocument doc) => Positioned.fill(
    child: IgnorePointer(
      child: AnimatedBuilder(
        animation: _camera,
        builder: (context, _) {
          final cs = Theme.of(context).colorScheme;
          return Stack(
            children: [
              for (final MapEntry(key: id, value: reader) in _deskReading.entries)
                if (doc.cards
                        .where((c) => c.id == id && c.onCanvas && doc.visible(c.layer))
                        .firstOrNull
                    case final c?)
                  Positioned(
                    left: doc.camera.dx + c.rect.left * doc.zoom,
                    top: doc.camera.dy + c.rect.top * doc.zoom,
                    width: c.rect.width * doc.zoom,
                    height: c.rect.height * doc.zoom,
                    child: Transform.rotate(
                      angle: c.rotation,
                      child: ReadingGlow(
                        active: true,
                        radius: Corners.md,
                        child: Align(
                          alignment: Alignment.topRight,
                          child: Material(
                            color: cs.secondaryContainer,
                            borderRadius: BorderRadius.circular(Corners.xs),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: Space.sm,
                                vertical: Space.xxs,
                              ),
                              child: Text(
                                l10n.deskReading(reader),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
            ],
          );
        },
      ),
    ),
  );

  Widget _deskOverlay(Map draft, StudyDocument doc) {
    final layout = _DeskLayout(draft, doc);
    return Positioned.fill(
      child: AnimatedBuilder(
        animation: _camera,
        builder: (context, _) {
          final colors = Theme.of(context).colorScheme;
          final region = layout.bounds;
          if (region == null) return const SizedBox.shrink();
          final point = doc.camera + region.topCenter * doc.zoom;
          const reviewWidth = 306.0;
          final width = math.min(
            reviewWidth,
            math.max(1.0, _viewport.width - 8),
          );
          final left = (point.dx - width / 2).clamp(
            4.0,
            math.max(4.0, _viewport.width - width - 4),
          );
          final top = (point.dy - 48).clamp(
            math.min(74.0, _viewport.height / 3),
            math.max(78.0, _viewport.height - 99),
          );
          return Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _DeskPreviewPainter(
                      layout,
                      doc.camera,
                      doc.zoom,
                      colors.primary,
                      colors.surface,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: left.toDouble(),
                top: top.toDouble(),
                width: width,
                child: Material(
                  key: _draftBarKey,
                  color: colors.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(20),
                  elevation: 2,
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Tooltip(
                        message: '${draft['title']}',
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            l10n.deskChangeCount(_deskDraftOrigin(draft), (draft['operations'] as List).length),
                            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              color: draft['origin'] == 'external' ? colors.primary : null,
                            ),
                          ),
                        ),
                      ),
                      if ((draft['operations'] as List).any((op) => op['format'] != null || op['op'] == 'add_material_card' || op['op'] == 'add_lecture_card'))
                        IconButton(tooltip: l10n.bridgeDraftPreview,icon: const Icon(Icons.preview_outlined),onPressed: () => _previewRichDesk(draft)),
                      TextButton(
                        onPressed: _deskBusy
                            ? null
                            : () => _decideDesk(draft['id'], 'accepted'),
                        child: Text(l10n.deskAcceptAll),
                      ),
                      TextButton(
                        onPressed: _deskBusy
                            ? null
                            : () => _decideDesk(draft['id'], 'discarded'),
                        child: Text(l10n.deskDiscard),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DeskDialog extends StatefulWidget {
  const _DeskDialog({
    required this.drafts,
    required this.retry,
    required this.running,
    required this.desktop,
    required this.submit,
  });
  final List<Map> drafts;
  final String? retry;
  final bool running, desktop;
  final Future<void> Function(String prompt) submit;
  @override
  State<_DeskDialog> createState() => _DeskDialogState();
}

class _DeskDialogState extends State<_DeskDialog> {
  late final TextEditingController input;
  String get prompt => input.text.trim();
  final focus = FocusNode();
  String? notice;
  bool sending = false;
  @override
  void initState() {
    super.initState();
    input = TextEditingController(text: widget.retry);
  }

  Future<void> generate() async {
    if (prompt.isEmpty || sending) return;
    setState(() {
      sending = true;
      notice = null;
    });
    try {
      await widget.submit(prompt);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        notice = l10n.deskStartFailed('$e');
        sending = false;
      });
    }
  }

  @override
  void dispose() {
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.running ? l10n.deskOrganizing : l10n.deskOrganize),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final d in widget.drafts)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${d['title']}'),
                subtitle: Text(_deskDecisionLabel(d)),
                trailing: Text(switch (d['decision']['state']) {
                  'accepted' => l10n.commonUndo,
                  'undone' => l10n.commonUndone,
                  _ => l10n.deskViewDraft,
                }),
                enabled: d['decision']['state'] != 'undone',
                onTap: () => Navigator.pop(context, (
                  d['decision']['state'] == 'accepted' ? 'undone' : 'preview',
                  d['id'] as String,
                )),
              ),
            if (!widget.running) ...[
              TextField(
                controller: input,
                focusNode: focus,
                autofocus: widget.desktop,
                minLines: 2,
                maxLines: 5,
                maxLength: 8000,
                decoration: InputDecoration(
                  hintText: l10n.deskPrompt,
                  counterText: '',
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (notice != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    notice!,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
            ] else
              Text(l10n.deskRunningHelp),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: sending ? null : () => Navigator.pop(context, ('close', '')),
        child: Text(l10n.commonClose),
      ),
      if (widget.running)
        TextButton(
          onPressed: () => Navigator.pop(context, ('cancel', '')),
          child: Text(l10n.deskStop),
        )
      else
        FilledButton(
          onPressed: prompt.isEmpty || sending ? null : generate,
          child: Text(l10n.deskGenerate),
        ),
    ],
  );
}

class _DeskLayout {
  _DeskLayout(Map draft, StudyDocument doc) {
    final rects = {for (final c in doc.cards) c.id: c.rect};
    final ops = (draft['operations'] as List).whereType<Map>();
    for (final op in ops.where((o) => o['op'] != 'connect')) {
      final old = rects[op['id']], x = op['x'], y = op['y'];
      if (x is! num || y is! num) continue;
      final rect =
          Offset(x.toDouble(), y.toDouble()) &
          (old?.size ?? Size((op['initial_width'] as num? ?? 360).toDouble(), (op['initial_height'] as num? ?? 180).toDouble()));
      final move = op['op'] == 'move';
      final name = move
          ? doc.cards.where((c) => c.id == op['id']).firstOrNull?.title
          : op['title'];
      final title = move ? l10n.deskMoveCard('${name ?? l10n.coursesViewCards}') : '${name ?? ''}';
      final body = move ? '' : (op['text'] as String? ?? '').trim();
      cards.add((rect, title, body));
      rects[op['id'] as String] = rect;
      if (old != null) lines.add((old.center, rect.center));
      include(rect);
    }
    Offset endpoint(Rect rect, Object? side, String id) {
      final edge = StudyCardEdge.values.where((edge) => edge.name == side).firstOrNull;
      if (edge == null) return rect.center;
      final card = doc.cards.where((card) => card.id == id).firstOrNull;
      if (card != null) {
        return StudyCardTransform(card).edgeCenter(edge) + rect.topLeft - card.rect.topLeft;
      }
      return switch (edge) {
        StudyCardEdge.top => rect.topCenter,
        StudyCardEdge.right => rect.centerRight,
        StudyCardEdge.bottom => rect.bottomCenter,
        StudyCardEdge.left => rect.centerLeft,
      };
    }
    for (final op in ops.where((o) => o['op'] == 'connect')) {
      final a = rects[op['from']], b = rects[op['to']];
      if (a != null && b != null) {
        final from = endpoint(a, op['from_edge'], op['from'] as String);
        final to = endpoint(b, op['to_edge'], op['to'] as String);
        lines.add((from, to));
        if (cards.isEmpty) include(Rect.fromPoints(from, to));
      }
    }
  }
  Rect? bounds;
  final cards = <(Rect, String, String)>[];
  final lines = <(Offset, Offset)>[];
  void include(Rect r) => bounds = bounds?.expandToInclude(r) ?? r;
}

class _DeskPreviewPainter extends CustomPainter {
  _DeskPreviewPainter(
    this.layout,
    this.camera,
    this.zoom,
    this.color,
    this.surface,
  );
  final _DeskLayout layout;
  final Offset camera;
  final double zoom;
  final Color color, surface;
  @override
  void paint(Canvas canvas, Size size) {
    final border = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final fill = Paint()
      ..color = Color.alphaBlend(color.withValues(alpha: .08), surface);
    for (final (a, b) in layout.lines) {
      final start = camera + a * zoom,
          end = camera + b * zoom,
          delta = end - start;
      canvas.drawLine(start, end, border);
      if (delta.distance < 14) continue;
      final v = delta / delta.distance;
      final normal = Offset(-v.dy, v.dx);
      canvas.drawLine(end, end - v * 10 + normal * 4, border);
      canvas.drawLine(end, end - v * 10 - normal * 4, border);
    }
    for (final (r, title, body) in layout.cards) {
      final rect = Rect.fromPoints(
        camera + r.topLeft * zoom,
        camera + r.bottomRight * zoom,
      );
      if (!rect.overlaps(Offset.zero & size)) continue;
      final box = RRect.fromRectAndRadius(rect, const Radius.circular(10));
      canvas.drawRRect(box, fill);
      canvas.drawRRect(box, border);
      if (rect.width < 36 || rect.height < 25) continue;
      final t = TextPainter(
        text: TextSpan(
          text: title,
          style: TextStyle(
            color: color,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: rect.width - 16);
      t.paint(canvas, rect.topLeft + const Offset(8, 5));
      final textTop = t.height + 10;
      t.dispose();
      final lines = ((rect.height - textTop - 8) / 18).floor().clamp(0, 5);
      if (body.isEmpty || lines == 0) continue;
      final preview = TextPainter(
        text: TextSpan(
          text: body.length > 480 ? '${body.substring(0, 480)}…' : body,
          style: TextStyle(color: color, fontSize: 13, height: 1.38),
        ),
        textDirection: TextDirection.ltr,
        maxLines: lines,
        ellipsis: '…',
      )..layout(maxWidth: rect.width - 16);
      preview.paint(canvas, rect.topLeft + Offset(8, textTop));
      preview.dispose();
    }
  }

  @override
  bool shouldRepaint(_DeskPreviewPainter old) =>
      old.layout != layout ||
      old.camera != camera ||
      old.zoom != zoom ||
      old.color != color ||
      old.surface != surface;
}
