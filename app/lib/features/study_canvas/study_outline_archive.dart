part of 'study_canvas.dart';

extension _ArchivedOutlines on StudyCanvasState {
  Future<void> _readOutline(_CanvasThread thread, Map turn) async {
    final history = _conversationKeys[thread.id]?.currentState;
    if (history == null || outlineProposal(turn) == null) return;
    await showDialog<void>(
      context: context,
      useSafeArea: false,
      builder: (_) => Dialog.fullscreen(
        child: _ArchivedOutline(owner: this, history: history, turn: turn),
      ),
    );
  }
}

enum _ArchiveAction { note, copy, draft, markdown, pdf }

class _ArchivedOutline extends StatefulWidget {
  const _ArchivedOutline({
    required this.owner,
    required this.history,
    required this.turn,
  });
  final StudyCanvasState owner;
  final _ConversationBodyState history;
  final Map turn;

  @override
  State<_ArchivedOutline> createState() => _ArchivedOutlineState();
}

class _ArchivedOutlineState extends State<_ArchivedOutline> {
  StudyCanvasState get owner => widget.owner;
  Map get proposal => outlineProposal(widget.turn)!;
  String get title => '${proposal['title'] ?? l10n.outlineUntitled}';
  String get markdown => outlineMarkdown(owner._outlineExport(widget.turn));
  bool busy = false, conflict = false;
  String? notice, copyId;

  Future<void> _saveNote(bool copy) async {
    final api = owner.widget.api, p = proposal, body = markdown;
    final original = '${p['note_id'] ?? outlineNoteId(p)}';
    final id = copy
        ? (copyId ??= '${outlineNoteId(p)}-${studyId()}')
        : original;
    Map? existing;
    try {
      existing = await api.get('/api/notes/${Uri.encodeComponent(id)}') as Map;
    } on ApiError catch (e) {
      if (e.status != 404) rethrow;
    }
    if (existing != null && existing['body'] != body) {
      conflict = true;
      notice = l10n.outlineSaveConflict;
      return;
    }
    if (existing == null) {
      await api.put('/api/notes', {
        'id': id,
        'create_only': true,
        'course_id': owner.widget.host.player?.lecture?.courseId ?? '',
        if (owner.widget.standalone)
          'canvas_id': owner.widget.host.id
        else
          'lecture_id': owner.widget.ctl.lectureId,
        'title': title,
        'body': body,
        'source': 'user',
      });
    }
    // The stable ID also handles an interrupted response after the note was written.
    if (!widget.history.mounted ||
        !widget.history.turns.contains(widget.turn)) {
      notice = l10n.outlineStateNotRecorded;
      return;
    }
    p
      ..['state'] = 'accepted'
      ..['note_id'] = id
      ..['note_hash'] = outlineNoteHash(body);
    if (!await widget.history.save()) {
      notice = l10n.outlineStateNotRecorded;
      return;
    }
    copyId = null;
    conflict = false;
    notice = l10n.outlineSaved;
  }

  Future<void> _suggestCard() async {
    if (!await owner.flush()) throw FormatException(l10n.studyPendingSave);
    if (!mounted) return;
    final d = owner.document!;
    if (!d.editable(d.activeLayer)) throw FormatException(l10n.studyLocked);
    final api = owner.widget.api, canvas = owner.widget.host.id;
    final cardId =
        'outline-${outlineNoteHash('${widget.history.widget.thread.conversationId}/${widget.turn['id']}')}';
    final drafts = await api.listCanvasDrafts(canvas) as List;
    if (!mounted || !identical(owner.document, d)) return;
    final pending = drafts.whereType<Map>().any(
      (draft) => (draft['operations'] as List? ?? []).whereType<Map>().any(
        (op) => op['status'] == 'pending' && op['card']?['id'] == cardId,
      ),
    );
    final existing = d.cards.where((c) => c.id == cardId).firstOrNull;
    if (existing != null) {
      Navigator.pop(context);
      owner._revealCard(existing);
      return;
    }
    if (!pending) {
      final evidence = studyTurnEvidence(widget.turn) ?? const <Map>[];
      final stale = owner._staleEvidence(evidence);
      final verified = evidence
          .where((e) => e['status'] == 'verified' && !stale.contains(e['id']))
          .toList();
      if (verified.length > maxStudySources) {
        throw FormatException(l10n.studySelectionSourceLimit);
      }
      final frame = owner._placeNear(null, const Size(420, 360));
      final response = await api.createCanvasDraft(canvas, {
        'base_revision': d.revision,
        'title': title,
        'author': {
          'kind': 'builtin',
          'id': 'outline-archive',
          'label': l10n.outlineReadArchived,
        },
        'evidence': verified,
        'operations': [
          {
            'op_id': 'outline',
            'op': 'add',
            'evidence_ids': verified.map((e) => e['id']).toList(),
            'card': StudyCard(
              id: cardId,
              type: 'text',
              layer: d.activeLayer,
              rect: frame,
              title: title,
              text: markdown,
              generation: 'markdown',
            ).json(),
          },
        ],
      }, baseHash: d.baseHash.isEmpty ? null : d.baseHash);
      if (response is! Map ||
          response['draft_id'] is! String ||
          (response['draft_id'] as String).isEmpty) {
        throw FormatException(l10n.canvasDraftReceiptMissing);
      }
    }
    if (owner.mounted) await owner._draftReview.refresh();
    notice = l10n.outlineDraftSent;
  }

  Future<void> _act(_ArchiveAction action) async {
    if (busy) return;
    setState(() {
      busy = true;
      notice = null;
    });
    try {
      switch (action) {
        case _ArchiveAction.note:
        case _ArchiveAction.copy:
          await _saveNote(action == _ArchiveAction.copy);
        case _ArchiveAction.draft:
          await _suggestCard();
        case _ArchiveAction.markdown:
          final body = markdown;
          if (await owner._exportCanvasFile(
            name: '$title.md',
            mime: 'text/markdown',
            write: (f) => f.writeAsString(body, flush: true),
          )) {
            notice = l10n.outlineExportSaved('$title.md');
          }
        case _ArchiveAction.pdf:
          await owner._exportOutlinePdf(widget.turn);
      }
    } on ApiError catch (e) {
      final savingNote =
          action == _ArchiveAction.note || action == _ArchiveAction.copy;
      if (savingNote && e.status == 409) {
        conflict = true;
        notice = l10n.outlineSaveConflict;
      } else if (action == _ArchiveAction.draft && e.status == 409) {
        notice = l10n.studySelectionChanged;
      } else {
        notice = _failure(action, e);
      }
    } catch (e) {
      notice = _failure(action, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String _failure(_ArchiveAction action, Object error) => switch (action) {
    _ArchiveAction.note ||
    _ArchiveAction.copy => l10n.outlineSaveFailed('$error'),
    _ArchiveAction.draft => l10n.outlineDraftFailed('$error'),
    _ArchiveAction.markdown ||
    _ArchiveAction.pdf => l10n.outlineExportFailed('$error'),
  };

  @override
  Widget build(BuildContext context) => _FocusedMarkdown(
    title: title,
    body: markdown,
    lectureId: owner.widget.host.player?.lectureId ?? '',
    baseDir: '',
    onRef: (r) => openRef(
      context,
      r,
      lectureId: owner.widget.host.player?.lectureId ?? '',
    ),
    decorate: (_, _, child) => child,
    close: () => Navigator.pop(context),
    closeAside: () {},
    actions: [
      PopupMenuButton<_ArchiveAction>(
        key: const ValueKey('archived-outline-actions'),
        enabled: !busy,
        onSelected: _act,
        itemBuilder: (_) => [
          for (final (action, label) in [
            (_ArchiveAction.note, l10n.outlineSave),
            if (conflict) (_ArchiveAction.copy, l10n.outlineSaveCopy),
            (_ArchiveAction.draft, l10n.outlineSuggestCard),
            (_ArchiveAction.markdown, l10n.outlineExportMarkdown),
            (_ArchiveAction.pdf, l10n.outlineExportPdf),
          ])
            PopupMenuItem(value: action, child: Text(label)),
        ],
      ),
    ],
    footer: notice == null
        ? null
        : Padding(
            padding: const EdgeInsets.all(Space.md),
            child: Text(notice!),
          ),
  );
}
