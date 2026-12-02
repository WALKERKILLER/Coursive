part of 'study_canvas.dart';

extension _StudyConversationRun on _ConversationBodyState {
  Future<void> start({Map? retry, String? question, String? task}) async {
    task ??= retry?['task'] as String?;
    question = (retry?['question'] as String? ?? question ?? input.text).trim();
    if (question.isEmpty || busy || loading || data == null) return;
    if (pendingSnapshots.isNotEmpty) return;
    final sentAttachments =
        jsonDecode(jsonEncode(retry?['attachments'] ?? attachments)) as List;
    final sentScope = retry?['context_scope'] ?? data!['context_scope'];
    _stopRequested = false;
    runId = null;
    _redraw(() => busy = true);
    bool repaired;
    try {
      await context.read<AssistantController?>()?.waitForPreferences();
      repaired = await refreshContext();
    } catch (e) {
      if (mounted) {
        _redraw(() {
          busy = false;
          error = '$e';
        });
      }
      return;
    }
    if (repaired || preview == null || !mounted || _stopRequested) {
      if (mounted) _redraw(() => busy = false);
      return;
    }
    if (sentAttachments.isEmpty && data!['allow_images'] == true) {
      try {
        if (visuals.length > 2) {
          throw FormatException(l10n.studySelectionImageLimit);
        }
        for (final source in preview!['sources'] as List) {
          final id = '${source['id']}';
          if (visuals.containsKey(id) &&
              visualFingerprints[id] != _fingerprint(source as Map)) {
            // Only the card turned: the approved region is unchanged, so the
            // crop is rebuilt below with the new rotation.
            final region = (source['anchor'] as Map?)?['region'] as List?;
            if (_rotatedOnly(id, source) &&
                region != null &&
                region.isNotEmpty) {
              visuals.remove(id);
              visualFingerprints.remove(id);
            } else {
              _redraw(() {
                busy = false;
                error = l10n.studyVisualChanged;
              });
              return;
            }
          }
          if (source['kind'] == 'ink' && !visuals.containsKey(id)) {
            throw FormatException(l10n.studyVisualExpired);
          }
          final region = (source['anchor'] as Map?)?['region'] as List?;
          if (!visuals.containsKey(id) && region != null && region.isNotEmpty) {
            if (visuals.length >= 2) {
              throw FormatException(l10n.studySelectionImageLimit);
            }
            final objectId = source['anchor']['object_id'];
            final card = owner.document!.cards
                .where((c) => c.id == objectId)
                .firstOrNull;
            final restored = await restoreStudyVisual(
              source as Map,
              owner.widget.api.studyImageBytes,
              quarterTurns: card?.quarterTurns ?? 0,
              cardSize:
                  card != null && const {'image', 'pdf'}.contains(card.type)
                  ? card.rect.size
                  : null,
            );
            if (!mounted || _stopRequested) {
              if (mounted) _redraw(() => busy = false);
              return;
            }
            visuals[id] = restored;
            visualFingerprints[id] = _fingerprint(source);
          }
        }
      } catch (e) {
        if (mounted) {
          _redraw(() {
            busy = false;
            error = '$e';
          });
        }
        return;
      }
    }
    if (turns.length >= 300) {
      _redraw(() {
        busy = false;
        error = l10n.studyConversationFull;
      });
      return;
    }
    final turn =
        retry ??
        <String, dynamic>{
          'id': studyId(),
          'task': ?task,
          'question': question,
          'answer': '',
          'context_key': '',
          'state': 'preparing',
        };
    turn['state'] = 'preparing';
    turn['attachments'] = sentAttachments;
    turn['context_scope'] = sentScope;
    if (retry == null) {
      turns.add(turn);
      attachments.removeWhere(
        (a) => sentAttachments.any((v) => v['id'] == a['id']),
      );
    }
    // Recovery can take time; keep a newer draft, including when retrying history.
    if (retry == null && input.text.trim() == question) input.clear();
    _redraw(() {
      busy = true;
      error = null;
      referenceNotice = null;
      live = null;
    });
    final saved = await save();
    if (!mounted) return;
    if (!saved) {
      if (retry == null && input.text.isEmpty) {
        turns.remove(turn);
        input.text = question;
        for (final a in sentAttachments) {
          if (!attachments.any((v) => v['id'] == a['id'])) attachments.add(a);
        }
      } else {
        turn['state'] = 'error';
        turn['error'] = error;
      }
      _redraw(() => busy = false);
      await save();
      return;
    }
    if (_stopRequested) {
      turn['state'] = 'cancelled';
      _redraw(() => busy = false);
      await save();
      return;
    }
    try {
      final selection = query;
      final passage = _asideAnchor;
      final agentQuestion =
          passage != null &&
              passage.quote.isNotEmpty &&
              (selection['objects'] as List?)?.contains(passage.objectId) ==
                  true &&
              (selection['selection'] as Map?)?['object_id'] !=
                  passage.objectId &&
              !(selection['selections'] as Map? ?? const {}).containsKey(
                passage.objectId,
              ) &&
              !question.contains(passage.quote)
          ? '「${passage.quote}」\n$question'
          : question;
      final out = await owner.widget.api.startCanvasRun({
        if (owner.widget.standalone) 'canvas_id': owner.widget.host.id else 'lecture_id': owner.widget.ctl.lectureId,
        'conversation_id': widget.thread.conversationId,
        'task': ?task,
        'turn_id': turn['id'],
        'question': agentQuestion,
        if (context.read<AssistantController?>()?.selected case final choice?)
          'model_choice': {
            'provider': choice['provider'],
            'model': choice['model'],
          },
        'selection': selection,
        'attachments': sentAttachments,
        'context_scope': sentScope,
        'allow_images':
            sentAttachments.isEmpty && data!['allow_images'] == true,
        'visuals': sentAttachments.isEmpty && data!['allow_images'] == true
            ? visuals.values.toList()
            : [],
      });
      runId = '${out['id']}';
      // The message ID is stable; the asynchronous job has its own runId.
      // Replacing it here races the runner's saved-history cutoff read.
      turn['state'] = 'running';
      if (!mounted || _stopRequested) {
        turn['state'] = mounted ? 'cancelled' : 'interrupted';
        await owner.widget.api.cancelCanvasRun(runId!);
        await save();
        if (mounted) _redraw(() => busy = false);
        return;
      }
      await save();
      await poll(turn);
    } catch (e) {
      runId = null;
      turn['state'] = 'error';
      turn['error'] = '$e';
      if (mounted) {
        _redraw(() {
          busy = false;
          error = '$e';
        });
      }
      await save();
    }
  }

  /// 「整理为复习提纲」: the learner confirms which bound material is read and
  /// whether images may be, then the outline runs like a question.
  Future<void> outline() async {
    if (busy || loading || data == null) return;
    final sources = (preview?['sources'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    var images = data!['allow_images'] == true;
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, update) {
          final tt = Theme.of(c).textTheme;
          final cs = Theme.of(c).colorScheme;
          return AlertDialog(
            title: Text(l10n.outlineConfirmTitle),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.outlineConfirmBody,
                    style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: Space.md),
                  if (sources.isEmpty)
                    Text(
                      l10n.outlineNoSources,
                      style: tt.bodySmall?.copyWith(color: cs.error),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: SingleChildScrollView(
                        child: Wrap(
                          spacing: Space.xs,
                          runSpacing: Space.xs,
                          children: [
                            for (final s in sources)
                              Chip(
                                avatar: Icon(switch ('${s['kind']}') {
                                  'video' => Icons.smart_display_outlined,
                                  'ink' => Icons.gesture_rounded,
                                  'image' => Icons.image_outlined,
                                  _ => Icons.description_outlined,
                                }, size: 16),
                                label: Text(
                                  '${s['label'] ?? s['id']}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: Space.sm),
                  SwitchListTile(
                    key: const ValueKey('outline-confirm-images'),
                    contentPadding: EdgeInsets.zero,
                    value: images,
                    title: Text(l10n.studyAllowImages),
                    subtitle: Text(l10n.outlineImagesHint, style: tt.bodySmall),
                    onChanged: (v) => update(() => images = v),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: Text(l10n.commonCancel),
              ),
              FilledButton(
                key: const ValueKey('outline-confirm-start'),
                onPressed: sources.isEmpty
                    ? null
                    : () => Navigator.pop(c, true),
                child: Text(l10n.outlineConfirmStart),
              ),
            ],
          );
        },
      ),
    );
    if (go != true || !mounted) return;
    if (images != (data!['allow_images'] == true)) {
      _redraw(() => data!['allow_images'] = images);
      if (images) await captureBound();
    }
    await start(question: l10n.outlineAsk, task: 'propose_draft');
  }

  Future<void> stop() async {
    _stopRequested = true;
    final id = runId;
    if (id == null) return;
    try {
      await owner.widget.api.cancelCanvasRun(id);
    } catch (e) {
      if (mounted) _redraw(() => error = '$e');
    }
  }

  Future<void> poll(Map turn) async {
    try {
      final out = await owner.widget.api.canvasRun(runId!);
      if (!mounted) return;
      _redraw(() => live = out as Map);
      if (out['state'] == 'done') {
        if (turn['task'] == 'propose_draft' && (out['draft_id'] is! String || (out['draft_id'] as String).isEmpty)) {
          throw FormatException(l10n.canvasDraftReceiptMissing);
        }
        if (out['draft_id'] is String) unawaited(owner._draftReview.refresh());
        turn['answer'] = out['answer'];
        turn['context_key'] = out['context_key'];
        turn['state'] = 'done';
        // Keep only answer provenance. Older hosts' operations must never run here.
        turn['result'] = {
          'sources': out['sources'] ?? [],
          if (out['schema_version'] == 2) ...{
            'schema_version': 2,
            'evidence': out['evidence'] ?? [],
            'suggestions': out['suggestions'] ?? [],
            if (out['outline_proposal'] is Map)
              'outline_proposal': out['outline_proposal'],
          },
        };
        runId = null;
        _redraw(() => busy = false);
        await save();
      } else if (out['state'] == 'error' || out['state'] == 'cancelled') {
        turn['state'] = out['state'];
        turn['error'] = out['error'];
        runId = null;
        _redraw(() => busy = false);
        await save();
      } else {
        pollTimer = Timer(const Duration(milliseconds: 700), () => poll(turn));
      }
    } catch (e) {
      runId = null;
      turn['state'] = 'error';
      turn['error'] = '$e';
      if (mounted) _redraw(() => busy = false);
      await save();
    }
  }
}
