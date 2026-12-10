import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../theme/tokens.dart';

/// A status line; while [live] a soft highlight sweeps across it.
class AssistantLiveText extends StatefulWidget {
  const AssistantLiveText(
    this.text, {
    super.key,
    required this.live,
    this.style,
  });
  final String text;
  final bool live;
  final TextStyle? style;

  @override
  State<AssistantLiveText> createState() => _AssistantLiveTextState();
}

class _AssistantLiveTextState extends State<AssistantLiveText>
    with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Text(
      widget.text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: widget.style,
    );
    final on = widget.live && !MediaQuery.disableAnimationsOf(context);
    on ? (_sweep.isAnimating ? null : _sweep.repeat()) : _sweep.stop();
    if (!on) return text;
    final base = widget.style?.color ?? Theme.of(context).colorScheme.onSurface;
    final glint = Theme.of(context).colorScheme.primary;
    return AnimatedBuilder(
      animation: _sweep,
      builder: (context, child) => ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (r) {
          final x = -0.6 + _sweep.value * 2.2;
          return LinearGradient(
            colors: [
              base.withValues(alpha: 0.55),
              glint,
              base.withValues(alpha: 0.55),
            ],
            stops: [
              x - 0.25,
              x,
              x + 0.25,
            ].map((s) => s.clamp(0.0, 1.0)).toList(),
          ).createShader(r);
        },
        child: child,
      ),
      child: text,
    );
  }
}

/// An aurora edge around a stadium or rounded surface: a faint colour ring at
/// rest, a brighter one when [strong], and a slowly turning glow while the
/// bot is [active]. Reduced motion keeps the ring still.
class AuroraEdge extends StatefulWidget {
  const AuroraEdge({
    super.key,
    required this.child,
    this.active = false,
    this.strong = false,
    this.radius,
  });

  final Widget child;
  final bool active;
  final bool strong;

  /// Corner radius; a stadium when null.
  final double? radius;

  @override
  State<AuroraEdge> createState() => _AuroraEdgeState();
}

class _AuroraEdgeState extends State<AuroraEdge> with TickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );
  late final _glow = AnimationController(vsync: this, duration: Motion.long4);

  @override
  void dispose() {
    _turn.dispose();
    _glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final spin = widget.active && !reduce;
    spin ? (_turn.isAnimating ? null : _turn.repeat()) : _turn.stop();
    widget.active ? _glow.forward() : _glow.reverse();
    final colors = auroraColors(Theme.of(context).colorScheme);
    return AnimatedBuilder(
      animation: Listenable.merge([_turn, _glow]),
      builder: (context, child) => CustomPaint(
        painter: _AuroraPainter(
          colors: colors,
          turn: _turn.value,
          glow: Motion.emphasized.transform(_glow.value),
          strong: widget.strong,
          radius: widget.radius,
        ),
        foregroundPainter: _AuroraPainter(
          colors: colors,
          turn: _turn.value,
          glow: Motion.emphasized.transform(_glow.value),
          strong: widget.strong,
          radius: widget.radius,
          ring: true,
        ),
        child: child,
      ),
      // The edge turns every frame; the content it frames need not repaint.
      child: RepaintBoundary(child: widget.child),
    );
  }
}

/// Vivid hues fanned out from the theme's primary (with the default blue:
/// blue, violet, magenta, amber), so the glow follows the user's colour.
List<Color> auroraColors(ColorScheme cs) {
  final p = HSLColor.fromColor(cs.primary);
  final light = cs.brightness == Brightness.dark ? 0.7 : 0.58;
  Color at(double turn) => p
      .withHue((p.hue + turn) % 360)
      .withSaturation(math.max(p.saturation, 0.72))
      .withLightness(light)
      .toColor();
  return [at(0), at(50), at(110), at(170), at(0)];
}

class _AuroraPainter extends CustomPainter {
  _AuroraPainter({
    required this.colors,
    required this.turn,
    required this.glow,
    required this.strong,
    this.radius,
    this.ring = false,
  });

  final List<Color> colors;
  final double turn;
  final double glow;
  final bool strong;
  final double? radius;
  final bool ring;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rr = RRect.fromRectAndRadius(
      rect,
      Radius.circular(radius ?? size.shortestSide / 2),
    );
    final sweep = SweepGradient(
      colors: colors,
      transform: GradientRotation(turn * 2 * math.pi),
    ).createShader(rect);
    if (ring) {
      final alpha = strong ? 0.9 : 0.42 + 0.5 * glow;
      canvas.drawRRect(
        rr.deflate(0.6),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = strong || glow > 0 ? 1.6 : 1.2
          ..shader = sweep
          ..color = Colors.white.withValues(alpha: alpha),
      );
      return;
    }
    if (glow > 0) {
      canvas.drawRRect(
        rr.inflate(2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7
          ..shader = sweep
          ..color = Colors.white.withValues(alpha: 0.7 * glow)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
      );
    }
  }

  @override
  bool shouldRepaint(_AuroraPainter o) =>
      o.turn != turn ||
      o.glow != glow ||
      o.strong != strong ||
      !listEquals(o.colors, colors) ||
      o.radius != radius;
}
