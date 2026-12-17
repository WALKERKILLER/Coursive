part of 'study_canvas.dart';

extension _DrawerActions on StudyCanvasState {
  Future<bool> _drawerSignal(
    String kind,
    String source, {
    String? session,
    String? card,
    String summary = '',
    String? scope,
    bool quiet = false,
  }) async {
    try {
      final result = await widget.api.canvasSignal(_canvasId, {
        'event_id': _drawerHash('$kind/$source'),
        'kind': kind,
        'source_id': source,
        'summary': summary,
        'session_id': ?session,
        'card_id': ?card,
        'scope': ?scope,
      });
      if (mounted &&
          kind == 'explicit_correction' &&
          result['state'] == 'queued') {
        _toast(l10n.drawerAccepted, kind: ToastKind.success);
      }
      return true;
    } catch (_) {
      if (mounted && !quiet) _toast(l10n.drawerSignalFailed, kind: ToastKind.error);
      return false;
    }
  }

  Future<void> _drawerCitation(Map evidence) async {
    final anchor = evidence['anchor'] as Map?;
    if (anchor != null && anchor['kind'] == 'pdf' && (anchor['objectId'] ?? '') == '' && anchor['original_path'] is String) {
      try {
        final preview = await widget.api.get('${widget.api.canvasPath(_canvasId)}/folder/page', {
          if (anchor['source_lecture_id'] is String) 'lecture_id': anchor['source_lecture_id'] as String,
          'path': anchor['original_path'] as String, 'page': '${anchor['page']}', 'fingerprint': anchor['fingerprint'] as String,
        }) as Map;
        if (!mounted) return;
        await showDialog<void>(context: context, builder: (_) => AlertDialog(
          title: Text("${anchor['original_path']} · P${anchor['page']}"),
          content: InteractiveViewer(child: Image.memory(base64Decode(preview['data'] as String))),
        ));
      } on ApiError catch (error) { if (mounted) _toast(error.status == 412 ? l10n.studyEvidenceStale : l10n.studyEvidenceMissing); }
      return;
    }
    if (anchor == null ||
        !('${evidence['source_id']}'.startsWith('file-')) ||
        (anchor['objectId'] ?? '') != '' ||
        (anchor['original_path'] ?? '') == '') {
      await _followEvidence(evidence);
      return;
    }
    try {
      final path = anchor['original_path'] as String,
          start = anchor['start'] as int,
          end = anchor['end'] as int;
      final part = await widget.api.verifyMaterialPassage(
        _canvasId,
        path,
        offset: start,
        end: end,
        fingerprint: anchor['fingerprint'] as String,
      );
      if (!mounted) return;
      if (part['fingerprint'] != anchor['fingerprint'] ||
          part['offset'] != start ||
          part['end'] != end) {
        _toast(l10n.studyEvidenceStale, kind: ToastKind.warning);
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text(path),
          content: SingleChildScrollView(
            child: SelectableText('${part['text']}'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.commonClose),
            ),
          ],
        ),
      );
    } on ApiError catch (error) {
      if (mounted) {
        _toast(switch (error.status) {
          404 => l10n.studyEvidenceMissing,
          412 => l10n.studyEvidenceStale,
          _ => error.message,
        }, kind: ToastKind.warning);
      }
    } catch (_) {
      if (mounted) _toast(l10n.studyEvidenceMissing, kind: ToastKind.warning);
    }
  }

  Future<void> _keepDrawerTurn(Map turn, String session) async {
    final d = document;
    if (d == null || !d.editable(d.activeLayer)) return;
    final id = turn['id'] as String, answer = turn['answer'] as String;
    final title = '${turn['question']}'.characters.take(60).toString();
    final anchors = studyAnswerSources(turn, d.cards, widget.canvasId);
    final first = anchors.firstOrNull;
    final source = first == null
        ? null
        : first.kind == 'ink'
        ? d.linkedInkBounds(first.strokeIds, region: first.inkRegion) ??
              first.region
        : d.cards
              .where((c) => c.id == first.objectId)
              .firstOrNull
              ?.visualBounds;
    final rect = _placeNear(source, const Size(400, 240));
    try {
      if (studyAnswerNeedsDraft(turn)) {
        final task = _drawerHash('$session/$id');
        if (!await flush() || !mounted) return;
        await _loadDeskDrafts();
        if (!mounted) return;
        if (!_deskDrafts.any((draft) => draft['id'] == task)) {
          final parts = studyPlainAnswer(answer)
              .split(RegExp(r'\n(?=#{1,2} )'))
              .where((s) => s.trim().isNotEmpty)
              .toList();
          if (parts.length > 80) {
            parts.replaceRange(79, parts.length, [parts.skip(79).join('\n')]);
          }
          var top = rect.top;
          final operations = <Map<String, Object>>[];
          for (final (index, body) in parts.indexed) {
            final long =
                body.runes.length > 300 || '\n'.allMatches(body).length >= 5;
            final height = long ? 850.0 : 260.0;
            operations.add({
              'op': 'add',
              'id': _drawerHash('$task/$index'),
              'layer': d.activeLayer,
              'x': rect.left,
              'y': top,
              'height': height,
              'title': parts.length == 1
                  ? title
                  : body
                        .split('\n')
                        .first
                        .replaceFirst(RegExp(r'^#+\s*'), '')
                        .characters
                        .take(80)
                        .toString(),
              'text': body,
            });
            top += height + 32;
          }
          await widget.api.post('$_deskPath/drafts/$task', {
            'base': d.baseHash,
            'title': title,
            'operations': operations,
          });
          await _loadDeskDrafts();
        }
        if (mounted) {
          _update(() => _deskPreview = task);
          _drawerKey.currentState?.dismiss();
        }
        return;
      }
      var card = _pinnedCard(turn, session, const []);
      if (card == null) {
        if (d.cards.length >= 2000) {
          _toast(l10n.studyCardLimit, kind: ToastKind.warning);
          return;
        }
        card = StudyCard(
          id: studyId(),
          type: 'text',
          layer: d.activeLayer,
          rect: rect,
          title: title,
          text: studyPlainAnswer(answer),
          documentId: id,
          generation: studyPinGeneration(session, id),
          sources: anchors,
        );
        d.checkpoint();
        d.cards.add(card);
        _pendingDrawerPastes.add(card.id);
        d.changed();
      }
      _centerInReadingArea(card.rect);
      if (!_pendingDrawerPastes.remove(card.id)) {
        _toast(l10n.drawerLocatedPaste);
        return;
      }
      _toast(l10n.drawerPasted, kind: ToastKind.success);
      try {
        if (!await flush() ||
            !mounted ||
            !await _drawerSignal(
              'answer_pasted',
              id,
              session: session,
              card: card.id,
            )) {
          _pendingDrawerPastes.add(card.id);
        }
      } catch (_) {
        _pendingDrawerPastes.add(card.id);
        rethrow;
      }
    } catch (error) {
      if (mounted) _toast('$error', kind: ToastKind.error);
    }
  }
}
