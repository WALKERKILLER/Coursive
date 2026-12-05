part of 'study_canvas.dart';

class _CanvasDrawer extends StatefulWidget {
  const _CanvasDrawer({super.key, required this.owner});
  final StudyCanvasState owner;
  @override
  State<_CanvasDrawer> createState() => _CanvasDrawerState();
}

class _CanvasDrawerState extends State<_CanvasDrawer> {
  StudyCanvasState get owner => widget.owner;
  Api get api => owner.widget.api;
  String get canvas => owner._canvasId;
  String get session => 'drawer-${_drawerHash(canvas)}';
  final input = TextEditingController();
  final scroll = ScrollController();
  final chips = <Map<String, dynamic>>[];
  final snapshots = <String, StudySnapshot>{};
  List<Map<String, dynamic>> turns = [];
  final copied = <Map<String, dynamic>>[];
  List<String> matches = [];
  bool expanded = false, pinned = false, busy = false, loaded = false;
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
  Timer? debounce;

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
      if (input.text.isEmpty) input.text = data['draft'] as String? ?? '';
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

  final _uploads = <StudySnapshot, Future<Map<String, dynamic>>>{};
  Future<Map<String, dynamic>> _upload(StudySnapshot shot) async {
    final pending = _uploads[shot] ??= shot.upload(
      api,
      owner.widget.apiWorkspace,
    );
    try {
      return await pending;
    } finally {
      _uploads.remove(shot);
    }
  }

  Future<void> prepareImage(StudySnapshot shot) async {
    try {
      await _upload(shot);
    } catch (error) {
      if (mounted) setState(() => problem = '$error');
    }
  }

  void removeChip(Map chip) => setState(() {
    chips.remove(chip);
    snapshots.remove(chip['id']);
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

  Future<void> _save(List<Map<String, dynamic>> next) async {
    final result = await api.saveStudyConversation(
      owner.widget.apiWorkspace,
      session,
      {
        'version': 2,
        'id': session,
        'revision': revision,
        'context_scope': 'selected',
        'draft': input.text,
        'turns': next,
      },
    );
    if (!mounted) return;
    revision = result['revision'] as int;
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
    final images = Map.of(snapshots);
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
      if (!await owner.flush() || !mounted) {
        throw FormatException(l10n.studySelectionChanged);
      }
      final attachments = <Map<String, dynamic>>[],
          archived = <Map<String, dynamic>>[];
      for (final c in focus) {
        final shot = images[c['id']];
        final a = shot == null ? null : await _upload(shot);
        if (a != null) attachments.add(a);
        archived.add({...c, if (a != null) 'attachment_id': a['id']});
      }
      if (!mounted) return;
      if (cancelling) return;
      final id = studyId();
      final next = <String, dynamic>{
        'id': id,
        'question': question,
        'answer': '',
        'state': 'preparing',
        'context_scope': 'selected',
        'chips': archived,
        'attachments': attachments,
      };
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
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _surface(context);
}

String _drawerHash(String text) =>
    sha256.convert(utf8.encode(text)).toString().substring(0, 32);
