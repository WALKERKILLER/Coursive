import 'package:flutter/material.dart';

import '../theme/tokens.dart';
import '../l10n/l10n.dart';

const _ts = r'(\d{1,2}:\d{2}(?::\d{2})?)';
// A range `[a]–[b]`, or a single `[a]`, not already followed by a link target.
final _tsRef = RegExp('\\[$_ts\\](?:\\s*[–—~-]\\s*\\[$_ts\\])?(?!\\()');

int? _parseClock(String s) {
  final p = s.split(':').map(int.tryParse).toList();
  if (p.any((x) => x == null)) return null;
  return p.fold<int>(0, (a, b) => a * 60 + b!);
}

/// Links bare timestamps in text outside code and math.
String linkifyPlain(String s, {String lectureId = ''}) =>
    s.replaceAllMapped(_tsRef, (m) {
      final start = _parseClock(m[1]!);
      if (start == null) return m[0]!;
      final end = m[2] == null ? null : _parseClock(m[2]!);
      final label = m[2] == null ? m[1]! : '${m[1]}–${m[2]}';
      final base = lectureId.isEmpty ? 'coursive://seek' : 'coursive://lecture/$lectureId';
      return '[$label]($base?t=$start${end != null ? '&end=$end' : ''})';
    });

class TimestampChip extends StatefulWidget {
  const TimestampChip({super.key, required this.label, required this.onTap, this.external = false});
  final String label;
  final VoidCallback onTap;
  final bool external;
  @override
  State<TimestampChip> createState() => _TimestampChipState();
}

class _TimestampChipState extends State<TimestampChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final base = DefaultTextStyle.of(context).style;
    final fg = _hover ? cs.onPrimary : cs.onSecondaryContainer;
    return Tooltip(
      message: widget.external ? l10n.timestampOpenLecture : l10n.timestampSeek,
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
              color: _hover ? cs.primary : cs.secondaryContainer,
              borderRadius: BorderRadius.circular(_hover ? Corners.sm : Corners.full),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(widget.external ? Icons.open_in_new_rounded : Icons.play_arrow_rounded, size: (base.fontSize ?? 14) * (widget.external ? 0.9 : 1.1), color: fg),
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
            ]),
          ),
        ),
      ),
    );
  }
}
