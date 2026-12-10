import 'package:flutter/material.dart';

import '../../theme/tokens.dart';

/// One side of [AssistantScopeSwitch].
typedef ScopeSide = ({
  Widget leading,
  String label,
  String tooltip,
  VoidCallback? onTap,
});

/// Switches the panel between the bot's thread and the conversation about
/// one course (or a plain chat). A filled thumb slides under the open side;
/// the other side stays readable so the way back is always in view.
class AssistantScopeSwitch extends StatefulWidget {
  const AssistantScopeSwitch({
    super.key,
    required this.bot,
    required this.other,
    required this.onBot,
  });

  final ScopeSide bot, other;

  /// Whether the bot's thread is open.
  final bool onBot;

  @override
  State<AssistantScopeSwitch> createState() => _AssistantScopeSwitchState();
}

class _AssistantScopeSwitchState extends State<AssistantScopeSwitch> {
  final _keys = [GlobalKey(), GlobalKey()];
  List<double>? _widths;

  void _measure(Duration _) {
    if (!mounted) return;
    final widths = [
      for (final k in _keys) (k.currentContext?.size?.width ?? 0),
    ];
    if (widths.any((w) => w == 0)) return;
    if (_widths != null &&
        (_widths![0] - widths[0]).abs() < .5 &&
        (_widths![1] - widths[1]).abs() < .5) {
      return;
    }
    setState(() => _widths = widths);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final duration = Motion.durationOf(context, Motion.medium4);
    WidgetsBinding.instance.addPostFrameCallback(_measure);
    final w = _widths;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: ShapeDecoration(
        color: cs.surfaceContainerHigh,
        shape: const StadiumBorder(),
      ),
      child: Stack(
        children: [
          if (w != null)
            AnimatedPositioned(
              duration: duration,
              curve: Motion.emphasized,
              left: widget.onBot ? 0 : w[0],
              width: widget.onBot ? w[0] : w[1],
              top: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: cs.secondaryContainer,
                  shape: const StadiumBorder(),
                ),
              ),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // The bot's side is a short name; only the course side gives way.
              _Side(
                key: _keys[0],
                side: widget.bot,
                open: widget.onBot,
                // Before the first measure, the open side fills itself.
                fill: w == null,
                duration: duration,
              ),
              Flexible(
                child: _Side(
                  key: _keys[1],
                  side: widget.other,
                  open: !widget.onBot,
                  fill: w == null,
                  duration: duration,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Side extends StatelessWidget {
  const _Side({
    super.key,
    required this.side,
    required this.open,
    required this.fill,
    required this.duration,
  });

  final ScopeSide side;
  final bool open, fill;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final fg = open ? cs.onSecondaryContainer : cs.onSurfaceVariant;
    final face = Material(
      type: MaterialType.transparency,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: open ? null : side.onTap,
        child: AnimatedContainer(
          duration: duration,
          curve: Motion.emphasized,
          padding: EdgeInsets.symmetric(
            horizontal: open ? Space.md : Space.sm + 2,
            vertical: 5,
          ),
          decoration: ShapeDecoration(
            color: fill && open ? cs.secondaryContainer : Colors.transparent,
            shape: const StadiumBorder(),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedScale(
                scale: open ? 1 : .86,
                duration: duration,
                curve: Curves.easeOutBack,
                child: IconTheme.merge(
                  data: IconThemeData(size: 16, color: fg),
                  child: side.leading,
                ),
              ),
              const SizedBox(width: Space.xs + 2),
              Flexible(
                child: AnimatedDefaultTextStyle(
                  duration: duration,
                  curve: Motion.emphasized,
                  style: (tt.labelLarge ?? const TextStyle()).copyWith(
                    color: fg,
                    fontWeight: open ? FontWeight.w600 : FontWeight.w500,
                  ),
                  child: Text(
                    side.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return open ? face : Tooltip(message: side.tooltip, child: face);
  }
}
