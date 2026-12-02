part of 'study_canvas.dart';

// Grounded answers: numbered citations, the view a citation leads to and the
// way back. Contract: docs/specs/0027-grounded-canvas-answers.md.

/// The answer as a reader keeps it: no markers.
String studyPlainAnswer(String answer) =>
    answer.replaceAll(RegExp(r'\[\[(?:e|next):[^\]\n]*\]\]'), '');

final _legacyCitation = RegExp(r'\[[^\]\n]+\]\(coursive://citation/(e\d+)\)');

/// Course answers from the first course-scope builds linked citations as
/// `[n](coursive://citation/eN)` beside a `citations` table. They load as
/// schema 2 evidence, so one renderer and one way back serve every answer.
void studyUpgradeCitations(Map turn) {
  final result = turn['result'];
  if (result is! Map ||
      result['schema_version'] == 2 ||
      result['citations'] is! List) {
    return;
  }
  final evidence = [
    for (final c in (result['citations'] as List).whereType<Map>())
      if (c['source'] is Map && '${c['id']}'.startsWith('e'))
        _legacyEvidence(c),
  ].take(24).toList();
  final ids = {for (final e in evidence) e['id']};
  turn['answer'] = '${turn['answer'] ?? ''}'.replaceAllMapped(
    _legacyCitation,
    (m) => ids.contains(m[1]) ? '[[e:${m[1]}]]' : '',
  );
  turn['result'] = {
    'sources': result['sources'] ?? const [],
    'schema_version': 2,
    'evidence': evidence,
    'suggestions': const [],
  };
}

Map<String, dynamic> _legacyEvidence(Map c) {
  final s = Map<String, dynamic>.from(c['source'] as Map)
    ..remove('text')
    ..remove('snippet');
  final from = (s['time_start_ms'] as num? ?? 0).toInt();
  final to = (s['time_end_ms'] as num? ?? 0).toInt();
  final page = (s['page'] as num? ?? 0).toInt();
  final label = '${c['label'] ?? ''}';
  return {
    'id': '${c['id']}',
    'source_id': 'course-${s['id']}',
    'kind': to > from ? 'timestamped_transcript' : 'exact_text',
    'status': 'verified',
    'label': label.substring(0, math.min(120, label.length)),
    'anchor': {
      'id': '${s['id']}',
      'workspace_id': '',
      'object_id': '',
      'kind': to > from
          ? 'video'
          : page > 0
          ? 'pdf'
          : 'text',
      'source_lecture_id': '${s['lecture_id'] ?? ''}',
      'original_path': '${s['path'] ?? ''}',
      if (page > 0) 'page': page,
      if (to > from) ...{'time_start_ms': from, 'time_end_ms': to},
      'fingerprint': '${s['fingerprint'] ?? ''}',
    },
    'course_source': s,
  };
}

/// A pinned answer's identity: its conversation turn, hashed (FNV-1a) when
/// the key would exceed the 100 characters a card generation may hold.
String studyPinGeneration(String conversation, String turn) {
  final key = 'canvas-turn:$conversation:$turn';
  if (key.length <= 100) return key;
  var h = 0xcbf29ce484222325;
  for (final b in utf8.encode(key)) {
    h = (h ^ b) * 0x100000001b3;
  }
  return 'canvas-turn:#${h.toUnsigned(64).toRadixString(16)}';
}

/// Schema 2 citations of a saved turn, or null for older turns.
List<Map>? studyTurnEvidence(Map turn) {
  final result = turn['result'];
  if (result is! Map || result['schema_version'] != 2) return null;
  return (result['evidence'] as List? ?? const []).whereType<Map>().toList();
}

/// Where a citation points on the canvas, in world coordinates.
class _EvidenceView {
  const _EvidenceView(this.card, this.rects, {this.page = 0}) : problem = null;
  const _EvidenceView.invalid(this.problem)
    : card = null,
      rects = const [],
      page = 0;
  final StudyCard? card;

  /// Text lines, a region or ink bounds; empty means the whole card.
  final List<Rect> rects;

  /// A PDF page the card is not showing.
  final int page;

  /// Why the citation cannot be followed; null when it can.
  final String? problem;

  Rect? get bounds =>
      rects.isEmpty ? card?.rect : rects.reduce((a, b) => a.expandToInclude(b));
}

/// A view left by following a citation.
class _ViewMark {
  _ViewMark({
    required this.camera,
    required this.zoom,
    required this.archiveOpen,
    required this.selection,
    this.focus,
    this.thread,
    this.scroll,
    this.region,
  });
  final Offset camera;
  final double zoom;
  final bool archiveOpen;
  final Set<String> selection;

  /// The conversation on stage and how far its messages were scrolled.
  final String? thread;
  final double? scroll;

  /// A lassoed region, kept so the learner can ask about it again.
  final ({
    Rect region,
    Rect? bounds,
    List<Offset> polygon,
    StudySelection detail,
  })?
  region;

  /// What had keyboard focus, such as the outline item being edited.
  final FocusNode? focus;

  /// The PDF page a card showed before navigation turned it, and the page
  /// navigation turned it to.
  String? card;
  int shownPage = 0;
  ({int page, String path, String text, List<Map> boxes, double aspect})? page;

  /// The video navigation paused, its earlier time and the time it went to.
  String? video;
  int videoBefore = 0, videoAt = 0;
}

extension _StudyEvidence on StudyCanvasState {
  StudyCard? _evidenceCard(StudyAnchor a) => document!.cards
      .where(
        (c) =>
            a.objectId == 'lecture' ? c.type == 'lecture' : c.id == a.objectId,
      )
      .firstOrNull;

  /// Validates [evidence] against the canvas as it is now.
  _EvidenceView _evidenceView(Map evidence) {
    final d = document!;
    final a = StudyAnchor.fromJson(evidence['anchor'] as Map? ?? const {});
    if ((evidence['status'] ?? 'verified') != 'verified') {
      return _EvidenceView.invalid(l10n.studyEvidenceStale);
    }
    if (a.objectId.isEmpty && StudyRecordingCitation.fromEvidence(evidence) != null) {
      return const _EvidenceView(null, []);
    }
    // A course passage is checked against its file when it is followed.
    if (evidence['course_source'] is Map) return const _EvidenceView(null, []);
    if (a.workspaceId.isNotEmpty && a.workspaceId != widget.host.id && a.workspaceId != widget.host.workspaceId) {
      return _EvidenceView.invalid(l10n.studyEvidenceOtherLecture);
    }
    if (a.kind == 'ink') {
      final bounds = d.linkedInkBounds(a.strokeIds, region: a.inkRegion);
      return bounds == null
          ? _EvidenceView.invalid(l10n.studyEvidenceStale)
          : _EvidenceView(null, [bounds]);
    }
    final card = _evidenceCard(a);
    if (card == null || !d.visible(card.layer)) {
      return _EvidenceView.invalid(l10n.studyEvidenceMissing);
    }
    final upright = card.rotation == 0 && card.quarterTurns % 4 == 0;
    if (card.type == 'pdfdoc' && a.page > 0 && card.page != a.page) {
      return _EvidenceView(card, const [], page: a.page);
    }
    if (evidence['kind'] == 'exact_text' && a.end > a.start) {
      final text = card.type == 'pdfdoc' ? card.text : card.contentText;
      if (a.end > text.length ||
          (a.quote.isNotEmpty && text.substring(a.start, a.end) != a.quote)) {
        return _EvidenceView.invalid(l10n.studyEvidenceStale);
      }
      if (card.type == 'pdfdoc' && upright) {
        final lines = _textLines(card, a.start, a.end);
        if (lines.isNotEmpty) return _EvidenceView(card, lines);
      }
    }
    if (a.region != null && upright && card.type != 'lecture') {
      final b = _sourceBounds(card), r = a.region!;
      return _EvidenceView(card, [
        Rect.fromLTWH(
          b.left + r.left * b.width,
          b.top + r.top * b.height,
          r.width * b.width,
          r.height * b.height,
        ),
      ]);
    }
    return _EvidenceView(card, const []);
  }

  /// The cited range's text lines on a page, from its real word boxes.
  List<Rect> _textLines(StudyCard card, int start, int end) {
    final b = _sourceBounds(card);
    double n(Object? v) => v is num && v.isFinite ? v.toDouble() : 0;
    final lines = <Rect>[];
    for (final box in card.textBoxes) {
      final s = n(box['start']), e = n(box['end']);
      if (e <= start || s >= end) continue;
      final r = Rect.fromLTWH(
        b.left + n(box['x']) * b.width,
        b.top + n(box['y']) * b.height,
        n(box['w']) * b.width,
        n(box['h']) * b.height,
      );
      final last = lines.lastOrNull;
      // Words on one baseline read as one highlighted line.
      if (last != null &&
          (r.center.dy - last.center.dy).abs() < last.height * .5 &&
          r.left >= last.left - 1) {
        lines.last = last.expandToInclude(r);
      } else {
        lines.add(r);
      }
    }
    return lines;
  }

  /// A short locator: page, time range, region or ink.
  String _evidenceLocator(Map evidence) {
    final a = StudyAnchor.fromJson(evidence['anchor'] as Map? ?? const {});
    return switch ('${evidence['kind']}') {
      'timestamped_transcript' =>
        '${fmtClock(a.timeStartMs)}–${fmtClock(a.timeEndMs)}',
      'visual_observation' => l10n.studyEvidenceSeen,
      _ when a.kind == 'ink' => l10n.studyEvidenceInk,
      _ when a.page > 0 => l10n.studySourcePage(a.page),
      _ => '${evidence['label'] ?? ''}',
    };
  }

  /// Hover and keyboard focus show the cited material; nothing moves.
  void _previewEvidence(Map? evidence) {
    if (identical(_citations.focus.value, evidence)) return;
    _citations.landing.reset();
    _citations.focus.value = evidence;
    if (evidence != null) _citations.sweep.forward(from: 0);
  }

  /// Validates, remembers the current view and carries it to [evidence].
  Future<void> _followEvidence(Map evidence) async {
    final d = document;
    if (d == null) return;
    if (evidence['course_source'] is Map) {
      return _followCourseEvidence(evidence);
    }
    final anchor = evidence['anchor'];
    final historical = StudyRecordingCitation.fromEvidence(evidence);
    if (historical != null && anchor is Map && (anchor['object_id'] ?? '') == '') {
      await _followHistoricalRecording(d, historical);
      return;
    }
    var view = _evidenceView(evidence);
    if (view.problem != null) {
      _toast(view.problem!);
      return;
    }
    final a = StudyAnchor.fromJson(evidence['anchor'] as Map? ?? const {});
    final card = view.card;
    final markdownPassage = a.id.startsWith('md-') &&
        (card?.markdownReader == true || card?.handout == true);
    if (markdownPassage && card!.collapsed) {
      d.checkpoint();
      _setCardCollapsed(card, false);
      d.changed();
    }
    Map? page;
    if (view.page > 0 && card != null) {
      try {
        page = await widget.api.canvasPdfPage(
          widget.host.id,
          card.source,
          view.page,
        ) as Map;
      } catch (_) {
        if (mounted) _toast(l10n.studyEvidenceMissing);
        return;
      }
      if (!mounted || document != d || !d.cards.contains(card)) return;
      final text = '${page['text']}';
      if (a.end > text.length ||
          (a.quote.isNotEmpty && text.substring(a.start, a.end) != a.quote)) {
        _toast(l10n.studyEvidenceStale);
        return;
      }
    }
    final mark = _ViewMark(
      camera: d.camera,
      zoom: d.zoom,
      archiveOpen: _archive.open,
      selection: {..._selected.cardIds},
      thread: _archive.current,
      scroll: switch (_archive.messageScroll[_archive.current]) {
        final c? when c.hasClients => c.offset,
        _ => null,
      },
      region: switch (_selected.region) {
        final r? when _selected.ready => (
          region: r,
          bounds: _selected.bounds,
          polygon: List.of(_selected.polygon),
          detail: StudySelection()
            ..objectId = _selected.detail.objectId
            ..start = _selected.detail.start
            ..end = _selected.detail.end
            ..region = _selected.detail.region
            ..strokeIds.addAll(_selected.detail.strokeIds),
        ),
        _ => null,
      },
      focus: FocusManager.instance.primaryFocus,
    );
    if (page != null && card != null) {
      mark
        ..card = card.id
        ..shownPage = view.page
        ..page = (
          page: card.page,
          path: card.path,
          text: card.text,
          boxes: card.textBoxes,
          aspect: card.pageAspect,
        );
      // Reading state, like the camera: no undo entry and no edit.
      card
        ..pageAspect = (page['width'] as num) / (page['height'] as num)
        ..page = view.page
        ..path = '${page['file']}'
        ..text = '${page['text']}'
        ..textBoxes = (page['boxes'] as List? ?? []).cast<Map>();
      view = _evidenceView(evidence);
    }
    if (a.kind == 'video' && card != null) {
      // A cited moment is shown, not played over the learner.
      mark
        ..video = card.id
        ..videoAt = a.timeStartMs;
      if (card.type == 'lecture') {
        mark.videoBefore = widget.ctl.position.value.inMilliseconds;
        unawaited(widget.ctl.showFrameAt(a.timeStartMs));
      } else {
        _reader.showFrame(card.id);
        final local = _reader.localVideoKeys[card.id]?.currentState;
        mark.videoBefore =
            local?.positionMs ??
            _reader.localVideoTimes[card.id] ??
            0;
        _reader.localVideoTimes[card.id] = a.timeStartMs;
      }
    }
    _citations.bookmarks.add(mark);
    if (_citations.bookmarks.length > 10) _citations.bookmarks.removeAt(0);
    // Keys go back to the canvas so Esc and Alt+← return from here.
    FocusManager.instance.primaryFocus?.unfocus(
      disposition: UnfocusDisposition.previouslyFocusedChild,
    );
    _update(() {
      _archive.open = false;
      if (markdownPassage) _palette.tool = StudyTool.select;
      _selected.cardIds.clear();
      _selected.region = null;
      _selected.ready = false;
    });
    _scene.value++;
    _flyToEvidence(view);
    _citations.focus.value = evidence;
    _citations.sweep.forward(from: 0);
    _citations.landing.forward(from: 0);
  }

  /// The part of the window that shows the canvas, without the sidebar,
  /// the top controls and the pen dock.
  Rect _openArea() {
    return Rect.fromLTRB(
      Space.lg,
      _topBarsBottom + Space.xxxl,
      _view.size.width - Space.lg,
      _view.size.height - Space.huge,
    );
  }

  void _flyToEvidence(_EvidenceView view) {
    var target = view.bounds;
    if (target == null) return;
    final card = view.card;
    if (card != null && view.rects.isNotEmpty && card.type == 'pdfdoc') {
      // Read a passage across the page's width, with the lines around it.
      final page = _sourceBounds(card);
      target = Rect.fromLTRB(
        page.left,
        math.max(page.top, target.top - page.height * .12),
        page.right,
        math.min(page.bottom, target.bottom + page.height * .12),
      );
    }
    final area = _openArea();
    final zoom = math
        .min(
          area.width / math.max(1, target.width),
          area.height / math.max(1, target.height),
        )
        .clamp(.05, 2.0)
        .toDouble();
    _flyTo(area.center - target.center * zoom, zoom);
  }

  /// Restores the newest view left by a citation; false when there is none.
  /// Alt+← / ⌘[ follow PDF readers' back navigation, e.g. Zotero's
  /// (https://www.zotero.org/support/kb/keyboard_shortcuts).
  bool _goBack() {
    final d = document;
    if (d == null || _citations.bookmarks.isEmpty) return false;
    final mark = _citations.bookmarks.removeLast();
    final card = d.cards.where((c) => c.id == mark.card).firstOrNull;
    final page = mark.page;
    // Only a page the learner has not turned since is turned back.
    if (card != null && page != null && card.page == mark.shownPage) {
      card
        ..page = page.page
        ..path = page.path
        ..text = page.text
        ..textBoxes = page.boxes
        ..pageAspect = page.aspect;
    }
    final video = d.cards.where((c) => c.id == mark.video).firstOrNull;
    if (video != null) {
      if (video.type == 'lecture') {
        if (!widget.ctl.playing &&
            (widget.ctl.position.value.inMilliseconds - mark.videoAt).abs() <=
                1500) {
          unawaited(widget.ctl.showFrameAt(mark.videoBefore));
        }
      } else {
        final local = _reader.localVideoKeys[video.id]?.currentState;
        final at =
            local?.positionMs ??
            _reader.localVideoTimes[video.id] ??
            mark.videoAt;
        if (local?.isPlaying != true &&
            (at - mark.videoAt).abs() <= 1500) {
          _reader.localVideoTimes[video.id] = mark.videoBefore;
          _reader.showFrame(video.id);
        }
      }
    }
    _citations.landing.reset();
    _citations.focus.value = null;
    _update(() {
      _archive.open = mark.archiveOpen;
      _selected.cardIds
        ..clear()
        ..addAll(mark.selection.where((id) => d.cards.any((c) => c.id == id)));
      if (_threads.any((t) => t.id == mark.thread)) {
        _archive.current = mark.thread;
      }
      final r = mark.region;
      if (r != null) {
        final detail = r.detail;
        _selected.detail
          ..objectId = d.cards.any((c) => c.id == detail.objectId)
              ? detail.objectId
              : null
          ..start = detail.start
          ..end = detail.end
          ..region = detail.region;
        _selected.detail.strokeIds
          ..clear()
          ..addAll(
            detail.strokeIds.where((id) => d.strokes.any((s) => s.id == id)),
          );
        _selected.region = r.region;
        _selected.bounds = r.bounds ?? r.region;
        _selected.polygon = r.polygon;
        _selected.ready = true;
      }
    });
    // The messages scroll back to the answer the citation was in.
    if (mark.scroll case final offset?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _archive.messageScroll[mark.thread];
        if (c != null && c.hasClients) {
          c.jumpTo(offset.clamp(0, c.position.maxScrollExtent));
        }
      });
    }
    _scene.value++;
    _flyTo(mark.camera, mark.zoom);
    // Back where the learner was typing or reviewing, focus included.
    final focus = mark.focus;
    if (focus != null && focus.context?.mounted == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (focus.context?.mounted == true) focus.requestFocus();
      });
    }
    return true;
  }
}

/// A numbered citation inside an answer. Pointer hover and keyboard focus
/// preview the passage and light it on the canvas; a click follows it. On
/// touch, a tap opens the preview with an explicit 「定位」.
