part of 'study_canvas.dart';

/// A source the quick composer will send.
class _Bound {
  const _Bound({
    required this.id,
    required this.label,
    required this.icon,
    this.detail = '',
    this.readable,
  });
  final String id, label, detail;
  final IconData icon;

  /// Readable text is present; false needs 「看图」; null is unknown.
  final bool? readable;
}

class _BoundChip extends StatelessWidget {
  const _BoundChip({required this.bound, this.onRemove});
  final _Bound bound;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final readable = bound.readable;
    return Container(
      key: ValueKey('study-bound-${bound.id}'),
      height: 30,
      padding: const EdgeInsetsDirectional.only(start: Space.sm),
      decoration: BoxDecoration(
        color: cs.onSurface.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(Corners.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(bound.icon, size: 14, color: cs.onSurfaceVariant),
          const SizedBox(width: Space.xs),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(
              bound.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.labelMedium,
            ),
          ),
          if (bound.detail.isNotEmpty) ...[
            const SizedBox(width: Space.xs),
            Text(
              bound.detail,
              style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
          if (readable != null) ...[
            const SizedBox(width: Space.xs),
            Tooltip(
              message: readable
                  ? l10n.studyBoundReadable
                  : l10n.studyBoundNeedsVision,
              child: Icon(
                readable
                    ? Icons.short_text_rounded
                    : Icons.image_search_rounded,
                size: 14,
                color: readable ? cs.primary : cs.tertiary,
              ),
            ),
          ],
          SizedBox.square(
            dimension: 30,
            child: IconButton(
              tooltip: l10n.studyBoundRemove,
              style: _canvasToolFeedback(context),
              padding: EdgeInsets.zero,
              iconSize: 14,
              onPressed: onRemove,
              icon: const Icon(Icons.close_rounded),
            ),
          ),
        ],
      ),
    );
  }
}

ButtonStyle _actionBarButtonStyle(BuildContext context, {Color? color}) =>
    _canvasToolFeedback(context, color: color, alert: color != null).copyWith(
      minimumSize: const WidgetStatePropertyAll(Size.zero),
      padding: const WidgetStatePropertyAll(EdgeInsets.zero),
    );

/// One action in the floating selection bar.
class _BarAction extends StatelessWidget {
  const _BarAction({
    this.label,
    this.color,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });
  final String? label;
  final Color? color;
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: TextButton(
      onPressed: onPressed,
      style: _actionBarButtonStyle(context, color: color).copyWith(
        textStyle: WidgetStatePropertyAll(
          Theme.of(context).textTheme.labelSmall,
        ),
      ),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16),
              if (label != null) ...[const SizedBox(width: 3), Text(label!)],
            ],
          ),
        ),
      ),
    ),
  );
}

/// Keeps selection controls next to the visible selection and clear of other docks.
/// Based on tldraw's contextual toolbar (https://tldraw.dev/examples/contextual-toolbar)
/// and Material 3's floating toolbar (https://m3.material.io/components/toolbars/guidelines).
class _FloatingLayout extends SingleChildLayoutDelegate {
  _FloatingLayout(
    this.anchor,
    this.topInset,
    this.obstacles, {
    this.keepAbove = false,
  });
  final Rect anchor;
  final double topInset;
  final bool keepAbove;

  /// Docks, the sidebar and other fixed controls it must not cover.
  final List<Rect> obstacles;
  static const gap = 8.0, edge = 12.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) =>
      BoxConstraints.loose(
        Size(
          math.max(0, c.maxWidth - 2 * edge),
          math.max(0, c.maxHeight - 2 * edge),
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size child) {
    final viewport = Rect.fromLTRB(
      edge,
      topInset + edge,
      size.width - edge,
      size.height - edge,
    );
    final free = studyFloatingPosition(
      anchor,
      keepAbove
          ? Rect.fromLTRB(
              viewport.left,
              viewport.top,
              viewport.right,
              math.min(viewport.bottom, anchor.top - gap),
            )
          : viewport,
      obstacles,
      child,
      gap: gap,
    );
    if (free != null) return free;
    final x = (anchor.center.dx - child.width / 2).clamp(
      edge,
      math.max(edge, size.width - child.width - edge),
    );
    final top = viewport.top, bottom = viewport.bottom;
    if (keepAbove) {
      // Near the window edge, keep the actions next to the top controls.
      final row = Rect.fromLTRB(
        viewport.left,
        top,
        viewport.right,
        math.min(bottom, top + child.height),
      );
      return studyFloatingPosition(anchor, row, obstacles, child, gap: gap) ??
          Offset(
            x.toDouble(),
            math.min(top, math.max(0.0, size.height - child.height)),
          );
    }
    var y = anchor.top - gap - child.height;
    if (y < top) y = anchor.bottom + gap;
    // Neither side has room: stay inside the window over the selection.
    if (y + child.height > bottom) {
      y = (anchor.top - gap - child.height).clamp(
        top,
        math.max(top, bottom - child.height),
      );
    }
    return Offset(x.toDouble(), y);
  }

  @override
  bool shouldRelayout(_FloatingLayout old) =>
      old.anchor != anchor ||
      old.topInset != topInset ||
      old.keepAbove != keepAbove ||
      !listEquals(old.obstacles, obstacles);
}

/// A short scale-and-fade as a floating control appears or changes mode.
class _Appear extends StatelessWidget {
  const _Appear({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    key: ValueKey(child.key),
    tween: Tween(begin: 0, end: 1),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : Motion.short4,
    curve: Motion.emphasizedDecelerate,
    builder: (_, t, child) => Opacity(
      opacity: t,
      child: Transform.scale(
        scale: .96 + .04 * t,
        alignment: Alignment.bottomRight,
        child: child,
      ),
    ),
    child: child,
  );
}

class _InteractionFeedback extends CustomPainter {
  _InteractionFeedback(this.state, Listenable repaint)
    : super(repaint: repaint);
  final StudyCanvasState state;
  @override
  void paint(Canvas canvas, Size size) {
    final s = state, d = s.document!;
    Offset screen(Offset p) => p * d.zoom + d.camera;
    final accent = state.chrome.accent;
    final line = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    void dash(Path path) {
      for (final metric in path.computeMetrics()) {
        for (var start = 0.0; start < metric.length; start += 10) {
          canvas.drawPath(
            metric.extractPath(start, math.min(start + 6, metric.length)),
            line,
          );
        }
      }
    }

    final loop = s._erasing ? s._eraserLasso : s._lasso;
    if (loop.length > 1 && !(s._lassoRectangle && !s._erasing)) {
      final path = Path()..addPolygon(loop.map(screen).toList(), s._erasing);
      if (s._erasing) {
        canvas.drawPath(path, Paint()..color = state.chrome.accentWash);
      }
      dash(path);
    } else {
      final r = s._marquee ?? (s._selectionReady ? null : s._sourceHighlight);
      if (r != null) {
        dash(
          Path()..addRect(
            Rect.fromPoints(screen(r.topLeft), screen(r.bottomRight)),
          ),
        );
      }
    }
    if (s._groupSelected &&
        !s._groupTransform &&
        !s._quickAsk &&
        !s._snapshotting) {
      final points = s._selectionPolygon.isEmpty
          ? s._rectCorners(s._selectionBounds!)
          : s._selectionPolygon;
      final session = s._transform.transformSession;
      dash(
        Path()..addPolygon([
          for (final point in points) screen(session?.project(point) ?? point),
        ], true),
      );
    }
    final cursor = s._eraserCursor;
    if (cursor != null &&
        (s._tool == StudyTool.eraser || s._temporaryEraser) &&
        s._eraserMode != 'lasso') {
      canvas.drawCircle(
        cursor,
        s._cursorRadius,
        Paint()..color = state.chrome.paper.withValues(alpha: .24),
      );
      canvas.drawCircle(
        cursor,
        s._cursorRadius,
        Paint()
          ..color = state.chrome.paper
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
      canvas.drawCircle(
        cursor,
        s._cursorRadius,
        Paint()
          ..color = state.chrome.inkSoft
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3,
      );
      if (s._temporaryEraser) {
        canvas.drawCircle(cursor, 2, Paint()..color = accent);
      }
    }
  }

  @override
  bool shouldRepaint(_InteractionFeedback old) => old.state != state;
}

/// A ring that fills under a finger resting on a card, so the hold that
/// lifts the card reads as deliberate rather than as a stall. It stays
/// hidden through the first moments, when most contacts become pans.
class _HoldCue extends StatelessWidget {
  const _HoldCue({required this.at});
  final ValueListenable<Offset?> at;

  static const double _size = 44;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Offset?>(
    valueListenable: at,
    builder: (context, p, _) => p == null
        ? const SizedBox.shrink()
        : Positioned(
            left: p.dx - _size / 2,
            top: p.dy - _size / 2,
            width: _size,
            height: _size,
            child: IgnorePointer(
              // A new hold starts a new fill.
              child: _HoldRing(key: ValueKey(p)),
            ),
          ),
  );
}

class _HoldRing extends StatefulWidget {
  const _HoldRing({super.key});
  @override
  State<_HoldRing> createState() => _HoldRingState();
}

class _HoldRingState extends State<_HoldRing>
    with SingleTickerProviderStateMixin {
  // Silent for the first quarter of the hold.
  static const _quiet = .25;
  late final _fill = AnimationController(
    vsync: this,
    duration: canvasCardHoldDelay,
  )..forward();

  @override
  void dispose() {
    _fill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return const SizedBox();
    final cs = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _fill,
      builder: (context, _) {
        final t = ((_fill.value - _quiet) / (1 - _quiet)).clamp(0.0, 1.0);
        return Opacity(
          opacity: Motion.emphasizedDecelerate.transform(
            (t * 4).clamp(0.0, 1.0),
          ),
          child: CustomPaint(
            painter: _RingPainter(
              Motion.emphasized.transform(t),
              cs.primary,
              cs.surface,
            ),
          ),
        );
      },
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.t, this.ink, this.halo);
  final double t;
  final Color ink, halo;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2 - 3;
    final c = size.center(Offset.zero);
    // A soft disc keeps the ring legible over any material.
    canvas.drawCircle(c, r + 2, Paint()..color = halo.withValues(alpha: .55));
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = ink.withValues(alpha: .18),
    );
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi / 2,
      2 * math.pi * t,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = ink,
    );
  }

  @override
  bool shouldRepaint(_RingPainter o) =>
      o.t != t || o.ink != ink || o.halo != halo;
}
