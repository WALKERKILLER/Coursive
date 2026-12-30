import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/api.dart';
import '../../../core/reference_navigation.dart';
import '../../../core/study_reference.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/states.dart';
import '../model/markdown_passage_locator.dart';
import '../model/study_document.dart';
import '../model/study_document_index.dart';
import 'canvas_config.dart';
import 'canvas_ports.dart';

typedef _Peek = ({AnchorLink edge, Offset position, bool drawer});

/// Links never own a second copy of a card. Re-resolve both ends on activation,
/// since the document can be edited or replaced while a preview is showing.
mixin StudyAnchorNavigation on EvidenceBase {
  final _peek = ValueNotifier<_Peek?>(null);
  StudyDocument? _indexed;
  int? _edit;
  late AnchorGraph _graph;
  final _hash = Expando<({String text, String hash})>();

  @override
  AnchorGraph get anchorGraph {
    final d = document!;
    if (d != _indexed || d.edit != _edit) {
      _indexed = d;
      _edit = d.edit;
      _graph = AnchorGraph(
        d.cards.where((c) => d.visible(c.layer)),
        canvasId: widget.canvasId,
        connections: d.connections,
      );
    }
    return _graph;
  }

  StudyCard? _card(Locator l) {
    if (l.canvasId.isNotEmpty && l.canvasId != widget.canvasId) return null;
    final d = document;
    final card = d?.cardById(l.card);
    return card != null && d!.visible(card.layer) && card.onCanvas ? card : null;
  }

  @override
  StudyAnchor? anchorAt(Locator point, String edgeId) {
    if (point.kind == 'ink' && point.strokeIds.every((id) => document?.strokeById(id) != null)) {
      return StudyAnchor(id: edgeId, objectId: '', kind: 'ink', strokeIds: point.strokeIds, inkRegion: point.region);
    }
    final c = _card(point);
    if (c == null) return null;
    final l = point.relocate(c.text);
    if (l == null) return null;
    if (l.kind == 'quiz_item' && (c.generation != 'desk-quiz' || l.itemIndex >= c.blocks.length)) return null;
    if (l.kind == 'pdf' && (c.type != 'pdfdoc' && c.type != 'pdf' || c.type == 'pdf' && c.page != l.page)) {
      return null;
    }
    if (l.kind == 'media' && c.type != 'lecture' && c.type != 'video') return null;
    String text = '', hash = '';
    if (l.kind == 'text') {
      text = c.text.substring(l.start, l.end);
      if (c.markdownReader) {
        if (_hash[c]?.text != c.text) _hash[c] = (text: c.text, hash: textFingerprint(c.text));
        hash = _hash[c]!.hash;
      }
    }
    return StudyAnchor(
      id: edgeId,
      objectId: c.id,
      workspaceId: widget.canvasId,
      kind: l.kind == 'media' ? 'video' : l.kind,
      start: l.start,
      end: l.end,
      quote: text,
      fingerprint: hash,
      page: l.page,
      region: l.region,
      timeStartMs: l.fromMs,
      timeEndMs: l.toMs,
    );
  }

  @override
  bool closeAnchor() {
    if (_peek.value == null) return false;
    _peek.value = null;
    return true;
  }

  @override
  void disposeAnchors() {
    _request++;
    _peek.dispose();
    masteredTerms.dispose();
  }

  // A null set means the local, per-canvas preference is off. No memory is
  // requested before explicit opt-in, and no note text is retained here.
  @override
  final ValueNotifier<Set<String>?> masteredTerms = ValueNotifier<Set<String>?>(null);
  int _request = 0;

  @override
  void resetMastery() {
    _request++;
    masteredTerms.value = null;
  }

  @override
  Future<void> refreshMastery() async {
    if (masteredTerms.value == null) return;
    final request = ++_request;
    final d = document;
    try {
      final memory = await widget.api.canvasMemory(widget.canvasId) as Map;
      if (!mounted || request != _request || d != document) return;
      final cards = memory['cards'] as Map? ?? const {};
      masteredTerms.value = {
        for (final c in d!.cards)
          if (c.termSlug.isNotEmpty && cards[c.id]?['mastery'] == 'mastered') c.id,
      };
    } catch (_) {
      if (!mounted || request != _request) return;
      resetMastery();
      toast(l10n.anchorMemoryUnavailable, kind: ToastKind.warning);
    }
  }

  bool _current(AnchorLink edge) => document != null && anchorGraph.outgoing(edge.source.card).contains(edge);

  @override
  void previewLink(AnchorLink edge, Offset global, {required bool tap}) {
    if (!mounted ||
        widget.fullscreen ||
        canvasScope.tools.activeTool != StudyTool.select ||
        canvasScope.input.pinching.value ||
        !_current(edge)) {
      return;
    }
    final previous = _peek.value;
    if (previous?.drawer == true) return;
    if (previous?.edge == edge) {
      if (tap) _jump(edge);
      return;
    }
    if (edge.target.canvasId.isNotEmpty && edge.target.canvasId != widget.canvasId) {
      if (tap) openRef(context, CanvasRef.at(widget.canvasId, edge.target));
      return;
    }
    if (edge.target.kind != 'ink' && _card(edge.target) == null) {
      if (tap) toast(l10n.studyEvidenceMissing, kind: ToastKind.warning);
      return;
    }
    final root = context.findRenderObject() as RenderBox;
    _peek.value = (edge: edge, position: root.globalToLocal(global), drawer: false);
  }

  void _jump(AnchorLink edge, {bool reverse = false}) {
    closeAnchor();
    final start = reverse ? edge.target : edge.source;
    final end = reverse ? edge.source : edge.target;
    final origin = anchorAt(start, edge.id), target = anchorAt(end, edge.id);
    if (!_current(edge) || origin == null || target == null) {
      toast(l10n.studyEvidenceStale, kind: ToastKind.warning);
      return;
    }
    unawaited(
      followEvidence({
        'kind': end.kind == 'text' ? 'exact_text' : target.kind,
        'anchor': target.json(),
        if (end.kind == 'quiz_item') 'item_index': end.itemIndex,
      }, origin: origin),
    );
  }

  void _pin(AnchorLink edge) {
    final d = document;
    final source = _card(edge.source), term = _card(edge.target);
    closeAnchor();
    if (d == null ||
        !_current(edge) ||
        source == null ||
        term == null ||
        term.termSlug.isEmpty ||
        !d.canTransformCard(term) ||
        term == source) {
      toast(l10n.studyEvidenceStale, kind: ToastKind.warning);
      return;
    }
    final from = term.rect;
    final bounds = source.visualBounds;
    final left = bounds.right + 32;
    var top = bounds.top;
    final box = term.visualBounds;
    final obstacles =
        [
            for (final c in d.cards)
              if (c != term && c.onCanvas) c.visualBounds,
            for (final p in d.pluginObjects) p.rect,
            for (final stroke in d.strokes)
              if (stroke.anchor != term.id) stroke.bounds,
          ].where((r) => r.right > left - 16 && r.left < left + box.width + 16).toList()
          ..sort((a, b) => a.top.compareTo(b.top));
    for (final r in obstacles) {
      if (r.bottom + 16 > top && r.top < top + box.height + 16) top = r.bottom + 16;
    }
    final to = from.shift(Offset(left, top) - box.topLeft);
    if (from != to) {
      d.checkpoint();
      d.transformCards({term.id}, from, to);
      canvasScope.scene.invalidateScene();
    }
    final moved = anchorGraph
        .outgoing(source.id)
        .where((link) => link.id == edge.id && link.target.card == term.id)
        .firstOrNull;
    if (moved != null) _jump(moved);
  }

  @override
  Widget anchorOverlay() => Positioned.fill(
    child: ValueListenableBuilder<_Peek?>(
      valueListenable: _peek,
      builder: (context, peek, _) {
        if (peek == null || !_current(peek.edge)) return const SizedBox.shrink();
        final edge = peek.edge;
        final card = _card(edge.target);
        if (card == null || canvasScope.transfer.snapshotting) return const SizedBox.shrink();
        final term = card.termSlug.isNotEmpty && card.termScope.isNotEmpty;
        final colors = Theme.of(context).colorScheme;
        final title = card.title.isEmpty ? card.termSlug : card.title;
        final surface = TapRegion(
          groupId: this,
          onTapOutside: (_) => closeAnchor(),
          child: Material(
            key: ValueKey(peek.drawer ? 'anchor-drawer' : 'anchor-preview'),
            color: colors.surfaceContainerHigh,
            elevation: 6,
            borderRadius: Corners.all(Corners.lg + Space.xxs),
            clipBehavior: Clip.antiAlias,
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.commonClose,
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: closeAnchor,
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: peek.drawer
                        ? SelectableText(card.text)
                        : Text(edge.preview, maxLines: 4, overflow: TextOverflow.ellipsis),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    children: [
                      TextButton.icon(
                        key: const ValueKey('anchor-jump'),
                        onPressed: () => _jump(edge),
                        icon: const Icon(Icons.arrow_outward_rounded, size: 18),
                        label: Text(l10n.anchorJump),
                      ),
                      if (term && !peek.drawer)
                        TextButton.icon(
                          key: const ValueKey('anchor-read-term'),
                          onPressed: () => _peek.value = (edge: edge, position: peek.position, drawer: true),
                          icon: const Icon(Icons.menu_book_outlined, size: 18),
                          label: Text(l10n.anchorReadTerm),
                        ),
                      if (term && peek.drawer)
                        TextButton.icon(
                          key: const ValueKey('anchor-pin'),
                          onPressed: document!.canTransformCard(card) ? () => _pin(edge) : null,
                          icon: const Icon(Icons.push_pin_outlined, size: 18),
                          label: Text(l10n.anchorPin),
                        ),
                    ],
                  ),
                  if (peek.drawer) ...[
                    ValueListenableBuilder<Set<String>?>(
                      valueListenable: masteredTerms,
                      builder: (_, ids, _) => SwitchListTile.adaptive(
                        key: const ValueKey('anchor-dim'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(l10n.anchorDim, style: Theme.of(context).textTheme.bodyMedium),
                        value: ids != null,
                        onChanged: (value) {
                          if (!value) {
                            resetMastery();
                          } else {
                            masteredTerms.value = const {};
                            unawaited(refreshMastery());
                          }
                        },
                      ),
                    ),
                    const Divider(),
                    Text(l10n.anchorBacklinks, style: Theme.of(context).textTheme.labelLarge),
                    for (final link in anchorGraph.backlinks(card.id))
                      if (_card(link.source) case final source?)
                        TextButton(
                          key: ValueKey('anchor-backlink/${link.id}'),
                          onPressed: () => _jump(link, reverse: true),
                          child: Text(
                            source.title.isEmpty ? link.preview : source.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                  ],
                ],
              ),
            ),
          ),
        );
        if (peek.drawer) {
          return SafeArea(
            child: Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: SizedBox(width: 360, height: double.infinity, child: surface),
              ),
            ),
          );
        }
        return CustomSingleChildLayout(delegate: _PreviewLayout(peek.position), child: surface);
      },
    ),
  );
}

class _PreviewLayout extends SingleChildLayoutDelegate {
  _PreviewLayout(this.at);
  final Offset at;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final width = math.max(0.0, math.min(316.0, constraints.maxWidth - 16));
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: math.max(0, math.max(at.dy, constraints.maxHeight - at.dy) - 30),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final x = (at.dx - 36).clamp(8.0, math.max(8.0, size.width - childSize.width - 8)).toDouble();
    final bottom = at.dy + 20;
    return Offset(
      x,
      bottom + childSize.height <= size.height - 8 ? bottom : math.max(8.0, at.dy - 20 - childSize.height),
    );
  }

  @override
  bool shouldRelayout(_PreviewLayout oldDelegate) => at != oldDelegate.at;
}

mixin StudySourceNavigation on EvidenceBase {
  @override
  /// A bound material's pill or a card's source, shown like a citation.
  Future<void> focusSource(StudyAnchor anchor) => followEvidence({
    'id': anchor.id,
    'kind': anchor.end > anchor.start && anchor.quote.isNotEmpty ? 'exact_text' : 'source',
    'status': 'verified',
    'anchor': anchor.json(),
  });

  @override
  bool showCanvasRecording(String lecture, int? time, {bool play = false}) {
    final d = document!;
    if (lecture.isEmpty) return false;
    final available = d.cards.where((card) => card.onCanvas && d.visible(card.layer));
    final isCurrent = lecture == widget.player?.lectureId;
    final videos = available.where((c) => c.type == 'video');
    final local = videos
        .where((c) => c.generation != 'desk-lecture' && (c.sourceLectureId == lecture || c.mediaRef?.id == lecture))
        .firstOrNull;
    final lesson = isCurrent ? available.where((c) => c.type == 'lecture').firstOrNull : null;
    final online = videos
        .where((c) => c.generation == 'desk-lecture' && canvasScope.media.lectureLinks.recordingId(c) == lecture)
        .firstOrNull;
    final card = local ?? lesson ?? online;
    if (card == null) return false;
    if (card == online || play && time != null) {
      canvasScope.media.focusDocumentTarget(card);
      if (card == local) {
        unawaited(canvasScope.reader.openVideo(card, expanded: false, at: time));
      } else if (card == lesson && widget.ctl.media?.transcriptOnly == true) {
        if (widget.ctl.media?.sourceAt(time ?? 0) == null) {
          toast(l10n.studyVideoUnavailable, kind: ToastKind.warning);
        } else {
          unawaited(widget.ctl.openCitedTime(time ?? 0));
        }
      } else if (card == lesson && widget.ctl.source != null) {
        unawaited(
          widget.ctl.playFrom(time ?? 0).catchError((_) {
            if (mounted) toast(l10n.studyVideoUnavailable, kind: ToastKind.warning);
          }),
        );
      } else {
        unawaited(canvasScope.desk.openDeskTime(lecture, time, waitForFocus: true));
      }
      return true;
    }
    if (card == lesson && time != null && widget.ctl.lecture?.has('video') == false) return false;
    showCanvasReference(card, time: time);
    return true;
  }

  @override
  bool followCanvasReference(CoursiveRef ref, String lecture) {
    if (ref is CanvasRef && ref.canvasId == widget.canvasId) {
      final card = document?.cardById(ref.cardId);
      if (ref.locator case final point?) {
        final anchor = anchorAt(point, studyId());
        if (anchor != null) {
          unawaited(focusSource(anchor));
          return true;
        }
        toast(l10n.studyEvidenceStale, kind: ToastKind.warning);
        return true;
      }
      if (!ref.ink && card != null && card.onCanvas && document!.visible(card.layer)) {
        final page = ref.page, seconds = ref.seconds;
        if (page != null && page > 0 && page <= card.pageCount && (card.type == 'pdfdoc' || card.type == 'pdf')) {
          unawaited(focusSource(StudyAnchor(id: studyId(), objectId: card.id, kind: 'pdf', page: page)));
          return true;
        }
        if (seconds != null && seconds >= 0 && seconds <= 604800 && (card.type == 'lecture' || card.type == 'video')) {
          showCanvasReference(card, time: seconds * 1000);
          return true;
        }
      }
      return canvasScope.transfer.showExportTarget(ref.targetId);
    }
    if (ref is TimeRef && ref.quote == null) {
      return showCanvasRecording(ref.lectureId.isEmpty ? lecture : ref.lectureId, ref.startMs ?? ref.seconds * 1000);
    }
    if (ref is LectureRef) return showCanvasRecording(ref.lectureId, null);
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
    showCanvasReference(card);
    return true;
  }

  @override
  void showCanvasReference(StudyCard card, {int? time}) {
    if (canvasScope.reader.focusedMaterial != null) {
      update(() {
        canvasScope.reader.focusedMaterial = null;
        canvasScope.reader.returnToMaterial = null;
      });
    }
    if (card.collapsed && document!.editable(card.layer)) {
      canvasScope.scene.setCardCollapsed(card, false);
      document!.changed();
    }
    unawaited(
      focusSource(
        StudyAnchor(id: studyId(), objectId: card.id, kind: time == null ? 'source' : 'video', timeStartMs: time ?? 0),
      ),
    );
  }

  @override
  /// A course passage is re-read by the daemon first; a second click while
  /// that runs joins it instead of importing the material twice.
  Future<void> followCourseEvidence(Map evidence) {
    final source = Map<String, dynamic>.from(evidence['course_source'] as Map);
    final key = '${source['id']}:${source['fingerprint']}:${source['offset']}:${source['end']}';
    return sourceNavigations.putIfAbsent(
      key,
      () => _resolveCourseEvidence(evidence, source).whenComplete(() => sourceNavigations.remove(key)),
    );
  }

  /// Finds the card holding a cited course passage, importing the material
  /// once, and follows the passage there. A changed file is reported, not
  /// guessed at.
  Future<void> _resolveCourseEvidence(Map evidence, Map<String, dynamic> cited) async {
    final d = document!;
    try {
      final source = Map<String, dynamic>.from(await widget.api.resolveStudySource(widget.canvasId, cited) as Map);
      if (!mounted || document != d) return;
      final text = '${source['text'] ?? ''}';
      if (source['offset_unit'] != null &&
          (source['offset_unit'] != 'utf16' || source['end'] != (source['offset'] as int) + text.length)) {
        throw const FormatException('Invalid UTF-16 evidence span');
      }
      final path = '${source['video_path'] ?? source['path']}';
      final lecture = '${source['lecture_id']}';
      final page = (source['page'] as num? ?? 0).toInt();
      final exactPDF = source['kind'] == 'pdf' && page > 0;
      final video = source['video_path'] != null;
      if (video && (source['time_end_ms'] as num? ?? 0) > (source['time_start_ms'] as num? ?? 0)) {
        final time = (source['time_start_ms'] as num? ?? 0).toInt();
        if (!showCanvasRecording(lecture, time)) {
          await canvasScope.reader.playReadingReference(lecture, time);
        }
        return;
      }
      final excerpt = !video && !exactPDF;
      final identity = excerpt
          ? 'excerpt:${source['id']}:${source['offset']}:${source['end']}:${source['fingerprint']}'
          : '';
      final legacyIdentity = 'excerpt:${source['id']}:${source['offset']}:${source['fingerprint']}';
      var card = d.cards
          .where(
            (c) =>
                c.originalPath == path &&
                c.sourceLectureId == lecture &&
                (excerpt
                    ? (c.documentId == identity ||
                          // Legacy cards omitted the end offset. Reuse only an
                          // unchanged full excerpt, never a shorter prefix.
                          c.documentId == legacyIdentity && c.contentText == text)
                    : c.type == (video ? 'video' : 'pdfdoc')),
          )
          .firstOrNull;
      if (card != null && !d.visible(card.layer)) {
        throw FormatException(l10n.studyEvidenceMissing);
      }
      if (card == null) {
        if (!d.editable(d.activeLayer)) throw FormatException(l10n.studyLocked);
        if (!d.canAddObjects()) throw FormatException(l10n.studyCardLimit);
        if (excerpt) {
          card = StudyCard(
            id: studyId(),
            type: 'text',
            layer: d.activeLayer,
            rect: canvasScope.drawer.freeSpot(const Size(480, 360)),
            title: '${evidence['label'] ?? ''}',
            text: text,
            originalPath: path,
            sourceLectureId: lecture,
            documentId: identity,
          );
        } else {
          final imported = await widget.api.importStudyMaterial(widget.canvasId, path);
          if (!mounted || document != d) return;
          card = StudyCard.fromJson((imported['objects'] as List).first as Map);
          card.layer = d.activeLayer;
          card.rect = canvasScope.drawer.freeSpot(card.rect.size);
        }
        if (!d.editable(card.layer)) throw FormatException(l10n.studyLocked);
        if (!d.canAddObjects()) throw FormatException(l10n.studyCardLimit);
        d.checkpoint();
        d.cards.add(card);
        d.changed();
        if (!await canvasScope.mount.flush() || !mounted || document != d) return;
        update(() {});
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
      await followEvidence({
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
        toast(e.status == 409 ? l10n.studyEvidenceStale : l10n.studyCitationUnavailable);
      }
    } catch (e) {
      if (mounted) {
        toast(e is FormatException ? e.message : l10n.studyCitationUnavailable);
      }
    }
  }
}
