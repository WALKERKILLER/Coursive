part of 'study_canvas.dart';

// Grounded answers: numbered citations, the view a citation leads to and the
// way back. Contract: docs/specs/0027-grounded-canvas-answers.md.

/// The answer as a reader keeps it: no markers.
String studyPlainAnswer(String answer) =>
    answer.replaceAll(RegExp(r'\[\[(?:e|next):[^\]\n]*\]\]'), '');

final _legacyCitation = RegExp(r'\[[^\]\n]+\]\(coursive://citation/(e\d+)\)');

/// Historical course links are resolved on click. Keep this projection out
/// of the saved turn, including when an unrelated draft is edited.
({String answer, List<Map>? evidence}) _answerForDisplay(Map turn) {
  final answer = '${turn['answer'] ?? ''}';
  final result = turn['result'];
  if (result is Map && result['schema_version'] == 2) {
    final evidence = result['evidence'] as List? ?? const [];
    return (answer: answer, evidence: evidence.whereType<Map>().toList());
  }
  final citations = result is Map ? result['citations'] : null;
  if (citations is! List) return (answer: answer, evidence: null);

  final entries = <String, Map>{};
  for (final citation in citations.whereType<Map>()) {
    final id = citation['id'], source = citation['source'];
    if (id is! String || !RegExp(r'^e\d{1,3}$').hasMatch(id) || source is! Map) {
      continue;
    }
    entries[id] = {
      'id': id,
      'label': citation['label'],
      'status': 'archived',
      'course_source': Map.of(source)
        ..remove('text')
        ..remove('snippet'),
    };
    if (entries.length == 24) break;
  }
  return (
    answer: studyPlainAnswer(answer).replaceAllMapped(
      _legacyCitation,
      (match) => entries.containsKey(match[1]) ? '[[e:${match[1]}]]' : '',
    ),
    evidence: entries.values.toList(),
  );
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

class _StudyCitationNavigation {
  final pending = <String, Future<void>>{};

  /// Views left by following citations, newest last; see [_goBack].
  final bookmarks = <_ViewMark>[];

  /// The citation under the pointer or keyboard focus, or the one just followed.
  final focus = ValueNotifier<Map?>(null);
  late final sweep = AnimationController(
    vsync: vsync,
    duration: Motion.medium2,
  );
  late final landing = AnimationController(
    vsync: vsync,
    duration: const Duration(milliseconds: 2400),
  );
  Rect? highlight;

  _StudyCitationNavigation(this.vsync);
  final TickerProvider vsync;
  void dispose() {
    focus.dispose();
    sweep.dispose();
    landing.dispose();
  }
}

extension _StudyEvidence on StudyCanvasState {
  StudyCard? _evidenceCard(StudyAnchor a) => document!.cards
      .where(
        (c) =>
            c.id == a.objectId,
      )
      .firstOrNull;

  StudyRecordingCitation? _recordingWithoutCard(Map evidence) {
    final anchor = evidence['anchor'];
    return anchor is Map && (anchor['object_id'] ?? '') == ''
        ? StudyRecordingCitation.fromEvidence(evidence)
        : null;
  }

  /// Validates [evidence] against the canvas as it is now.
  _EvidenceView _evidenceView(Map evidence) {
    final d = document!;
    final a = StudyAnchor.fromJson(evidence['anchor'] as Map? ?? const {});
    if (evidence['status'] == 'archived' && evidence['course_source'] is Map) {
      return const _EvidenceView(null, []);
    }
    if ((evidence['status'] ?? 'verified') != 'verified') {
      return _EvidenceView.invalid(l10n.studyEvidenceStale);
    }
    if (_recordingWithoutCard(evidence) != null) {
      return const _EvidenceView(null, []);
    }
    // A course passage is checked against its file when it is followed.
    if (evidence['course_source'] is Map) return const _EvidenceView(null, []);
    if (a.workspaceId.isNotEmpty && a.workspaceId != widget.host.id) {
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
    if (card.type == 'pdf' && a.page > 0 && card.page != a.page) {
      return card.pageOnly ? _EvidenceView.invalid(l10n.studyEvidenceStale) : _EvidenceView(card, const [], page: a.page);
    }
    if (evidence['kind'] == 'exact_text' && a.end > a.start) {
      final text = card.text;
      if (a.end > text.length ||
          (a.quote.isNotEmpty && text.substring(a.start, a.end) != a.quote)) {
        return _EvidenceView.invalid(l10n.studyEvidenceStale);
      }
      if (card.type == 'pdf' && upright) {
        final lines = _textLines(card, a.start, a.end);
        if (lines.isNotEmpty) return _EvidenceView(card, lines);
      }
    }
    if (a.region != null && upright && card.type != 'video') {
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
    if ((evidence['status'], evidence['course_source']) case ('archived', final Map source)) {
      final from = source['time_start_ms'], to = source['time_end_ms'];
      if (from is int && to is int && to > from) return '${fmtClock(from)}–${fmtClock(to)}';
      if (source['page'] case final int page when page > 0) return l10n.studySourcePage(page);
    }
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

  /// A bound material's pill or a card's source, shown like a citation.
  Future<void> _focusSource(StudyAnchor anchor) => _followEvidence({
    'id': anchor.id,
    'kind': anchor.end > anchor.start && anchor.quote.isNotEmpty
        ? 'exact_text'
        : 'source',
    'status': 'verified',
    'anchor': anchor.json(),
  });

  /// A course passage is re-read by the daemon first; a second click while
  /// that runs joins it instead of importing the material twice.
  Future<void> _followCourseEvidence(Map evidence) {
    final source = Map<String, dynamic>.from(evidence['course_source'] as Map);
    final key =
        '${source['id']}:${source['fingerprint']}:${source['offset']}:${source['end']}';
    return _citations.pending.putIfAbsent(
      key,
      () => _resolveCourseEvidence(
        evidence,
        source,
      ).whenComplete(() => _citations.pending.remove(key)),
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
        await widget.api.resolveCanvasSource(widget.host.id, cited) as Map,
      );
      if (!mounted || document != d) return;
      final text = '${source['text'] ?? ''}';
      final path = '${source['video_path'] ?? source['path']}';
      final lecture = '${source['lecture_id']}';
      final page = (source['page'] as num? ?? 0).toInt();
      final exactPDF = source['kind'] == 'pdf' && page > 0;
      final video = source['video_path'] != null;
      final excerpt = !video && !exactPDF;
      final identity = excerpt
          ? 'excerpt:${source['id']}:${source['offset']}:${source['end']}:${source['fingerprint']}'
          : '';
      var card = d.cards
          .where(
            (c) =>
                c.originalPath == path &&
                c.sourceLectureId == lecture &&
                (excerpt
                    ? c.type == 'markdown' && c.documentId == identity
                    : c.type == (video ? 'video' : 'pdf') && !c.pageOnly),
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
          final id = studyId();
          card = StudyCard(
            id: id,
            type: 'markdown',
            layer: d.activeLayer,
            rect: _freeSpot(const Size(480, 360)),
            title: '${evidence['label'] ?? ''}',
            text: text,
            originalPath: path,
            sourceLectureId: lecture,
            documentId: identity,
            sources: [
              StudyAnchor(
                id: evidence['id'] as String,
                objectId: id,
                kind: 'text',
                workspaceId: widget.host.id,
                sourceLectureId: lecture,
                originalPath: path,
                quote: String.fromCharCodes(text.runes.take(2000)),
              ),
            ],
          );
        } else {
          final imported = await widget.api.importCanvasMaterial(
            widget.host.id,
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
            : '${(await widget.api.canvasPdfPage(widget.host.id, card.source, page) as Map)['text']}';
        if (!mounted || document != d) return;
        final words = text.trim();
        final at = words.isEmpty ? -1 : shown.indexOf(words);
        if (at >= 0) {
          start = at;
          end = at + words.length;
          quote = words;
        }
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
          workspaceId: widget.host.id,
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

  /// Validates, remembers the current view and carries it to [evidence].
  Future<void> _followEvidence(Map evidence) async {
    final d = document;
    if (d == null) return;
    var view = _evidenceView(evidence);
    if (view.problem != null) {
      _toast(view.problem!);
      return;
    }
    if (evidence['course_source'] is Map) {
      return _followCourseEvidence(evidence);
    }
    final historical = _recordingWithoutCard(evidence);
    if (historical != null) {
      await _followHistoricalRecording(d, historical);
      return;
    }
    final a = StudyAnchor.fromJson(evidence['anchor'] as Map? ?? const {});
    final card = view.card;
    final markdownPassage = a.id.startsWith('md-') &&
        card?.markdownReader == true;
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
      if (_usesHostRecording(card)) {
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
    if (card != null && view.rects.isNotEmpty && card.type == 'pdf') {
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
      if (_usesHostRecording(video)) {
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
      if (_archive.threads.containsKey(mark.thread)) {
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
