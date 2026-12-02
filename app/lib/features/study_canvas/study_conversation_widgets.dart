part of 'study_canvas.dart';

const double _innerRadius = Corners.xl - Space.md;

Color _wellOf(ColorScheme cs, {bool strong = false}) =>
    cs.brightness == Brightness.dark
    ? cs.surfaceBright.withValues(alpha: strong ? .55 : .38)
    : cs.surfaceContainerLowest.withValues(alpha: strong ? .94 : .78);

/// A tonal surface inside a glass pane. Unlike [GlassSurface] it does not
/// blur again, so nested content stays crisp and cheap.
class _Well extends StatelessWidget {
  const _Well({
    required this.radius,
    required this.color,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.outline,
  });
  final double radius;
  final Color color;
  final Color? outline;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(radius),
      side: outline == null
          ? BorderSide.none
          : BorderSide(color: outline!, width: 1.5),
    );
    return AnimatedContainer(
      duration: Motion.short3,
      decoration: ShapeDecoration(shape: shape, color: color),
      child: Material(
        type: MaterialType.transparency,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// 留在画布 on a finished answer; once pinned it turns into a way back to
/// the card instead of offering a second copy.
class _PinButton extends StatelessWidget {
  const _PinButton({
    super.key,
    required this.pinned,
    required this.onPin,
    required this.onShow,
  });
  final StudyCard? pinned;
  final VoidCallback onPin;
  final ValueChanged<StudyCard> onShow;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Motion.short4,
    switchInCurve: Motion.emphasizedDecelerate,
    switchOutCurve: Motion.emphasizedAccelerate,
    transitionBuilder: (child, a) => FadeTransition(
      opacity: a,
      child: ScaleTransition(
        scale: Tween(begin: .92, end: 1.0).animate(a),
        child: child,
      ),
    ),
    child: pinned == null
        ? TextButton.icon(
            key: const ValueKey('pin'),
            onPressed: onPin,
            icon: const Icon(Icons.push_pin_outlined, size: 18),
            label: Text(l10n.studyAnswerPin),
          )
        : TextButton.icon(
            key: const ValueKey('pinned'),
            onPressed: () => onShow(pinned!),
            icon: const Icon(Icons.check_rounded, size: 18),
            label: Text(l10n.studyAnswerShowPinned),
          ),
  );
}

/// An outline draft in the conversation: what it holds, how far its review
/// went and the way into 「审核提纲」.
class _OutlineCard extends StatelessWidget {
  const _OutlineCard({required this.owner, required this.turn, this.thread});
  final StudyCanvasState owner;
  final Map turn;
  final _CanvasThread? thread;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final p = outlineProposal(turn)!;
    final stats = outlineStats(
      p,
      owner._staleEvidence(studyTurnEvidence(turn) ?? const []),
    );
    final sections = (p['sections'] as List? ?? const []).length;
    final saved = p['state'] == 'accepted';
    return _Well(
      radius: _innerRadius,
      color: _wellOf(cs),
      padding: const EdgeInsets.fromLTRB(
        Space.lg,
        Space.md,
        Space.md,
        Space.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.format_list_bulleted_rounded,
                  size: 18,
                  color: cs.primary,
                ),
              ),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Text(
                  '${p['title']}',
                  style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: Space.sm),
              Text(
                saved ? l10n.outlineCardSaved : l10n.outlineCardDraft,
                style: tt.labelSmall?.copyWith(
                  color: saved ? cs.primary : cs.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.xs),
          Text(
            [
              l10n.outlineCardSummary(sections, stats.total),
              l10n.outlineReviewed(stats.reviewed, stats.total),
              if (stats.marks > 0) l10n.outlineMarksCount(stats.marks),
            ].join(' · '),
            style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: Space.sm),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FilledButton.tonalIcon(
              key: ValueKey('study-outline-review-${turn['id']}'),
              onPressed: thread == null
                  ? null
                  : () => owner._readOutline(thread!, turn),
              icon: const Icon(Icons.rate_review_outlined, size: 18),
              label: Text(l10n.outlineReadArchived),
            ),
          ),
        ],
      ),
    );
  }
}

/// A screenshot in a message or the composer: its exact pixels, opened full
/// size on tap. In the composer it can be removed; an upload in flight glows
/// like material being read, and a failed one retries on tap.
class _Shot extends StatelessWidget {
  const _Shot({
    super.key,
    required this.image,
    this.uploading = false,
    this.failed = false,
    this.onRemove,
    this.onRetry,
  });
  final ImageProvider image;
  final bool uploading, failed;
  final VoidCallback? onRemove, onRetry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final shape = BorderRadius.circular(Corners.sm);
    return SizedBox(
      width: 68,
      height: 50,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: ReadingGlow(
              active: uploading,
              radius: Corners.sm,
              child: Material(
                color: cs.surfaceContainerHighest,
                borderRadius: shape,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: failed
                      ? onRetry
                      : uploading
                      ? null
                      : () => _viewShot(context, image),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedOpacity(
                        opacity: uploading || failed ? .5 : 1,
                        duration: Motion.short4,
                        child: Image(
                          image: image,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          semanticLabel: l10n.studyShot,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.broken_image_outlined,
                            size: 18,
                            color: cs.outline,
                          ),
                        ),
                      ),
                      if (failed)
                        Tooltip(
                          message: l10n.studySnapshotRetry,
                          child: Icon(
                            Icons.refresh_rounded,
                            size: 20,
                            color: cs.error,
                          ),
                        ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: shape,
                          border: Border.all(
                            color: failed ? cs.error : cs.outlineVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (onRemove != null)
            Positioned(
              top: -Space.xs - 2,
              right: -Space.xs - 2,
              child: Tooltip(
                message: l10n.studySnapshotRemove,
                child: Material(
                  color: cs.surfaceContainerHighest,
                  shape: CircleBorder(
                    side: BorderSide(color: cs.outlineVariant),
                  ),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: onRemove,
                    child: const Padding(
                      padding: EdgeInsets.all(3),
                      child: Icon(Icons.close_rounded, size: 12),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

void _viewShot(BuildContext context, ImageProvider image) => showDialog<void>(
  context: context,
  useRootNavigator: true,
  barrierColor: Colors.black87,
  builder: (c) => Dialog.fullscreen(
    backgroundColor: Colors.transparent,
    child: Stack(
      children: [
        Positioned.fill(
          child: InteractiveViewer(
            maxScale: 6,
            child: Center(
              child: Image(image: image, fit: BoxFit.contain),
            ),
          ),
        ),
        Positioned(
          top: Space.lg,
          right: Space.lg,
          child: IconButton.filledTonal(
            tooltip: l10n.commonClose,
            onPressed: () => Navigator.pop(c),
            icon: const Icon(Icons.close_rounded),
          ),
        ),
      ],
    ),
  ),
);
