part of 'study_canvas.dart';

/// Icons for the kinds of material a conversation can read.
IconData _sourceIcon(Map source) => switch ('${source['kind']}') {
  'video' => Icons.smart_display_outlined,
  'ink' => Icons.gesture_rounded,
  'image' || 'region' || 'visual' => Icons.crop_rounded,
  'text' || 'markdown' => Icons.notes_rounded,
  _ => Icons.description_outlined,
};

/// What the agent is doing now, from the last step of its trace.
String _stepLabel(Map? live, List sources) {
  final trace = live?['trace'] as List? ?? const [];
  if (trace.isEmpty) return l10n.studyAgentPreparing;
  final step = trace.last as Map;
  final id = '${step['source_id'] ?? ''}';
  final source = sources
      .cast<Map>()
      .where((s) => '${s['id']}' == id)
      .firstOrNull;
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
    return step['tool'] == 'get_canvas_context'
        ? l10n.studyAgentLookingAround
        : l10n.studyAgentThinking;
  }
  return switch ('${step['tool']}') {
    'get_video_context' => l10n.studyAgentListening(label),
    'prepare_video_clip' => l10n.studyAgentTranscribing(label),
    'inspect_canvas_region' => l10n.studyAgentLooking(label),
    _ => l10n.studyAgentReading(label),
  };
}

/// The card ids the agent is reading right now.
Set<String> _readingNow(Map? live, List sources) {
  final trace = live?['trace'] as List? ?? const [];
  if (trace.isEmpty || '${(trace.last as Map)['status']}' != 'running') {
    return const {};
  }
  final id = '${(trace.last as Map)['source_id'] ?? ''}';
  return {
    for (final s in sources.cast<Map>())
      if ('${s['id']}' == id && (s['anchor'] as Map?)?['object_id'] != null)
        '${(s['anchor'] as Map)['object_id']}',
  };
}

/// The materials bound to a conversation. They sit in one line beside
/// 「看图」 while they fit; past that the line folds into a count that opens
/// a list, where every item keeps its name, range and remove button.
class _SourceTray extends StatefulWidget {
  const _SourceTray({
    required this.sources,
    required this.loading,
    required this.reading,
    required this.onFocus,
    this.onEditVideo,
    this.onRemove,
    required this.trailing,
  });

  final List<Map> sources;
  final bool loading;

  /// Card ids being read now.
  final Set<String> reading;
  final ValueChanged<Map> onFocus;
  final ValueChanged<Map>? onEditVideo, onRemove;
  final List<Widget> trailing;

  @override
  State<_SourceTray> createState() => _SourceTrayState();
}

class _SourceTrayState extends State<_SourceTray> {
  bool _open = false;
  bool _folded = false;

  bool _isReading(Map s) =>
      widget.reading.contains('${(s['anchor'] as Map?)?['object_id']}');

  Widget _item(Map source, {required bool row}) => _BoundSource(
    source: source,
    row: row,
    reading: _isReading(source),
    onFocus: () => widget.onFocus(source),
    onRemove: widget.onRemove == null ? null : () => widget.onRemove!(source),
    onEditTime: source['kind'] == 'video' && widget.onEditVideo != null
        ? () => widget.onEditVideo!(source)
        : null,
  );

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
                      (w, s) =>
                          w + _BoundSource.width(s, tt, scaler) + Space.xs,
                    );
                    // One material never folds; its name gives way instead.
                    final folded =
                        sources.length > 1 &&
                        needed > box.maxWidth - Space.xs * 2;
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
                                  padding: const EdgeInsetsDirectional.only(
                                    end: Space.xs,
                                  ),
                                  child: _item(s, row: false),
                                ),
                              ),
                          if (widget.loading)
                            const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: Space.xs,
                              ),
                              child: SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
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
          duration: Motion.medium2,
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
                      children: [for (final s in sources) _item(s, row: true)],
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
  const _TraySummary({
    required this.sources,
    required this.reading,
    required this.open,
    required this.onTap,
  });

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
          color: open
              ? cs.secondaryContainer
              : cs.onSurface.withValues(alpha: .06),
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                Space.xs,
                Space.xs,
                Space.sm,
                Space.xs,
              ),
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
                                border: Border.all(
                                  color: cs.surface,
                                  width: 1.5,
                                ),
                              ),
                              child: Icon(
                                _sourceIcon(s),
                                size: 12,
                                color: cs.onSurfaceVariant,
                              ),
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
                    duration: Motion.short4,
                    curve: Motion.standard,
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: 18,
                      color: cs.onSurfaceVariant,
                    ),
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

/// One bound source, shown inline or at full width in the expanded list.
class _BoundSource extends StatelessWidget {
  const _BoundSource({
    required this.source,
    required this.row,
    required this.reading,
    required this.onFocus,
    this.onRemove,
    this.onEditTime,
  });

  final Map source;
  final bool row, reading;
  final VoidCallback onFocus;
  final VoidCallback? onRemove, onEditTime;

  static String? detail(Map source) {
    final anchor = source['anchor'] as Map? ?? const {};
    if (source['kind'] == 'video') {
      return l10n.studyVideoRange(
        ((anchor['time_start_ms'] as num? ?? 0) / 1000).round(),
        ((anchor['time_end_ms'] as num? ?? 60000) / 1000).round(),
      );
    }
    final page = anchor['page'];
    return page is int && page > 0 ? l10n.studySourcePage(page) : null;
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
    final range = detail(source);
    final shape = row
        ? RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Corners.sm),
          )
        : const StadiumBorder();
    final name = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: (row ? tt.labelLarge : tt.labelMedium)?.copyWith(
        color: cs.onSurface,
      ),
    );
    return Padding(
      padding: row
          ? const EdgeInsets.symmetric(
              horizontal: Space.xs,
              vertical: Space.xxs,
            )
          : EdgeInsets.zero,
      child: ReadingGlow(
        active: reading,
        radius: row ? Corners.sm : 999,
        halo: row ? 4 : 6,
        child: Material(
          key: row ? ValueKey('study-source-row-${source['id']}') : null,
          color: row
              ? Colors.transparent
              : reading
              ? cs.surfaceContainerHighest
              : cs.onSurface.withValues(alpha: .06),
          shape: shape,
          animationDuration: Motion.short4,
          child: InkWell(
            customBorder: shape,
            onTap: onFocus,
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                start: row ? Space.sm : Space.sm + 2,
                end: onRemove != null
                    ? 0
                    : row
                    ? Space.sm
                    : Space.md,
              ),
              child: SizedBox(
                height: row ? 36 : 28,
                child: Row(
                  mainAxisSize: row ? MainAxisSize.max : MainAxisSize.min,
                  children: [
                    Icon(
                      _sourceIcon(source),
                      size: 16,
                      color: reading ? cs.onSurface : cs.onSurfaceVariant,
                    ),
                    SizedBox(width: row ? Space.sm : Space.xs + 2),
                    if (row)
                      Expanded(child: name)
                    else
                      Flexible(
                        child: Tooltip(
                          message: label,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 160),
                            child: name,
                          ),
                        ),
                      ),
                    if (range != null) ...[
                      const SizedBox(width: Space.xs),
                      GestureDetector(
                        onTap: onEditTime,
                        child: Text(
                          range,
                          style: tt.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            decoration: onEditTime == null
                                ? null
                                : TextDecoration.underline,
                            decorationStyle: TextDecorationStyle.dotted,
                          ),
                        ),
                      ),
                    ],
                    if (row && reading) ...[
                      const SizedBox(width: Space.sm),
                      const ReadingOrb(size: 8),
                    ],
                    if (onRemove != null)
                      IconButton(
                        tooltip: l10n.studyRemoveSource,
                        visualDensity: VisualDensity.compact,
                        iconSize: row ? 16 : 14,
                        constraints: row
                            ? null
                            : const BoxConstraints.tightFor(
                                width: 28,
                                height: 28,
                              ),
                        padding: row ? null : EdgeInsets.zero,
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
