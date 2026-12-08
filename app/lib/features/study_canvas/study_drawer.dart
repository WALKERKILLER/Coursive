part of 'study_canvas.dart';

class _CanvasDrawer extends StatefulWidget {
  const _CanvasDrawer({super.key, required this.owner});
  final StudyCanvasState owner;
  @override
  State<_CanvasDrawer> createState() => _CanvasDrawerState();
}

class _CanvasDrawerState extends State<_CanvasDrawer> {
  StudyCanvasState get owner => widget.owner;
  late final Api api;
  late final String canvas, workspace;
  late final String session = 'drawer-${_drawerHash(canvas)}';
  final input = TextEditingController();
  final scroll = ScrollController();
  final chips = <Map<String, dynamic>>[];
  final approvedImages = <String>{};
  final snapshots = <String, StudySnapshot>{};
  List<Map<String, dynamic>> turns = [];
  final copied = <Map<String, dynamic>>[];
  List<String> matches = [];
  bool expanded = false, pinned = false, busy = false, loaded = false;
  double drawerWidth(double width) =>
      math.min(width, (width * .38).clamp(360.0, 420.0));
  bool get dismissible => expanded && !pinned;
  int revision = 0, searchTicket = 0, binding = 0;
  bool cancelling = false;
  void beginFocus() => setState(() => binding++);
  void finishFocus() => setState(() => binding--);
  Future<void> stop() async {
    if (cancelling) return;
    setState(() => cancelling = true);
    final id = run;
    if (id != null) {
      try {
        await api.cancelCanvasRun(id);
      } catch (error) {
        if (mounted) setState(() => problem = '$error');
      }
    }
  }

  String? problem, run;
  Future<void>? loading;
  Timer? debounce, draftTimer;
  String? pendingDraft;
  String observedText = '';
  bool restoringDraft = false;
  static final _sessionWrites = Expando<Map<String, Future<void>>>();

  @override
  void initState() {
    super.initState();
    // Bind the client and session while this canvas is mounted.
    api = owner.widget.api;
    workspace = owner.widget.apiWorkspace;
    canvas = owner._canvasId;
    input.addListener(_draftChanged);
  }

  Map<String, Future<void>> get _writes => _sessionWrites[api] ??= {};

  Future<void> _enqueue(Future<void> Function() write) {
    final writes = _writes;
    final next = (writes[session] ?? Future<void>.value()).then((_) => write());
    final settled = next.catchError((Object _) {});
    writes[session] = settled;
    settled.then((_) {
      if (identical(writes[session], settled)) writes.remove(session);
    });
    return next;
  }

  void _draftChanged() {
    if (input.text == observedText) return;
    observedText = input.text;
    if (restoringDraft) return;
    pendingDraft = input.text;
    draftTimer?.cancel();
    draftTimer = Timer(const Duration(milliseconds: 300), _persistDraft);
  }

  void _persistDraft() {
    draftTimer?.cancel();
    final draft = pendingDraft;
    if (draft == null) return;
    pendingDraft = null;
    unawaited(
      _enqueue(() async {
        for (var attempt = 0; ; attempt++) {
          final current =
              await api.studyConversation(workspace, session) as Map;
          if ((current['draft'] ?? '') == draft) return;
          try {
            final saved = await api.saveStudyConversation(workspace, session, {
              ...current,
              'version': 2,
              'context_scope': 'selected',
              'draft': draft,
            });
            // A draft-only write can merge with a newer history. Leave our full-turn
            // revision stale in that case so a later send cannot replace those turns.
            if (revision == current['revision'])
              revision = saved['revision'] as int;
            return;
          } on ApiError catch (error) {
            if (error.status != 409 || attempt >= 2) rethrow;
          }
        }
      }).catchError((Object error) {
        if (mounted)
          setState(() {
            if (input.text == draft) pendingDraft = draft;
            problem = l10n.studyConversationSaveFailed('$error');
          });
      }),
    );
  }

  void open() {
    if (!expanded) setState(() => expanded = true);
    unawaited(
      ensureLoaded().catchError((Object error) {
        if (mounted) setState(() => problem = '$error');
      }),
    );
  }

  void togglePin() => setState(() => pinned = !pinned);

  void dismiss() {
    if (expanded) setState(() => expanded = false);
  }

  Future<void> ensureLoaded() async {
    if (loaded) return;
    final pending = loading ??= _load();
    try {
      await pending;
    } finally {
      if (identical(loading, pending)) loading = null;
    }
  }

  Future<void> _load() async {
    await _writes[session];
    final sessions = await api.canvasSessions(canvas);
    if (!mounted) return;
    // Only the deterministic drawer session belongs in this surface. Saved cards
    // have their own scoped sidecars and can be continued explicitly.
    final data =
        await api.studyConversation(owner.widget.apiWorkspace, session) as Map;
    if (!mounted) return;
    final saved = (data['turns'] as List? ?? [])
        .whereType<Map>()
        .map(Map<String, dynamic>.from)
        .toList();
    setState(() {
      revision = data['revision'] as int? ?? 0;
      turns = saved;
      if (input.text.isEmpty && pendingDraft == null) {
        restoringDraft = true;
        input.text = data['draft'] as String? ?? '';
        restoringDraft = false;
      }
      loaded = true;
      problem = null;
    });
    final last = saved.lastOrNull;
    if (last != null && ['preparing', 'running'].contains(last['state'])) {
      final job = last['result']?['run_id'];
      if (job is String && sessions.contains(session)) {
        setState(() {
          busy = true;
          run = job;
        });
        unawaited(_resume(last, job));
      } else {
        last['state'] = 'interrupted';
        last['error'] = l10n.drawerPending;
        setState(() {});
      }
    }
  }

  Future<void> _resume(Map<String, dynamic> turn, String job) async {
    try {
      await _poll(turn, await api.canvasRun(job) as Map);
    } catch (error) {
      if (mounted) setState(() => problem = '$error');
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          run = null;
        });
      }
    }
  }

  void attach(List<Map<String, dynamic>> incoming, StudySnapshot? image) {
    for (final chip in incoming) {
      final duplicate = chips.any(
        (c) =>
            c['kind'] == chip['kind'] &&
            c['object_id'] == chip['object_id'] &&
            c['path'] == chip['path'] &&
            (chip['kind'] == 'card' ||
                jsonEncode(c['anchor']) == jsonEncode(chip['anchor'])),
      );
      if (duplicate) continue;
      if (chips.length >= 16 ||
          (chip['kind'] == 'region' &&
              image != null &&
              snapshots.length >= 2)) {
        owner._toast(l10n.drawerChipLimit);
        break;
      }
      chips.add(chip);
      if (chip['kind'] == 'region' && image != null) {
        snapshots[chip['id'] as String] = image;
      }
    }
    setState(() {});
  }

  void allowImage(String key, bool allowed) => setState(() {
    if (allowed) {
      approvedImages.add(key);
    } else {
      approvedImages.remove(key);
    }
  });
  void removeChip(Map chip) => setState(() {
    chips.remove(chip);
    snapshots.remove(chip['id']);
    approvedImages.remove(chip['id']);
  });
  Future<void> continueFrom(StudyCard card, List history, String draft) async {
    open();
    try {
      await ensureLoaded();
      if (!mounted || busy) return;
      for (final t in history.whereType<Map>()) {
        final id = _drawerHash('${card.conversationId}/${t['id']}');
        if ([...turns, ...copied].any((e) => e['id'] == id)) continue;
        // Turn-local images are never replayed. Preserve the original sidecar.
        copied.add({...Map<String, dynamic>.from(t), 'id': id});
      }
      if (input.text.isEmpty && draft.isNotEmpty) input.text = draft;
      for (final anchor in card.sources) {
        if (!mounted || anchor.objectId.isEmpty) continue;
        await owner._startConversation(
          sourceQuery: {
            'objects': [anchor.objectId],
          },
          passageAnchor: anchor,
        );
      }
      if (!mounted) return;
      setState(() {});
      _latest();
    } catch (error) {
      if (mounted) setState(() => problem = '$error');
    }
  }

  void _latest() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && scroll.hasClients) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
    }
  });
  void search(String value) {
    final ticket = ++searchTicket;
    debounce?.cancel();
    final term = RegExp(r'(?:^|\s)@([^@\n]*)$').firstMatch(value)?.group(1);
    if (term == null) {
      setState(() => matches = []);
      return;
    }
    debounce = Timer(const Duration(milliseconds: 140), () async {
      try {
        final result = await api.listCanvasFolder(canvas, '', term.trim());
        if (!mounted || searchTicket != ticket) return;
        setState(
          () => matches = [
            for (final item
                in (result['items'] as List? ?? []).whereType<Map>())
              if (item['directory'] != true && item['path'] is String)
                item['path'] as String,
          ].take(8).toList(),
        );
      } catch (error) {
        if (mounted && ticket == searchTicket) {
          setState(() => problem = '$error');
        }
      }
    });
  }

  void chooseFile(String path) {
    attach([
      {
        'id': studyId(),
        'kind': 'file',
        'path': path,
        'label': file_path.posix.basename(path).characters.take(100).toString(),
      },
    ], null);
    input.text = input.text.replaceFirst(RegExp(r'@[^@\n]*$'), '');
    input.selection = TextSelection.collapsed(offset: input.text.length);
    search(input.text);
  }

  Future<void> _save(List<Map<String, dynamic>> next) {
    draftTimer?.cancel();
    pendingDraft = null;
    final draft = input.text;
    final history = jsonDecode(jsonEncode(next)) as List;
    return _enqueue(() async {
      final result = await api.saveStudyConversation(workspace, session, {
        'version': 2,
        'id': session,
        'revision': revision,
        'context_scope': 'selected',
        'draft': draft,
        'turns': history,
      });
      revision = result['revision'] as int;
    });
  }

  Future<void> send({String? preset}) async {
    final question = (preset ?? input.text).trim();
    if (question.isEmpty || busy || binding > 0) return;
    try {
      await ensureLoaded();
    } catch (error) {
      if (mounted) setState(() => problem = '$error');
      return;
    }
    // Opening the saved session can resume a job while a new question is typed.
    if (!mounted || busy || binding > 0) return;
    final draft = input.text,
        focus = List.of(chips),
        inheriting = List.of(copied);
    final viewport = owner._visibleWorld;
    final images = {for (final key in approvedImages) key: snapshots[key]};
    final client = api;
    setState(() {
      busy = true;
      cancelling = false;
      problem = null;
    });
    Map<String, dynamic>? pending;
    bool admitted = false;
    try {
      if (turns.length + inheriting.length >= 300) {
        throw FormatException(l10n.drawerFull);
      }
      final doc = owner.document;
      final flushed = await owner.flush();
      if (!mounted || cancelling) return;
      if (!identical(doc, owner.document)) {
        throw FormatException(l10n.studySelectionChanged);
      }
      if (!flushed) {
        throw FormatException(
          owner._storage.remotePending ||
                  (owner._saveError is ApiError &&
                      (owner._saveError as ApiError).status == 409)
              ? l10n.studyConversationConflict
              : l10n.studySaveFailed,
        );
      }
      final attachments = <Map<String, dynamic>>[],
          archived = <Map<String, dynamic>>[];
      for (final c in focus) {
        if (!mounted || cancelling) break;
        final shot = images[c['id']];
        final a = shot == null ? null : await shot.upload(api, workspace);
        if (a != null) attachments.add(a);
        archived.add({...c, if (a != null) 'attachment_id': a['id']});
      }
      final interrupted = !mounted || cancelling;
      if (interrupted && attachments.isEmpty) return;
      final id = studyId();
      final next = <String, dynamic>{
        'id': id,
        'question': question,
        'answer': '',
        'state': interrupted ? 'cancelled' : 'preparing',
        'context_scope': 'selected',
        'chips': archived,
        'attachments': attachments,
      };
      if (interrupted) {
        // A consented upload may finish after the drawer closes. Keep those
        // bytes with the cancelled turn in the originating session.
        await _enqueue(() async {
          for (var attempt = 0; ; attempt++) {
            final current =
                await api.studyConversation(workspace, session) as Map;
            final updatedTurns = [
              for (final t in current['turns'] as List)
                Map<String, dynamic>.from(t as Map),
              next,
            ];
            try {
              final saved = await api.saveStudyConversation(
                workspace,
                session,
                {
                  ...current,
                  'version': 2,
                  'context_scope': 'selected',
                  'turns': updatedTurns,
                },
              );
              if (mounted) {
                revision = saved['revision'] as int;
                turns = updatedTurns;
              }
              return;
            } on ApiError catch (error) {
              if (error.status != 409 || attempt >= 2) rethrow;
            }
          }
        });
        return;
      }
      await _save([...turns, ...inheriting, next]);
      if (!mounted) return;
      pending = next;
      turns.addAll([...inheriting, next]);
      copied.removeWhere(inheriting.contains);
      if (cancelling) {
        next['state'] = 'cancelled';
        await _save(turns);
        return;
      }
      final response = await client.startCanvasRun({
        ...owner.widget.agentWorkspace,
        'question': question,
        'context_scope': 'selected',
        if (inheriting.isNotEmpty)
          'continued_turn_ids': [
            for (final t in inheriting.skip(math.max(0, inheriting.length - 8)))
              t['id'],
          ],
        'conversation_id': session,
        'turn_id': id,
        'selection': {'revision': owner.document!.revision},
        'attachments': attachments,
        'drawer': {
          'canvas_id': canvas,
          'session_id': session,
          'turn_id': id,
          'viewport': [
            viewport.left,
            viewport.top,
            viewport.width,
            viewport.height,
          ],
          'chips': archived,
        },
      }) as Map;
      if (!mounted || cancelling) {
        await client.cancelCanvasRun(response['id'] as String);
        if (mounted) {
          next['state'] = 'cancelled';
          await _save(turns);
        }
        return;
      }
      admitted = true;
      run = response['id'] as String;
      setState(() {
        chips.removeWhere(focus.contains);
        for (final c in focus) {
          snapshots.remove(c['id']);
          approvedImages.remove(c['id']);
        }
        if (input.text == draft) input.clear();
        matches = [];
        searchTicket++;
        next['result'] = {'run_id': run};
        next['state'] = 'running';
      });
      _latest();
      await _save(turns);
      await _poll(next, response);
    } catch (error) {
      if (!mounted) return;
      if (pending != null && !admitted) {
        pending['state'] = 'error';
        pending['error'] = '$error';
        try {
          await _save(turns);
        } catch (_) {
          loaded = false;
        }
      } else {
        loaded = false;
      }
      if (mounted) setState(() => problem = '$error');
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          run = null;
        });
      }
    }
  }

  Future<void> _poll(Map<String, dynamic> turn, Map status) async {
    while (mounted) {
      final state = status['state'] ?? 'preparing';
      turn['answer'] = status['answer'] ?? '';
      if (!['preparing', 'running'].contains(state)) {
        turn.addAll({
          'state': state,
          'result': status,
          'context_key': status['context_key'] ?? '',
          'error': status['error'] ?? '',
        });
        if (state == 'error' && chips.isEmpty && input.text.isEmpty) {
          final failedChips = (turn['chips'] as List? ?? []).whereType<Map>();
          if (failedChips.isNotEmpty) {
            chips.addAll([
              for (final c in failedChips)
                Map<String, dynamic>.from(c)..remove('attachment_id'),
            ]);
          }
        }
        setState(() {});
        _latest();
        await _save(turns);
        return;
      }
      setState(() {});
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (!mounted) return;
      status = await api.canvasRun(run!) as Map;
      if (!mounted) return;
    }
  }

  @override
  void dispose() {
    debounce?.cancel();
    input.removeListener(_draftChanged);
    _persistDraft();
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _surface(context);
}

String _drawerHash(String text) =>
    sha256.convert(utf8.encode(text)).toString().substring(0, 32);
