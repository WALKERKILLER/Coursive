import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/glass.dart';
import '../../../theme/tokens.dart';
import '../model/study_card.dart';
import '../model/study_document.dart';
import 'reading_glow.dart';

IconData _sourceIcon(Map source) => switch ('${source['kind']}') {
  'video' => Icons.smart_display_outlined,
  'ink' => Icons.gesture_rounded,
  'image' || 'region' || 'visual' => Icons.crop_rounded,
  'text' || 'note' => Icons.notes_rounded,
  _ => Icons.description_outlined,
};

/// What the agent is doing now, from the last step of its trace.
String stepLabel(Map? live, List sources) {
  final trace = live?['trace'] as List? ?? const [];
  if (trace.isEmpty) return l10n.studyAgentPreparing;
  final step = trace.last as Map;
  final id = '${step['source_id'] ?? ''}';
  final source = sources.cast<Map>().where((s) => '${s['id']}' == id).firstOrNull;
  final label = '${source?['label'] ?? ''}';
  switch ('${step['tool']}') {
    case 'search_course_materials':
      return l10n.studyAgentSearchingCourse;
    case 'read_course_source':
      return l10n.studyAgentReadingCourse;
    case 'inspect_snapshot':
      return l10n.studyAgentLookingShot;
    case 'validate_citations':
      return l10n.studyAgentCheckingQuotes;
  }
  if (label.isEmpty) {
    return step['tool'] == 'get_canvas_context' ? l10n.studyAgentLookingAround : l10n.studyAgentThinking;
  }
  return switch ('${step['tool']}') {
    'get_video_context' => l10n.studyAgentListening(label),
    'prepare_video_clip' => l10n.studyAgentTranscribing(label),
    'inspect_canvas_region' => l10n.studyAgentLooking(label),
    _ => l10n.studyAgentReading(label),
  };
}

/// The card ids the agent is reading right now.
Set<String> readingNow(Map? live, List sources) {
  final trace = live?['trace'] as List? ?? const [];
  if (trace.isEmpty || '${(trace.last as Map)['status']}' != 'running') {
    return const {};
  }
  final id = '${(trace.last as Map)['source_id'] ?? ''}';
  return {
    for (final s in sources.cast<Map>())
      if ('${s['id']}' == id && (s['anchor'] as Map?)?['objectId'] != null) '${(s['anchor'] as Map)['objectId']}',
  };
}

/// The stage: header, conversation and composer at the bottom centre, with
/// the threads to bound cards painted behind them.
class CanvasSourceTray extends StatefulWidget {
  const CanvasSourceTray({
    super.key,
    required this.sources,
    required this.loading,
    required this.reading,
    required this.build,
    required this.trailing,
  });

  final List<Map> sources;
  final bool loading;

  /// Card ids being read now.
  final Set<String> reading;
  final Widget Function(Map source, {required bool row}) build;
  final List<Widget> trailing;

  @override
  State<CanvasSourceTray> createState() => _SourceTrayState();
}

class _SourceTrayState extends State<CanvasSourceTray> {
  bool _open = false;
  bool _folded = false;

  bool _isReading(Map s) => widget.reading.contains('${(s['anchor'] as Map?)?['objectId']}');

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sources = widget.sources;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 36,
          child: Row(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final scaler = MediaQuery.textScalerOf(context);
                    final tt = Theme.of(context).textTheme;
                    final needed = sources.fold<double>(
                      0,
                      (w, s) => w + CanvasSourcePill.width(s, tt, scaler) + Space.xs,
                    );
                    // One material never folds; its name gives way instead.
                    final folded = sources.length > 1 && needed > box.maxWidth - Space.xs * 2;
                    if (folded != _folded) {
                      // Layout decides; the list follows on the next frame.
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!mounted) return;
                        setState(() {
                          _folded = folded;
                          if (!folded) _open = false;
                        });
                      });
                    }
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Space.xs),
                      child: Row(
                        children: [
                          if (folded)
                            Flexible(
                              child: _TraySummary(
                                sources: sources,
                                reading: sources.where(_isReading).firstOrNull,
                                open: _open,
                                onTap: () => setState(() => _open = !_open),
                              ),
                            )
                          else
                            for (final s in sources)
                              Flexible(
                                child: Padding(
                                  padding: const EdgeInsetsDirectional.only(end: Space.xs),
                                  child: widget.build(s, row: false),
                                ),
                              ),
                          if (widget.loading)
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: Space.xs),
                              child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              ...widget.trailing,
            ],
          ),
        ),
        AnimatedSize(
          duration: Motion.durationOf(context, Motion.medium2),
          curve: Motion.emphasized,
          alignment: Alignment.topCenter,
          child: _open && _folded
              ? Container(
                  key: const ValueKey('study-source-list'),
                  margin: const EdgeInsets.only(top: Space.xs),
                  decoration: BoxDecoration(
                    color: cs.onSurface.withValues(alpha: .04),
                    borderRadius: BorderRadius.circular(Corners.md),
                  ),
                  constraints: const BoxConstraints(maxHeight: 4.5 * 40),
                  child: Scrollbar(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: Space.xs),
                      children: [for (final s in sources) widget.build(s, row: true)],
                    ),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// The folded tray: the first materials' icons, how many there are, or
/// the one being read, and a chevron for the list.
class _TraySummary extends StatelessWidget {
  const _TraySummary({required this.sources, required this.reading, required this.open, required this.onTap});

  final List<Map> sources;
  final Map? reading;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final shown = sources.take(3).toList();
    final label = reading == null
        ? l10n.studySourcesCount(sources.length)
        : l10n.studySourcesReading('${reading!['label']}');
    return Tooltip(
      message: open ? l10n.studySourcesHide : l10n.studySourcesShow,
      child: ReadingGlow(
        active: reading != null,
        child: Material(
          key: const ValueKey('study-source-summary'),
          color: open ? cs.secondaryContainer : cs.onSurface.withValues(alpha: .06),
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(Space.xs, Space.xs, Space.sm, Space.xs),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Overlapping discs, like a stack of cards seen edge on.
                  SizedBox(
                    width: 20.0 + 12 * (shown.length - 1),
                    height: 22,
                    child: Stack(
                      children: [
                        for (final (i, s) in shown.indexed)
                          PositionedDirectional(
                            start: 12.0 * i,
                            child: Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: cs.surfaceContainerHighest,
                                border: Border.all(color: cs.surface, width: 1.5),
                              ),
                              child: Icon(_sourceIcon(s), size: 12, color: cs.onSurfaceVariant),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Space.sm),
                  Flexible(
                    child: ReadingShimmer(
                      active: reading != null,
                      color: cs.onSurface,
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.labelMedium?.copyWith(color: cs.onSurface),
                      ),
                    ),
                  ),
                  const SizedBox(width: Space.xxs),
                  AnimatedRotation(
                    turns: open ? .5 : 0,
                    duration: Motion.durationOf(context, Motion.short4),
                    curve: Motion.standard,
                    child: Icon(Icons.expand_more_rounded, size: 18, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A bound material in the opened list: the whole name, its range, whether
/// it is being read, and a remove button that is always reachable.
class CanvasSourceRow extends StatelessWidget {
  const CanvasSourceRow({
    super.key,
    required this.source,
    required this.reading,
    required this.onFocus,
    required this.onHover,
    this.onRemove,
    this.onEditTime,
  });

  final Map source;
  final bool reading;
  final VoidCallback onFocus;
  final ValueChanged<bool> onHover;
  final VoidCallback? onRemove, onEditTime;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final detail = CanvasSourcePill.detail(source);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: Space.xxs),
      child: ReadingGlow(
        active: reading,
        radius: Corners.sm,
        halo: 4,
        child: MouseRegion(
          onEnter: (_) => onHover(true),
          onExit: (_) => onHover(false),
          child: Material(
            key: ValueKey('study-source-row-${source['id']}'),
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(Corners.sm),
              onTap: onFocus,
              child: SizedBox(
                height: 36,
                child: Row(
                  children: [
                    const SizedBox(width: Space.sm),
                    Icon(_sourceIcon(source), size: 16, color: cs.onSurfaceVariant),
                    const SizedBox(width: Space.sm),
                    Expanded(
                      child: Text(
                        '${source['label']}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.labelLarge?.copyWith(color: cs.onSurface),
                      ),
                    ),
                    if (detail != null)
                      GestureDetector(
                        onTap: onEditTime,
                        child: Text(
                          detail,
                          style: tt.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            decoration: onEditTime == null ? null : TextDecoration.underline,
                            decorationStyle: TextDecorationStyle.dotted,
                          ),
                        ),
                      ),
                    if (reading) ...[const SizedBox(width: Space.sm), const ReadingOrb(size: 8)],
                    if (onRemove != null)
                      IconButton(
                        tooltip: l10n.studyRemoveSource,
                        iconSize: 16,
                        visualDensity: VisualDensity.compact,
                        onPressed: onRemove,
                        icon: const Icon(Icons.close_rounded),
                      )
                    else
                      const SizedBox(width: Space.sm),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A bound material in the composer: tap to find it on the canvas.
class CanvasSourcePill extends StatelessWidget {
  const CanvasSourcePill({
    super.key,
    required this.source,
    required this.reading,
    required this.onFocus,
    required this.onHover,
    this.onRemove,
    this.onEditTime,
  });
  final Map source;
  final bool reading;
  final VoidCallback onFocus;
  final ValueChanged<bool> onHover;
  final VoidCallback? onRemove, onEditTime;

  /// The page or time range shown after a material's name.
  static String? detail(Map source) {
    final a = source['anchor'] as Map? ?? const {};
    final page = a['page'];
    if (page != null) return l10n.studySourcePage(page as Object);
    return source['kind'] == 'video'
        ? l10n.studyVideoRange(
            ((a['time_start_ms'] as num? ?? 0) / 1000).round(),
            ((a['time_end_ms'] as num? ?? 0) / 1000).round(),
          )
        : null;
  }

  /// The width [build] lays a pill out at, with its remove button: the
  /// tray folds when the pills would not fit beside 「看图」.
  static double width(Map source, TextTheme tt, TextScaler scaler) {
    double measure(String s, TextStyle? style) => (TextPainter(
      text: TextSpan(text: s, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout()).width;
    final d = detail(source);
    return Space.sm +
        2 +
        16 +
        Space.xs +
        2 +
        math.min(160.0, measure('${source['label']}', tt.labelMedium)) +
        (d == null ? 0 : Space.xs + measure(d, tt.labelSmall)) +
        28 +
        2;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final label = '${source['label']}';
    final detail = CanvasSourcePill.detail(source);
    return MouseRegion(
      onEnter: (_) => onHover(true),
      onExit: (_) => onHover(false),
      child: ReadingGlow(
        active: reading,
        child: AnimatedContainer(
          duration: Motion.durationOf(context, Motion.short4),
          decoration: ShapeDecoration(
            shape: const StadiumBorder(),
            color: reading ? cs.surfaceContainerHighest : cs.onSurface.withValues(alpha: .06),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: onFocus,
              child: Padding(
                padding: EdgeInsetsDirectional.fromSTEB(Space.sm + 2, 0, onRemove == null ? Space.md : 0, 0),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_sourceIcon(source), size: 16, color: reading ? cs.onSurface : cs.onSurfaceVariant),
                    const SizedBox(width: Space.xs + 2),
                    Flexible(
                      child: Tooltip(
                        message: label,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 160),
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tt.labelMedium?.copyWith(color: cs.onSurface),
                          ),
                        ),
                      ),
                    ),
                    if (detail != null) ...[
                      const SizedBox(width: Space.xs),
                      GestureDetector(
                        onTap: onEditTime,
                        child: Text(
                          detail,
                          style: tt.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            decoration: onEditTime == null ? null : TextDecoration.underline,
                            decorationStyle: TextDecorationStyle.dotted,
                          ),
                        ),
                      ),
                    ],
                    if (onRemove != null)
                      IconButton(
                        tooltip: l10n.studyRemoveSource,
                        visualDensity: VisualDensity.compact,
                        iconSize: 14,
                        constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                        padding: EdgeInsets.zero,
                        onPressed: onRemove,
                        icon: const Icon(Icons.close_rounded),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const double _sidebarRadius = Corners.xl;

const double _sidebarInset = Space.md;

const double innerRadius = _sidebarRadius - _sidebarInset;

/// A reading surface inside the sidebar: lighter than the frost in light
/// mode, raised from it in dark mode. [strong] is the composer's.
Color wellOf(ColorScheme cs, {bool strong = false}) => cs.brightness == Brightness.dark
    ? cs.surfaceBright.withValues(alpha: strong ? .55 : .38)
    : cs.surfaceContainerLowest.withValues(alpha: strong ? .94 : .78);

/// A tonal surface inside a glass pane. Unlike [GlassSurface] it does not
/// blur again, so nested content stays crisp and cheap.
class CanvasWell extends StatelessWidget {
  const CanvasWell({
    super.key,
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
      side: outline == null ? BorderSide.none : BorderSide(color: outline!, width: 1.5),
    );
    return AnimatedContainer(
      duration: Motion.durationOf(context, Motion.short3),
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

/// Slides the sidebar in from its edge and back out, keeping its state
/// while hidden.
class CanvasPinButton extends StatelessWidget {
  const CanvasPinButton({super.key, required this.pinned, required this.onPin, required this.onShow});
  final StudyCard? pinned;
  final VoidCallback onPin;
  final ValueChanged<StudyCard> onShow;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Motion.durationOf(context, Motion.short4),
    switchInCurve: Motion.emphasizedDecelerate,
    switchOutCurve: Motion.emphasizedAccelerate,
    transitionBuilder: (child, a) => FadeTransition(
      opacity: a,
      child: ScaleTransition(scale: Tween(begin: .92, end: 1.0).animate(a), child: child),
    ),
    child: pinned == null
        ? TextButton.icon(
            key: const ValueKey('pin'),
            onPressed: onPin,
            icon: const Icon(Icons.push_pin_outlined, size: 18),
            label: const Text('留在画布'),
          )
        : TextButton.icon(
            key: const ValueKey('pinned'),
            onPressed: () => onShow(pinned!),
            icon: const Icon(Icons.check_rounded, size: 18),
            label: const Text('已在画布 · 查看'),
          ),
  );
}

/// An outline draft in the conversation: what it holds, how far its review
/// went and the way into 「审核提纲」.
class CanvasShot extends StatelessWidget {
  const CanvasShot({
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
                        duration: Motion.durationOf(context, Motion.short4),
                        child: Image(
                          image: image,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          semanticLabel: l10n.studyShot,
                          errorBuilder: (_, _, _) => Icon(Icons.broken_image_outlined, size: 18, color: cs.outline),
                        ),
                      ),
                      if (failed)
                        Tooltip(
                          message: l10n.studySnapshotRetry,
                          child: Icon(Icons.refresh_rounded, size: 20, color: cs.error),
                        ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: shape,
                          border: Border.all(color: failed ? cs.error : cs.outlineVariant),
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
                  shape: CircleBorder(side: BorderSide(color: cs.outlineVariant)),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: onRemove,
                    child: const Padding(padding: EdgeInsets.all(3), child: Icon(Icons.close_rounded, size: 12)),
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

class CitationPreview extends StatelessWidget {
  const CitationPreview({
    super.key,
    required this.locator,
    required this.evidence,
    required this.number,
    required this.problem,
    this.onLocate,
  });
  final String locator;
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

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: maxWidth),
      child: GlassSurface(
        depth: GlassDepth.float,
        radius: Corners.md,
        padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, Space.sm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [if (label.isNotEmpty && label != locator) label, locator].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            if (quote.isNotEmpty) ...[
              const SizedBox(height: Space.xs),
              DecoratedBox(
                decoration: BoxDecoration(
                  border: BorderDirectional(start: BorderSide(color: cs.primary.withValues(alpha: .5), width: 2)),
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
