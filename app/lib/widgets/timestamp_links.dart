import 'package:flutter/foundation.dart';

import '../core/markdown_time.dart';

import 'package:flutter/material.dart';

import '../theme/tokens.dart';
import '../l10n/l10n.dart';

export '../core/markdown_time.dart' show linkifyPlain;

typedef LecturePosition = ({String lectureId, int seconds});

/// Canvas-scoped handling keeps section offsets and document navigation intact
/// in both the embedded and the focused Markdown reader.
class MarkdownTimeScope extends InheritedWidget {
  const MarkdownTimeScope({
    super.key,
    required this.clock,
    required this.bind,
    required super.child,
  });
  final ValueListenable<LecturePosition?> clock;
  final ({String id, int until, VoidCallback open}) Function(MarkdownTime) bind;
  @override
  bool updateShouldNotify(MarkdownTimeScope old) =>
      old.clock != clock || old.bind != bind;
}

class TimestampChip extends StatefulWidget {
  const TimestampChip({
    super.key,
    required this.label,
    required this.onTap,
    this.external = false,
    this.clock,
    this.activeAt,
  });
  final String label;
  final VoidCallback onTap;
  final bool external;
  final ValueListenable<LecturePosition?>? clock;
  final bool Function(LecturePosition)? activeAt;
  @override
  State<TimestampChip> createState() => _TimestampChipState();
}

class _TimestampChipState extends State<TimestampChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final clock = widget.clock;
    if (clock == null) return _chip(context, false);
    return ValueListenableBuilder<LecturePosition?>(
      valueListenable: clock,
      builder: (context, value, _) => _chip(
        context,
        value != null && (widget.activeAt?.call(value) ?? false),
      ),
    );
  }

  Widget _chip(BuildContext context, bool active) {
    final cs = Theme.of(context).colorScheme;
    final base = DefaultTextStyle.of(context).style;
    final fg = _hover
        ? cs.onPrimary
        : active
        ? cs.onPrimaryContainer
        : cs.onSecondaryContainer;
    return Semantics(
      selected: active,
      child: Tooltip(
        message: widget.external
            ? l10n.timestampOpenLecture
            : l10n.timestampSeek,
        waitDuration: const Duration(milliseconds: 600),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: Motion.durationOf(context, Motion.short4),
              curve: Motion.standard,
              margin: const EdgeInsets.symmetric(horizontal: 1),
              padding: const EdgeInsets.fromLTRB(4, 1, 7, 1),
              decoration: BoxDecoration(
                color: _hover
                    ? cs.primary
                    : active
                    ? cs.primaryContainer
                    : cs.secondaryContainer,
                border: Border.all(
                  color: active ? cs.primary : Colors.transparent,
                ),
                borderRadius: BorderRadius.circular(
                  _hover ? Corners.sm : Corners.full,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    widget.external
                        ? Icons.open_in_new_rounded
                        : Icons.play_arrow_rounded,
                    size: (base.fontSize ?? 14) * (widget.external ? 0.9 : 1.1),
                    color: fg,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    widget.label,
                    style: base.copyWith(
                      color: fg,
                      fontSize: (base.fontSize ?? 14) * 0.88,
                      fontWeight: FontWeight.w600,
                      height: 1.3,
                      fontFeatures: const [FontFeature.tabularFigures()],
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
