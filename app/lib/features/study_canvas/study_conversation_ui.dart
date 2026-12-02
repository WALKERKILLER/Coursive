part of 'study_canvas.dart';

extension _StudyModules on StudyCanvasState {
  Map<String, dynamic> _selectedQuery() {
    final ids = {..._selected.cardIds, if (_selected.detail.objectId != null) _selected.detail.objectId!}
        .where(
          (id) => document!.cards.any(
            (c) =>
                c.id == id &&
                c.type != 'conversation' &&
                document!.visible(c.layer),
          ),
        )
        .toList();
    return {
      'revision': document!.revision,
      'objects': ids,
      'selection': _selected.detail.objectId != null || _selected.detail.strokeIds.isNotEmpty
          ? _selected.detail.json() : <String, dynamic>{},
      'selections': {
        if (_selected.detail.objectId?.isNotEmpty == true && _selected.detail.strokeIds.isEmpty)
          _selected.detail.objectId!: _selected.detail.json(),
      },
      'object_pages': {
        for (final card in document!.cards)
          if (ids.contains(card.id) && card.type == 'pdfdoc')
            card.id: card.page,
      },
      'include_video': ids.contains('lecture'),
      'video_ms': widget.host.player?.position.value.inMilliseconds ?? 0,
      'object_video_ms': {
        for (final id in ids)
          if (_reader.localVideoTimes.containsKey(id)) id: _reader.localVideoTimes[id],
      },
    };
  }

  Future<void> _askAboutCard(StudyCard source) => _selectionJob(() async {
    _selected.cardIds
      ..clear()
      ..add(source.id);
    _selected.detail.clear();
    _selected.region = null;
    _selected.polygon = [];
    await _startAside(beside: source, sourceQuery: _selectedQuery());
  });

  Future<void> _courseMaterials() async {
    final course = widget.ctl.lecture?.courseId;
    if (course == null) {
      _toast('课程信息尚未加载，请稍后重试');
      return;
    }
    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => _CourseMaterials(
        api: widget.api,
        course: course,
        current: widget.ctl.lectureId,
      ),
    );
    if (chosen != null && mounted) {
      await _import(courseware: chosen, wholeCourse: true);
    }
  }

  Future<void> _loadLayout() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final raw = prefs.getString('study.notein-layout.v2');
    if (raw == null) return;
    try {
      final data = jsonDecode(raw) as Map;
      _update(() {
        _paperStyle =
            const {'blank', 'ruled', 'dots', 'grid'}.contains(data['paper'])
            ? '${data['paper']}'
            : 'ruled';
        _paperColor = _paperColors.containsKey(data['paper_color'])
            ? data['paper_color'] as int
            : 0xffffffff;

        if (!_chromeLayout.hasLocalDock) {
          _chromeLayout.dockSmall = data['pens_small'] == true;
          _chromeLayout.penPlacement = StudyDockPlacement.parse(data['pens'], _chromeLayout.penPlacement);
        }


      });
    } catch (_) {
      /* Layout preferences are independent of the course document. */
    }
  }

  Future<void> _saveLayout() async {
    _scheduleViewport();
    final p = await SharedPreferences.getInstance();
    await p.setString(
      'study.notein-layout.v2',
      jsonEncode({
        'paper': _paperStyle,
        'paper_color': _paperColor,
      }),
    );
  }

  Future<void> _videoModules() async {
    final action = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('视频模块'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, 'lecture'),
            child: const Text('定位当前课程视频'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, 'import'),
            child: const Text('导入本地视频'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, 'course'),
            child: const Text('从课程资料选择视频'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'import') await _import();
    if (action == 'course') await _courseMaterials();
    if (action == 'lecture') {
      final card = _primaryRecording(document!, widget.ctl.lectureId);
      if (card == null) {
        openLectureReader(showTools: false);
        return;
      }
      document!.camera =
          _view.size.center(Offset.zero) - card.rect.center * document!.zoom;
      _cameraChanged();
    }
  }
}

class _CourseMaterials extends StatefulWidget {
  const _CourseMaterials({
    required this.api,
    required this.course,
    required this.current,
  });
  final Api api;
  final String course, current;
  @override
  State<_CourseMaterials> createState() => _CourseMaterialsState();
}

class _CourseMaterialsState extends State<_CourseMaterials> {
  List<Map>? items;
  String? error;
  String filter = '';
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      items = null;
      error = null;
    });
    try {
      final out = await widget.api.libraryCatalog(courseId: widget.course);
      if (mounted) setState(() => items = (out as List).cast<Map>());
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<Map>>{};
    for (final item in items ?? <Map>[]) {
      if (!'${item['name']}'.toLowerCase().contains(filter.toLowerCase())) {
        continue;
      }
      final group = '${item['lecture'] ?? '课程公共资料'}';
      (groups[group] ??= []).add(item);
    }
    return AlertDialog(
      title: const Text('本课程全部资料'),
      content: SizedBox(
        width: 680,
        height: 460,
        child: Column(
          children: [
            TextField(
              onChanged: (v) => setState(() => filter = v),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: '搜索文件名 · 按课次分组',
              ),
            ),
            Expanded(
              child: error != null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(error!),
                          TextButton(onPressed: load, child: const Text('重试')),
                        ],
                      ),
                    )
                  : items == null
                  ? const Center(child: CircularProgressIndicator())
                  : items!.isEmpty
                  ? const Center(child: Text('这门课程还没有本地资料。可先在资料库下载，或通过“文件”导入。'))
                  : ListView(
                      children: [
                        for (final group in groups.entries) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 18, bottom: 4),
                            child: Text(
                              group.key,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          for (final item in group.value)
                            ListTile(
                              dense: true,
                              title: Text('${item['name']}'),
                              subtitle: Text(
                                '${item['file_type']} ${item['lecture_id'] == widget.current ? ' · 当前课次' : ''}',
                              ),
                              trailing:
                                  (item['path'] as String?)?.isNotEmpty == true
                                  ? TextButton(
                                      onPressed: () =>
                                          Navigator.pop(context, item['path']),
                                      child: const Text('放入画布'),
                                    )
                                  : const Text(
                                      '暂不支持此格式',
                                      style: TextStyle(fontSize: 11),
                                    ),
                            ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}

class _ConversationBody extends StatefulWidget {
  const _ConversationBody({
    super.key,
    required this.owner,
    required this.thread,
    this.initial,
  });
  final StudyCanvasState owner;
  final _CanvasThread thread;
  final Map? initial;
  @override
  State<_ConversationBody> createState() => _ConversationBodyState();
}

class _ConversationBodyState extends State<_ConversationBody> {
  late final owner = widget.owner;
  final input = TextEditingController();
  Map<String, dynamic>? data;
  Map? preview, live;
  final pendingSnapshots = <StudySnapshot>[];
  List get attachments => data!['draft_attachments'] as List;
  final visuals = <String, Map<String, dynamic>>{};
  final visualFingerprints = <String, String>{};
  String? error, runId, referenceNotice;
  bool busy = false, loading = false;
  bool _stopRequested = false;
  Timer? saveTimer, pollTimer;
  Future<void> saving = Future.value();
  Map<String, dynamic> get query =>
      jsonDecode(jsonEncode(data!['query'])) as Map<String, dynamic>;
  List get turns => data!['turns'] as List;
  StudyAnchor? get _asideAnchor =>
      widget.thread.passage;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final value = await owner.widget.api.canvasConversation(
        owner.widget.host.id,
        widget.thread.conversationId,
      );
      if (!mounted) return;
      final archive = widget.thread.aside == null;
      data = archive ? jsonDecode(jsonEncode(value)) as Map<String, dynamic> : Map<String, dynamic>.from(value as Map);
      data!['draft_attachments'] ??= <dynamic>[];
      data!['context_scope'] ??= 'selected';
      final draft = '${data!['draft'] ?? ''}', passage = _asideAnchor;
      // Earlier builds placed their suggested question in the editable draft.
      final generatedDraft =
          passage != null &&
          draft == '「${passage.quote}」\n${l10n.studyPassageQuestion}';
      input.text = generatedDraft ? '' : draft;
      var interrupted = false;
      for (final t in turns) {
        studyUpgradeCitations(t as Map);
        if (t['state'] == 'running' || t['state'] == 'preparing') {
          interrupted = true;
          t['state'] = 'interrupted';
          t['error'] = l10n.studyTurnReopened;
        }
      }
      setState(() {});
      if (archive) return;
      if (generatedDraft || interrupted) {
        await save();
        if (!mounted) return;
      }
      final initial = widget.initial;
      if (initial != null && (data!['revision'] as num) == 0) {
        input.text = '${initial['draft'] ?? ''}';
        await bind(
          Map<String, dynamic>.from(initial['query'] as Map),
          (initial['visuals'] as List).cast<Map<String, dynamic>>(),
        );
        if (initial['snapshot'] is StudySnapshot) {
          await attachSnapshot(initial['snapshot'] as StudySnapshot);
        }
        owner._archive.initialData.remove(widget.thread.id);
        if (!mounted) return;
        if (initial['send'] is String) {
          data!['allow_images'] = initial['allow_images'] == true;
          input.text = initial['send'] as String;
          await start(task: initial['task'] as String?);
        }
      } else {
        // A synced card may arrive before its conversation file. Use the
        // persisted source anchors for a preview until the sidecar arrives.
        final aside = widget.thread.aside;
        final missing = aside != null && data!['revision'] == 0;
        if (missing) data!['query'] = studyAsideQuery(aside.sources);
        await refreshContext(persistRepair: !missing);
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<bool> save() async {
    saveTimer?.cancel();
    if (data == null) return false;
    bool ok = true;
    final host = owner.widget.host;
    final conversation = widget.thread.conversationId;
    final snapshot = jsonDecode(jsonEncode(data!)) as Map;
    snapshot['draft'] = input.text;
    snapshot['version'] = 2;
    saving = saving.catchError((_) {}).then((_) async {
      snapshot['revision'] = data!['revision'];
      try {
        final out = await host.api.saveCanvasConversation(
          host.id,
          conversation,
          snapshot,
        );
        data!['revision'] = out['revision'];
        data!['version'] = 2;
      } catch (e) {
        ok = false;
        if (mounted) {
          setState(() => error = l10n.studyConversationSaveFailed('$e'));
        }
      }
    });
    await saving;
    return ok;
  }

  Future<void> attachSnapshot(StudySnapshot snapshot) async {
    if (data == null) return;
    if (!pendingSnapshots.contains(snapshot)) {
      // The limit is said where the shots are, not thrown at the canvas.
      if (attachments.length + pendingSnapshots.length >= 2) {
        setState(() => error = l10n.studySelectionImageLimit);
        return;
      }
      pendingSnapshots.add(snapshot);
    }
    setState(() {});
    try {
      final attachment = await snapshot.upload(
        owner.widget.api,
        owner.widget.host.id,
      );
      if (!mounted) return;
      pendingSnapshots.remove(snapshot);
      if (!attachments.any((a) => a['id'] == attachment['id'])) {
        attachments.add(attachment);
      }
      await save();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() {});
    }
  }

  Future<void> bind(
    Map<String, dynamic> added,
    List<Map<String, dynamic>> images,
  ) async {
    if (data == null || busy || loading) return;
    final previous = query;
    final q = query;
    q['objects'] = {
      ...((q['objects'] as List?) ?? []).cast<String>(),
      ...((added['objects'] as List?) ?? []).cast<String>(),
    }.toList();
    final replaced = (added['objects'] as List? ?? []).toSet();
    if (replaced.contains((q['selection'] as Map?)?['object_id'])) {
      q['selection'] = {};
    }
    for (final key in [
      'selections',
      'object_pages',
      'object_video_ms',
      'video_ranges',
    ]) {
      (q[key] as Map?)?.removeWhere((id, _) => replaced.contains(id));
    }
    if ((added['selection'] as Map?)?.isNotEmpty == true) {
      q['selection'] = added['selection'];
    }
    if (added['include_video'] == true) {
      q['include_video'] = true;
      q['video_ms'] = added['video_ms'];
      q.remove('from_ms');
      q.remove('to_ms');
    }
    q['selections'] = {
      ...?q['selections'] as Map?,
      ...?added['selections'] as Map?,
    };
    q['object_pages'] = {
      ...?q['object_pages'] as Map?,
      ...?added['object_pages'] as Map?,
    };
    q['object_video_ms'] = {
      ...?q['object_video_ms'] as Map?,
      ...?added['object_video_ms'] as Map?,
    };
    if (studySourceCount(q) > maxStudySources) {
      owner._toast(l10n.studySelectionSourceLimit);
      return;
    }
    visuals.removeWhere((id, _) => studyVisualBindingChanged(id, previous, q));
    visualFingerprints.removeWhere((id, _) => !visuals.containsKey(id));
    data!['query'] = q;
    for (final image in images) {
      visuals['${image['source_id']}'] = image;
      visualFingerprints.remove('${image['source_id']}');
    }
    await save();
    await refreshContext();
  }

  Future<bool> refreshContext({bool persistRepair = true}) async {
    if (data == null || !mounted) return false;
    bool repaired = false;
    setState(() => loading = true);
    try {
      if (!await owner.flush()) {
        throw FormatException(l10n.studyConversationUnsaved);
      }
      if (!mounted || owner.document == null) return false;
      final previous = query;
      final d = owner.document!;
      final q = reconcileStudyQuery(previous, d);
      repaired = jsonEncode(previous) != jsonEncode(q);
      final passage = _asideAnchor;
      if (passage != null) _bindAsidePassage(d, q, passage);
      final bindingChanged = jsonEncode(previous) != jsonEncode(q);
      q['revision'] = d.revision;
      data!['query'] = q;
      if (bindingChanged) {
        if (repaired) referenceNotice = l10n.studyReferencesRemoved;
        // Removing unrelated video timing fields must not discard a fresh PDF
        // crop. Revoke only attachments whose actual source binding changed.
        visuals.removeWhere(
          (id, _) => studyVisualBindingChanged(id, previous, q),
        );
        visualFingerprints.removeWhere((id, _) => !visuals.containsKey(id));
        if (persistRepair && (!await save() || !mounted)) return true;
      }
      final out = await owner.widget.api.canvasContext(
        owner.widget.host.id,
        q,
      );
      if (mounted) {
        setState(() {
          preview = out as Map;
          final ids = (preview!['sources'] as List)
              .map((s) => '${s['id']}')
              .toSet();
          visuals.removeWhere((id, _) => !ids.contains(id));
          visualFingerprints.removeWhere((id, _) => !visuals.containsKey(id));
          for (final source in preview!['sources'] as List) {
            final id = '${source['id']}';
            if (visuals.containsKey(id)) {
              visualFingerprints.putIfAbsent(
                id,
                () => _fingerprint(source as Map),
              );
            }
          }
          error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = '$e';
          preview = null;
        });
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
    return repaired;
  }

  void _bindAsidePassage(
    StudyDocument d,
    Map<String, dynamic> query,
    StudyAnchor passage,
  ) {
    final id = passage.objectId;
    final source = d.cards
        .where((c) => c.id == id && d.visible(c.layer))
        .firstOrNull;
    if (source == null) return;
    final objects = query['objects'] as List? ?? const [];
    if (!objects.contains(id)) query['objects'] = [id, ...objects.take(11)];

    final text = source.contentText;
    final hash = source.markdownReader ? outlineNoteHash(source.text) : null;
    final exact =
        passage.start >= 0 &&
        passage.end > passage.start &&
        passage.end <= text.length &&
        text.substring(passage.start, passage.end) == passage.quote &&
        (hash == null ||
            passage.fingerprint == hash ||
            passage.fingerprint == 'source-$hash');
    final active = query['selection'] as Map?;
    final selections = query['selections'] as Map?;
    selections?.remove(id);
    if (active == null || active.isEmpty || active['object_id'] == id) {
      query['selection'] = exact
          ? owner._passageQuery(passage)['selection']
          : <String, dynamic>{};
    } else if (exact) {
      final supplemental = selections ?? <String, dynamic>{};
      supplemental[id] = owner._passageQuery(passage)['selection'];
      query['selections'] = supplemental;
    }
  }

  int _turnsOf(Map source) {
    final objectId = (source['anchor'] as Map?)?['object_id'];
    return owner.document?.cards
            .where((c) => c.id == objectId)
            .firstOrNull
            ?.quarterTurns ??
        0;
  }

  String _fingerprint(Map source) =>
      studyVisualFingerprint(source, quarterTurns: _turnsOf(source));

  bool _rotatedOnly(String id, Map source) => List.generate(
    4,
    (t) => studyVisualFingerprint(source, quarterTurns: t),
  ).contains(visualFingerprints[id]);

  /// 「看图」 was off when this selection was bound, so nothing was captured.
  /// Opting in takes the screenshot now, while the canvas still shows exactly
  /// that selection; otherwise crops are rebuilt or reported at send.
  Future<void> captureBound() async {
    final bound = query['selection'];
    if (owner._selected.region == null ||
        bound is! Map ||
        bound.isEmpty ||
        jsonEncode(bound) != jsonEncode(owner._selected.detail.json())) {
      return;
    }
    try {
      final snapshot = await owner._prepareSelectionSnapshot();
      if (mounted) await attachSnapshot(snapshot);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> removeSource(Map source) async {
    final q = query;
    final id = source['anchor']['object_id'];
    if (source['id'] == 'lecture-video') q['include_video'] = false;
    q['objects'] = (q['objects'] as List? ?? []).where((v) => v != id).toList();
    if (source['id'] == 'selected-ink' ||
        (q['selection'] as Map?)?['object_id'] == id) {
      q['selection'] = {};
    }
    (q['selections'] as Map?)?.remove(id);
    (q['object_pages'] as Map?)?.remove(id);
    visuals.remove(source['id']);
    visualFingerprints.remove(source['id']);
    data!['query'] = q;
    await save();
    await refreshContext();
  }

  /// Asks the composer's question, [question], or again a failed [retry]
  /// turn; [task] `propose_outline` drafts a review outline instead.
  void _redraw(VoidCallback change) => setState(change);

  @override
  void dispose() {
    var needsSave = saveTimer?.isActive == true;
    saveTimer?.cancel();
    pollTimer?.cancel();
    _stopRequested = true;
    if (data != null) {
      for (final turn in turns) {
        if (turn['state'] == 'preparing' || turn['state'] == 'running') {
          turn['state'] = 'interrupted';
          needsSave = true;
        }
      }
    }
    if (busy && runId != null) {
      unawaited(
        owner.widget.api.cancelCanvasRun(runId!).catchError((_) => null),
      );
    }
    if (data != null && needsSave && widget.thread.aside != null) unawaited(save());
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ready = data != null;
    final scope = ready ? '${data!['context_scope']}' : 'selected';
    return _ConversationView(
      owner: owner,
      onResume: ready && widget.thread.aside == null ? () => owner._resumeArchivedThread(widget.thread, query) : null,
      thread: widget.thread,
      input: input,
      attachments: ready ? attachments : const [],
      pendingSnapshots: pendingSnapshots,
      contextScope: scope,
      onContextScope:
          ready && !busy && (_asideAnchor == null || scope == 'course')
          ? (course) {
              setState(
                () => data!['context_scope'] = course ? 'course' : 'selected',
              );
              unawaited(save());
            }
          : null,
      onSnapshotRetry: attachSnapshot,
      onRemoveAttachment: (a) {
        setState(() => attachments.remove(a));
        unawaited(save());
      },
      onRemovePending: (a) {
        if (!a.uploading) setState(() => pendingSnapshots.remove(a));
      },
      turns: ready ? turns : const [],
      sources: preview?['sources'] as List? ?? const [],
      busy: busy,
      loading: loading || (!ready && error == null),
      live: live,
      error: error ?? referenceNotice,
      onSend: (_) => start(),
      onOutline: ready && !busy ? outline : null,
      onStop: stop,
      onRetry: (turn) => start(retry: turn),
      onRemoveSource: removeSource,
      onEditVideo: editVideo,
      onPickSources: ready ? pickSources : load,
      onInspectSources: preview == null ? null : inspectSources,
      allowImages:
          ready &&
              attachments.isEmpty &&
              pendingSnapshots.isEmpty &&
              (visuals.isNotEmpty ||
                  data!['allow_images'] == true ||
                  (preview?['sources'] as List? ?? []).any(
                    (s) =>
                        const {
                          'pdf',
                          'pdfdoc',
                          'image',
                          'ink',
                          'video',
                        }.contains(s['kind']) ||
                        ((s['anchor'] as Map?)?['region'] as List? ?? [])
                            .isNotEmpty,
                  ))
          ? data!['allow_images'] == true
          : null,
      onAllowImages: (v) async {
        setState(() => data!['allow_images'] = v);
        if (v) await captureBound();
        unawaited(save());
      },
      onDraft: () {
        saveTimer?.cancel();
        saveTimer = Timer(const Duration(milliseconds: 500), save);
      },
      onDrop: (id) {
        if (!ready || !owner.document!.cards.any((c) => c.id == id)) return;
        owner._selected.cardIds
          ..clear()
          ..add(id);
        owner._selected.detail.clear();
        owner._selected.region = null;
        bind(owner._selectedQuery(), []);
      },
    );
  }

  Future<void> editVideo(Map source) async {
    final a = source['anchor'] as Map;
    final from = TextEditingController(
      text: ((a['time_start_ms'] as num? ?? 0) / 1000).toStringAsFixed(1),
    );
    final to = TextEditingController(
      text: ((a['time_end_ms'] as num? ?? 60000) / 1000).toStringAsFixed(1),
    );
    String? invalid;
    final range = await showDialog<List<int>>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, update) => AlertDialog(
          title: const Text('指定视频区间 · 最多 180 秒'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: from,
                  decoration: const InputDecoration(labelText: '开始时间（秒）'),
                ),
                TextField(
                  controller: to,
                  decoration: const InputDecoration(labelText: '结束时间（秒）'),
                ),
                if (invalid != null) Text(invalid!),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final x = double.tryParse(from.text),
                    y = double.tryParse(to.text);
                if (x == null ||
                    y == null ||
                    !x.isFinite ||
                    !y.isFinite ||
                    x < 0 ||
                    y <= x ||
                    y - x > 180) {
                  update(() => invalid = '请输入有效的 0–180 秒区间');
                  return;
                }
                Navigator.pop(c, [(x * 1000).round(), (y * 1000).round()]);
              },
              child: const Text('使用此区间'),
            ),
          ],
        ),
      ),
    );
    Future.delayed(const Duration(milliseconds: 400), () {
      from.dispose();
      to.dispose();
    });
    if (range == null || !mounted) return;
    final q = query;
    if (source['id'] == 'lecture-video') {
      q['from_ms'] = range[0];
      q['to_ms'] = range[1];
    } else {
      q['video_ranges'] = {
        ...?q['video_ranges'] as Map?,
        '${a['object_id']}': range,
      };
    }
    data!['query'] = q;
    await save();
    await refreshContext();
  }

  void inspectSources() {
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('本次实际可用的资料'),
        content: SizedBox(
          width: 650,
          height: 400,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final source in preview?['sources'] as List? ?? []) ...[
                  Text(
                    '${source['label']} · ${source['availability']}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  SelectableText('${source['text'] ?? ''}'),
                  const Divider(),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> pickSources() async {
    final current = (query['objects'] as List? ?? []).cast<String>().toSet();
    final selected = await showDialog<Set<String>>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, update) => AlertDialog(
          title: const Text('仅引用勾选的资料'),
          content: SizedBox(
            width: 420,
            height: 330,
            child: ListView(
              children: [
                for (final card in owner.document!.cards.where(
                  (v) =>
                      v.type != 'conversation' &&
                      owner.document!.visible(v.layer),
                ))
                  CheckboxListTile(
                    title: Text(card.title),
                    subtitle: Text(card.type),
                    value: current.contains(card.id),
                    onChanged: (v) => update(() {
                      v == true
                          ? current.add(card.id)
                          : current.remove(card.id);
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, current),
              child: const Text('使用这些资料'),
            ),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    if (selected.length > maxStudySources) {
      owner._toast(l10n.studySelectionSourceLimit);
      return;
    }
    data!['query'] = {
      'objects': selected.toList(),
      'selection': {},
      'include_video': selected.contains('lecture'),
      'video_ms': owner.widget.host.player?.position.value.inMilliseconds ?? 0,
      'object_video_ms': {
        for (final id in selected)
          if (owner._reader.localVideoTimes.containsKey(id))
            id: owner._reader.localVideoTimes[id],
      },
    };
    visuals.clear();
    await save();
    await refreshContext();
  }
}
