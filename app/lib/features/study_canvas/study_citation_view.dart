part of 'study_canvas.dart';

class _CitationMark extends StatefulWidget {
  const _CitationMark({
    required this.owner,
    required this.evidence,
    required this.number,
  });
  final StudyCanvasState owner;
  final Map evidence;
  final int number;

  @override
  State<_CitationMark> createState() => _CitationMarkState();
}

class _CitationMarkState extends State<_CitationMark> {
  final _link = LayerLink();
  final _portal = OverlayPortalController();
  bool _hover = false, _focus = false, _pinned = false;
  PointerDeviceKind? _kind;

  StudyCanvasState get owner => widget.owner;

  void _sync() {
    final open = _hover || _focus || _pinned;
    open ? _portal.show() : _portal.hide();
    if (open) {
      owner._previewEvidence(widget.evidence);
    } else if (owner._citations.focus.value == widget.evidence &&
        !owner._citations.landing.isAnimating) {
      owner._previewEvidence(null);
    }
    setState(() {});
  }

  /// Centred over the mark, but slid sideways to stay 12 dp inside the
  /// screen: on a phone a mark near the edge has no room for half a preview.
  double _previewShift(BuildContext overlay) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return 0;
    final width = MediaQuery.sizeOf(overlay).width;
    final x = box.localToGlobal(box.size.topCenter(Offset.zero)).dx;
    const half = _CitationPreview.maxWidth / 2, edge = 12.0;
    if (width < 2 * (half + edge)) return width / 2 - x;
    if (x - half < edge) return edge - (x - half);
    if (x + half > width - edge) return width - edge - (x + half);
    return 0;
  }

  void _follow() {
    _pinned = _hover = _focus = false;
    _portal.hide();
    unawaited(owner._followEvidence(widget.evidence));
    setState(() {});
  }

  @override
  void dispose() {
    if (owner._citations.focus.value == widget.evidence &&
        !owner._citations.landing.isAnimating) {
      owner._citations.focus.value = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final base = DefaultTextStyle.of(context).style;
    final size = base.fontSize ?? 14;
    final problem = owner.document == null
        ? null
        : owner._evidenceView(widget.evidence).problem;
    final active = _hover || _focus || _pinned;
    final mark = AnimatedContainer(
      duration: Motion.short3,
      constraints: BoxConstraints(minWidth: size * 1.05),
      padding: const EdgeInsets.symmetric(horizontal: 3.5, vertical: .5),
      decoration: BoxDecoration(
        color: problem != null
            ? cs.onSurface.withValues(alpha: .06)
            : active
            ? cs.primary
            : cs.primary.withValues(alpha: .1),
        borderRadius: BorderRadius.circular(Corners.full),
      ),
      child: Text(
        '${widget.number}',
        textAlign: TextAlign.center,
        style: base.copyWith(
          fontSize: size * .68,
          height: 1.25,
          fontWeight: FontWeight.w700,
          fontFeatures: const [ui.FontFeature.tabularFigures()],
          color: problem != null
              ? cs.outline
              : active
              ? cs.onPrimary
              : cs.primary,
          decoration: problem != null ? TextDecoration.lineThrough : null,
        ),
      ),
    );
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (overlay) => CompositedTransformFollower(
        link: _link,
        targetAnchor: Alignment.topCenter,
        followerAnchor: Alignment.bottomCenter,
        offset: Offset(_previewShift(overlay), -Space.xs),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: TapRegion(
            groupId: this,
            onTapOutside: (_) {
              if (!_pinned) return;
              _pinned = false;
              _sync();
            },
            child: IgnorePointer(
              ignoring: !_pinned,
              child: _CitationPreview(
                owner: owner,
                evidence: widget.evidence,
                number: widget.number,
                problem: problem,
                onLocate: _pinned && problem == null ? _follow : null,
              ),
            ),
          ),
        ),
      ),
      child: CompositedTransformTarget(
        link: _link,
        child: TapRegion(
          groupId: this,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) {
              _hover = true;
              _sync();
            },
            onExit: (_) {
              _hover = false;
              _sync();
            },
            child: Listener(
              onPointerDown: (e) => _kind = e.kind,
              child: FocusableActionDetector(
                onShowFocusHighlight: (v) {
                  _focus = v;
                  _sync();
                },
                actions: {
                  ActivateIntent: CallbackAction<ActivateIntent>(
                    onInvoke: (_) {
                      _follow();
                      return null;
                    },
                  ),
                },
                child: Semantics(
                  button: true,
                  label: l10n.studyEvidenceSemantics(
                    widget.number,
                    owner._evidenceLocator(widget.evidence),
                  ),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (_kind == PointerDeviceKind.touch) {
                        _pinned = !_pinned;
                        _sync();
                      } else {
                        _follow();
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1.5),
                      child: Transform.translate(
                        offset: Offset(0, -size * .32),
                        child: mark,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What a citation points at: where, the quoted words, and whether it still holds.
class _CitationPreview extends StatelessWidget {
  const _CitationPreview({
    required this.owner,
    required this.evidence,
    required this.number,
    required this.problem,
    this.onLocate,
  });
  final StudyCanvasState owner;
  final Map evidence;
  final int number;
  final String? problem;
  final VoidCallback? onLocate;

  static const double maxWidth = 300;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final quote = '${(evidence['anchor'] as Map?)?['quote'] ?? ''}'.trim();
    final label = '${evidence['label'] ?? ''}';
    final locator = owner._evidenceLocator(evidence);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: maxWidth),
      child: GlassSurface(
        depth: GlassDepth.float,
        radius: Corners.md,
        padding: const EdgeInsets.fromLTRB(
          Space.md,
          Space.sm,
          Space.md,
          Space.sm,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                if (label.isNotEmpty && label != locator) label,
                locator,
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            if (quote.isNotEmpty) ...[
              const SizedBox(height: Space.xs),
              DecoratedBox(
                decoration: BoxDecoration(
                  border: BorderDirectional(
                    start: BorderSide(
                      color: cs.primary.withValues(alpha: .5),
                      width: 2,
                    ),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: Space.sm),
                  child: Text(
                    quote,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodySmall?.copyWith(height: 1.5),
                  ),
                ),
              ),
            ] else if (evidence['kind'] == 'visual_observation') ...[
              const SizedBox(height: Space.xs),
              Text(l10n.studyEvidenceSeenBody, style: tt.bodySmall),
            ],
            if (problem != null) ...[
              const SizedBox(height: Space.xs),
              Text(problem!, style: tt.labelSmall?.copyWith(color: cs.error)),
            ],
            if (onLocate != null)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: onLocate,
                  icon: const Icon(Icons.my_location_rounded, size: 16),
                  label: Text(l10n.studyEvidenceLocate),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// How much of an answer rests on material: passages, transcript lines and
/// inspected images, and how many of those no longer hold.
class _Provenance extends StatelessWidget {
  const _Provenance({
    required this.owner,
    required this.evidence,
    required this.suggestions,
    required this.onFollowup,
    this.onOutline,
    this.trailing,
  });
  final StudyCanvasState owner;
  final List<Map> evidence;
  final List suggestions;
  final ValueChanged<String>? onFollowup;

  /// Starts 「整理为复习提纲」 after the learner confirms its sources.
  final VoidCallback? onOutline;

  /// Sits at the end of the coverage line (the pin button).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    int count(String kind) => evidence.where((e) => e['kind'] == kind).length;
    final stale = owner.document == null
        ? 0
        : evidence.where((e) => owner._evidenceView(e).problem != null).length;
    final parts = [
      if (count('exact_text') > 0)
        l10n.studyCoveragePassages(count('exact_text')),
      if (count('timestamped_transcript') > 0)
        l10n.studyCoverageTranscript(count('timestamped_transcript')),
      if (count('visual_observation') > 0)
        l10n.studyCoverageVisual(count('visual_observation')),
    ];
    final byId = {for (final e in evidence) '${e['id']}': e};
    final next = [
      for (final s in suggestions.whereType<Map>())
        if (s['kind'] == 'open_source' && byId.containsKey(s['evidence_id']))
          ActionChip(
            avatar: const Icon(Icons.north_east_rounded, size: 16),
            label: Text(
              l10n.studySuggestOpen(
                owner._evidenceLocator(byId[s['evidence_id']]!),
              ),
            ),
            visualDensity: VisualDensity.compact,
            onPressed: () =>
                unawaited(owner._followEvidence(byId[s['evidence_id']]!)),
          )
        else if (onFollowup != null && s['kind'] == 'ask_followup' && '${s['text'] ?? ''}'.isNotEmpty)
          ActionChip(
            avatar: const Icon(
              Icons.subdirectory_arrow_right_rounded,
              size: 16,
            ),
            label: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: Text(
                '${s['text']}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            tooltip: l10n.studySuggestFollowupHint,
            visualDensity: VisualDensity.compact,
            onPressed: () => onFollowup!('${s['text']}'),
          )
        else if (s['kind'] == 'propose_outline' && onOutline != null)
          ActionChip(
            key: const ValueKey('study-suggest-outline'),
            avatar: const Icon(Icons.format_list_bulleted_rounded, size: 16),
            label: Text(l10n.outlineAsk),
            tooltip: l10n.outlineAskHint,
            visualDensity: VisualDensity.compact,
            onPressed: onOutline,
          ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                parts.isEmpty
                    ? l10n.studyCoverageNone
                    : [
                        l10n.studyCoverageLead(parts.join(' · ')),
                        if (stale > 0) l10n.studyCoverageStale(stale),
                      ].join(' · '),
                key: const ValueKey('study-coverage'),
                style: tt.labelSmall?.copyWith(
                  color: stale > 0 ? cs.error : cs.onSurfaceVariant,
                ),
              ),
            ),
            ?trailing,
          ],
        ),
        if (next.isNotEmpty) ...[
          const SizedBox(height: Space.sm),
          Wrap(spacing: Space.xs, runSpacing: Space.xs, children: next),
        ],
      ],
    );
  }
}

/// Lights the cited material like a highlighter pass; material outside the
/// view gets a small marker on the nearest edge instead.
class _EvidencePainter extends CustomPainter {
  _EvidencePainter(this.s)
    : super(
        repaint: Listenable.merge([
          s._view.revision,
          s._scene,
          s._citations.focus,
          s._citations.sweep,
          s._citations.landing,
        ]),
      );
  final StudyCanvasState s;

  @override
  void paint(Canvas canvas, Size size) {
    final evidence = s._citations.focus.value, d = s.document;
    if (evidence == null || d == null) return;
    final view = s._evidenceView(evidence);
    if (view.problem != null || view.bounds == null) return;
    final landing = s._citations.landing;
    // A followed citation stays lit while the eye settles, then fades.
    final fade = landing.value == 0
        ? 1.0
        : 1 -
              Curves.easeIn.transform(
                ((landing.value - .65) / .35).clamp(0, 1),
              );
    if (fade <= 0) return;
    final sweep = Motion.emphasizedDecelerate.transform(s._citations.sweep.value);
    final accent = s.chrome.accent;
    Rect screen(Rect r) => Rect.fromPoints(
      r.topLeft * d.zoom + d.camera,
      r.bottomRight * d.zoom + d.camera,
    );
    final bounds = screen(view.bounds!);
    final visible = (Offset.zero & size).deflate(Space.sm);
    if (!visible.overlaps(bounds)) {
      _edge(
        canvas,
        visible,
        bounds,
        s._evidenceLocator(evidence),
        accent,
        fade,
      );
      return;
    }
    if (view.rects.isEmpty) {
      // A whole card, or a page the card is not showing yet.
      final card = RRect.fromRectAndRadius(
        bounds.inflate(4),
        const Radius.circular(Corners.md),
      );
      canvas.drawRRect(
        card,
        Paint()
          ..color = accent.withValues(alpha: .18 * fade)
          ..maskFilter = const MaskFilter.blur(BlurStyle.outer, 10),
      );
      canvas.drawRRect(
        card,
        Paint()
          ..color = accent.withValues(alpha: .8 * fade)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      if (view.page > 0) {
        _label(
          canvas,
          bounds.topRight + const Offset(-Space.sm, Space.sm),
          s._evidenceLocator(evidence),
          accent,
          fade,
          alignEnd: true,
        );
      }
      return;
    }
    final region = evidence['kind'] != 'exact_text';
    for (final r in view.rects.map(screen)) {
      final lit = Rect.fromLTWH(
        r.left - 2,
        r.top - 1,
        (r.width + 4) * sweep,
        r.height + 2,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(lit, const Radius.circular(3)),
        Paint()..color = accent.withValues(alpha: (region ? .1 : .24) * fade),
      );
      if (region) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            r.inflate(2),
            const Radius.circular(Corners.xs),
          ),
          Paint()
            ..color = accent.withValues(alpha: .85 * fade)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
    }
  }

  void _edge(
    Canvas canvas,
    Rect visible,
    Rect target,
    String text,
    Color accent,
    double fade,
  ) {
    final c = visible.center, t = target.center;
    final v = t - c;
    // Where the ray from the centre to the target leaves the visible area.
    final kx = v.dx == 0
        ? double.infinity
        : (visible.width / 2 - 28) / v.dx.abs();
    final ky = v.dy == 0
        ? double.infinity
        : (visible.height / 2 - 20) / v.dy.abs();
    final at = c + v * math.min(kx, ky);
    final angle = math.atan2(v.dy, v.dx);
    canvas.drawCircle(
      at,
      14,
      Paint()..color = accent.withValues(alpha: .92 * fade),
    );
    canvas.save();
    canvas.translate(at.dx, at.dy);
    canvas.rotate(angle);
    canvas.drawPath(
      Path()
        ..moveTo(5, 0)
        ..lineTo(-3, -4.5)
        ..lineTo(-3, 4.5)
        ..close(),
      Paint()..color = s.chrome.paper.withValues(alpha: fade),
    );
    canvas.restore();
    final end = v.dx > 0;
    _label(
      canvas,
      at + Offset(end ? -20 : 20, 0),
      text,
      accent,
      fade,
      alignEnd: end,
      middle: true,
    );
  }

  void _label(
    Canvas canvas,
    Offset at,
    String text,
    Color accent,
    double fade, {
    bool alignEnd = false,
    bool middle = false,
  }) {
    if (text.isEmpty) return;
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: s.chrome.paper.withValues(alpha: fade),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 180);
    final box = Rect.fromLTWH(
      alignEnd ? at.dx - painter.width - 16 : at.dx,
      middle ? at.dy - (painter.height + 6) / 2 : at.dy,
      painter.width + 16,
      painter.height + 6,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, const Radius.circular(Corners.full)),
      Paint()..color = accent.withValues(alpha: .92 * fade),
    );
    painter.paint(canvas, box.topLeft + const Offset(8, 3));
    painter.dispose();
  }

  @override
  bool shouldRepaint(_EvidencePainter old) => old.s != s;
}
