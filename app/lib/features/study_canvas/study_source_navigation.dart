part of 'study_canvas.dart';

// Bound material and passages from 「全课程」 share citation navigation.

extension _StudySourceNavigation on StudyCanvasState {
  /// A bound material's pill or a card's source, shown like a citation.
  Future<void> _focusSource(StudyAnchor anchor) => _followEvidence({
    'id': anchor.id,
    'kind': anchor.end > anchor.start && anchor.quote.isNotEmpty
        ? 'exact_text'
        : 'source',
    'status': 'verified',
    'anchor': anchor.json(),
  });

  bool _showCanvasRecording(String lecture, int? time, {bool play = false}) {
    final d = document!;
    if (lecture.isEmpty) return false;
    final available = d.cards.where(
      (card) => card.onCanvas && d.visible(card.layer),
    );
    final isCurrent = lecture == widget._player?.lectureId;
    final videos = available.where((c) => c.type == 'video');
    final local = videos.where((c) => c.generation != 'desk-lecture' && c.sourceLectureId == lecture).firstOrNull;
    final lesson = isCurrent ? available.where((c) => c.type == 'lecture').firstOrNull : null;
    final online = videos.where((c) => c.generation == 'desk-lecture' && _lectureLinks.recordingId(c) == lecture).firstOrNull;
    final card = local ?? lesson ?? online;
    if (card == null) return false;
    if (card == online || play && time != null) {
      _focusDocumentTarget(card);
      if (card == local) {
        unawaited(_openVideo(card, expanded: false, at: time));
      } else if (card == lesson && widget.ctl.media?.transcriptOnly == true) {
        if (widget.ctl.media?.sourceAt(time ?? 0) == null) {
          _toast(l10n.studyVideoUnavailable, kind: ToastKind.warning);
        } else {
          unawaited(widget.ctl.openCitedTime(time ?? 0));
        }
      } else if (card == lesson && widget.ctl.source != null) {
        unawaited(widget.ctl.playFrom(time ?? 0).catchError((_) { if (mounted) _toast(l10n.studyVideoUnavailable, kind: ToastKind.warning); }));
      } else {
        unawaited(_openDeskTime(lecture, time, waitForFocus: true));
      }
      return true;
    }
    if (card == lesson && time != null && widget.ctl.lecture?.has('video') == false) return false;
    _showCanvasReference(card, time: time);
    return true;
  }

  bool _followCanvasReference(CoursiveRef ref, String lecture) {
    if (ref is CanvasRef && ref.canvasId == widget.canvasId) {
      return _showExportTarget(ref.targetId);
    }
    if (ref is TimeRef && ref.quote == null) {
      return _showCanvasRecording(
        ref.lectureId.isEmpty ? lecture : ref.lectureId,
        ref.startMs ?? ref.seconds * 1000,
      );
    }
    if (ref is LectureRef) return _showCanvasRecording(ref.lectureId, null);
    final d = document!;
    final card = d.cards.where((card) {
      if (!card.onCanvas || !d.visible(card.layer)) return false;
      return switch (ref) {
        CanvasRef() => false,
        NoteRef() => card.markdownReader && ref.noteId == card.documentId,
        FileRef() => ref.path == card.originalPath || ref.path == card.path,
        _ => false,
      };
    }).firstOrNull;
    if (card == null) return false;
    _showCanvasReference(card);
    return true;
  }

  void _showCanvasReference(StudyCard card, {int? time}) {
    if (_focusedMaterial != null) {
      _update(() {
        _focusedMaterial = null;
        _returnToMaterial = null;
      });
    }
    if (card.collapsed && document!.editable(card.layer)) {
      _setCardCollapsed(card, false);
      document!.changed();
    }
    unawaited(_focusSource(StudyAnchor(
      id: studyId(),
      objectId: card.id,
      kind: time == null ? 'source' : 'video',
      timeStartMs: time ?? 0,
    )));
  }

  /// A course passage is re-read by the daemon first; a second click while
  /// that runs joins it instead of importing the material twice.
  Future<void> _followCourseEvidence(Map evidence) {
    final source = Map<String, dynamic>.from(evidence['course_source'] as Map);
    final key =
        '${source['id']}:${source['fingerprint']}:${source['offset']}:${source['end']}';
    return _sourceNavigations.putIfAbsent(
      key,
      () => _resolveCourseEvidence(
        evidence,
        source,
      ).whenComplete(() => _sourceNavigations.remove(key)),
    );
  }

  /// Finds the card holding a cited course passage, importing the material
  /// once, and follows the passage there. A changed file is reported, not
  /// guessed at.
  Future<void> _resolveCourseEvidence(
    Map evidence,
    Map<String, dynamic> cited,
  ) async {
    final d = document!;
    try {
      final source = Map<String, dynamic>.from(
        await widget.api.resolveStudySource(widget.canvasId, cited) as Map,
      );
      if (!mounted || document != d) return;
      final text = '${source['text'] ?? ''}';
      if (source['offset_unit'] != null &&
          (source['offset_unit'] != 'utf16' ||
              source['end'] != (source['offset'] as int) + text.length)) {
        throw const FormatException('Invalid UTF-16 evidence span');
      }
      final path = '${source['video_path'] ?? source['path']}';
      final lecture = '${source['lecture_id']}';
      final page = (source['page'] as num? ?? 0).toInt();
      final exactPDF = source['kind'] == 'pdf' && page > 0;
      final video = source['video_path'] != null;
      if (video && (source['time_end_ms'] as num? ?? 0) > (source['time_start_ms'] as num? ?? 0)) {
        final time = (source['time_start_ms'] as num? ?? 0).toInt();
        if (!_showCanvasRecording(lecture, time)) {
          await _playReadingReference(lecture, time);
        }
        return;
      }
      final excerpt = !video && !exactPDF;
      final identity = excerpt
          ? 'excerpt:${source['id']}:${source['offset']}:${source['end']}:${source['fingerprint']}'
          : '';
      final legacyIdentity =
          'excerpt:${source['id']}:${source['offset']}:${source['fingerprint']}';
      var card = d.cards
          .where(
            (c) =>
                c.originalPath == path &&
                c.sourceLectureId == lecture &&
                (excerpt
                    ? (c.documentId == identity ||
                          // Legacy cards omitted the end offset. Reuse only an
                          // unchanged full excerpt, never a shorter prefix.
                          c.documentId == legacyIdentity &&
                              c.contentText == text)
                    : c.type == (video ? 'video' : 'pdfdoc')),
          )
          .firstOrNull;
      if (card != null && !d.visible(card.layer)) {
        throw FormatException(l10n.studyEvidenceMissing);
      }
      if (card == null) {
        if (!d.editable(d.activeLayer) || d.cards.length >= 1998) {
          throw FormatException(l10n.studyLocked);
        }
        if (excerpt) {
          card = StudyCard(
            id: studyId(),
            type: 'text',
            layer: d.activeLayer,
            rect: _freeSpot(const Size(480, 360)),
            title: '${evidence['label'] ?? ''}',
            text: text,
            originalPath: path,
            sourceLectureId: lecture,
            documentId: identity,
          );
        } else {
          final imported = await widget.api.importStudyMaterial(
            widget.canvasId,
            path,
          );
          if (!mounted || document != d) return;
          card = StudyCard.fromJson((imported['objects'] as List).first as Map);
          card.layer = d.activeLayer;
          card.rect = _freeSpot(card.rect.size);
        }
        d.checkpoint();
        d.cards.add(card);
        d.changed();
        if (!await flush() || !mounted || document != d) return;
        _update(() {});
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || document != d) return;
      }
      var start = 0, end = 0, quote = '';
      if (excerpt) {
        end = text.length;
        quote = text;
      } else if (exactPDF) {
        // The passage is lit where the page's own text holds it verbatim;
        // otherwise the page itself is the citation.
        final shown = card.page == page
            ? card.text
            : '${(await widget.api.studyPDFPage(widget.canvasId, card.source, page) as Map)['text']}';
        if (!mounted || document != d) return;
        final words = text.trim();
        final at = words.isEmpty ? -1 : shown.indexOf(words);
        if (at >= 0) {
          start = at;
          end = at + words.length;
          quote = words;
        }
      }
      if (excerpt && card.sources.isEmpty) {
        card.sources.add(
          StudyAnchor(
            id: '${evidence['id']}',
            objectId: card.id,
            kind: 'text',
            workspaceId: widget.canvasId,
            sourceLectureId: lecture,
            originalPath: path,
            quote: text.substring(0, math.min(2000, text.length)),
          ),
        );
      }
      await _followEvidence({
        'id': evidence['id'],
        'label': evidence['label'],
        'kind': video
            ? 'timestamped_transcript'
            : end > start
            ? 'exact_text'
            : 'source',
        'status': 'verified',
        'anchor': StudyAnchor(
          id: '${evidence['id']}',
          objectId: card.id,
          kind: video
              ? 'video'
              : exactPDF
              ? 'pdf'
              : 'text',
          workspaceId: widget.canvasId,
          sourceLectureId: lecture,
          originalPath: path,
          page: page,
          start: start,
          end: end,
          timeStartMs: (source['time_start_ms'] as num? ?? 0).toInt(),
          timeEndMs: (source['time_end_ms'] as num? ?? 0).toInt(),
          quote: quote,
        ).json(),
      });
    } on ApiError catch (e) {
      // 409: the file changed since the answer read it.
      if (mounted) {
        _toast(
          e.status == 409
              ? l10n.studyEvidenceStale
              : l10n.studyCitationUnavailable,
        );
      }
    } catch (e) {
      if (mounted) {
        _toast(
          e is FormatException ? e.message : l10n.studyCitationUnavailable,
        );
      }
    }
  }
}
