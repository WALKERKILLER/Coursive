import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../theme/glass.dart';
import '../theme/tokens.dart';
import 'organic_shapes.dart';

/// What a toast reports. It picks the icon, the colours and how long the
/// toast stays.
enum ToastKind { info, success, warning, error }

/// One message for the toast pill.
@immutable
class ToastMessage {
  const ToastMessage(
    this.text, {
    this.kind = ToastKind.info,
    this.action,
    this.onAction,
    this.icon,
    this.duration,
    this.topClearance = 0,
  });
  final String text;
  final ToastKind kind;

  /// Replaces the kind's icon, e.g. with the icon of a notification's kind.
  final IconData? icon;

  /// The label of the one action, such as 撤销 or 查看.
  final String? action;
  final VoidCallback? onAction;
  final Duration? duration;

  /// Space below the safe area for controls that must remain tappable.
  final double topClearance;

  /// How long the toast stays while nobody touches it. Hovering, dragging
  /// or expanding it pauses the countdown.
  Duration get lifetime =>
      duration ??
      switch (kind) {
        _ when action != null => const Duration(seconds: 7),
        ToastKind.error => const Duration(seconds: 6),
        ToastKind.warning => const Duration(milliseconds: 4500),
        _ => const Duration(milliseconds: 3200),
      };
}

/// The toast on screen. A new toast replaces the current one in place, so
/// toasts never stack up or overlap while one leaves.
class ToastController extends ChangeNotifier {
  ToastMessage? _current;
  int _serial = 0;
  int _repeat = 1;

  ToastMessage? get current => _current;

  /// Changes with every [show], so showing the same text again restarts it.
  int get serial => _serial;

  /// How many times in a row the current text was shown.
  int get repeat => _repeat;

  void show(ToastMessage message) {
    final again =
        _current?.text == message.text && _current?.kind == message.kind;
    _repeat = again ? _repeat + 1 : 1;
    _current = message;
    _serial++;
    notifyListeners();
  }

  void dismiss() {
    if (_current == null) return;
    _current = null;
    notifyListeners();
  }
}

/// Shows toasts from anywhere below a [ToastHost]. Without one (a bare
/// MaterialApp in tests), the toast goes on the root overlay.
abstract final class Toast {
  static ToastController of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<_ToastScope>();
    if (scope != null) return scope.controller;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return ToastController();
    return _overlayHosts[overlay] ??= _hostOn(overlay);
  }

  static void show(
    BuildContext context,
    String text, {
    ToastKind kind = ToastKind.info,
    String? action,
    VoidCallback? onAction,
    IconData? icon,
    Duration? duration,
  }) => of(context).show(
    ToastMessage(
      text,
      kind: kind,
      action: action,
      onAction: onAction,
      icon: icon,
      duration: duration,
    ),
  );
}

final _overlayHosts = Expando<ToastController>();

ToastController _hostOn(OverlayState overlay) {
  final controller = ToastController();
  void insert() => overlay.insert(
    OverlayEntry(builder: (_) => ToastLayer(controller: controller)),
  );
  if (SchedulerBinding.instance.schedulerPhase ==
      SchedulerPhase.persistentCallbacks) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (overlay.mounted) insert();
    });
  } else {
    insert();
  }
  return controller;
}

class _ToastScope extends InheritedWidget {
  const _ToastScope({required this.controller, required super.child});
  final ToastController controller;
  @override
  bool updateShouldNotify(_ToastScope old) => old.controller != controller;
}

/// Hosts the app's toast above every route, dialog and sheet. It hangs from
/// the top edge on every window, where people look for news, and stays
/// clear of the dock on phones.
class ToastHost extends StatefulWidget {
  const ToastHost({super.key, required this.child});
  final Widget child;
  @override
  State<ToastHost> createState() => _ToastHostState();
}

class _ToastHostState extends State<ToastHost> {
  final _controller = ToastController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ToastScope(
    controller: _controller,
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        ToastLayer(controller: _controller),
      ],
    ),
  );
}

/// The pill itself: it drops from the top edge on a spring, morphs to fit
/// each new message and leaves the way it is swiped.
///
/// The dynamic pill follows FluxDO's toast as a design note only
/// (https://github.com/Lingyan000/fluxdo, release 0.2.29, read 2026-12-17;
/// GPL-3.0, no code used). See docs/decisions/0124-glass-toast.md.
class ToastLayer extends StatefulWidget {
  const ToastLayer({super.key, required this.controller});
  final ToastController controller;
  @override
  State<ToastLayer> createState() => _ToastLayerState();
}

class _ToastLayerState extends State<ToastLayer> with TickerProviderStateMixin {
  /// The M3 Expressive spatial spring, a little looser: the pill lands with
  /// some give.
  static final _arrive = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 420,
    ratio: .72,
  );

  /// Carries a released pill on with the speed of the finger.
  static final _release = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 520,
    ratio: .86,
  );

  ToastMessage? _shown;
  int _serial = 0;
  int _repeat = 1;

  /// 0 hidden, 1 shown; driven by a spring on the way in, so it overshoots.
  late final _presence = AnimationController.unbounded(vsync: this);

  /// The countdown: a timer that pauses while the toast is handled, so
  /// nothing ticks every frame while a toast waits.
  Timer? _timer;
  Duration _left = Duration.zero;
  final _clock = Stopwatch();

  /// A short pulse when a new message replaces the one on screen.
  late final _bump = AnimationController(vsync: this, duration: Motion.medium4);

  /// Carries a released drag from where it was let go (0) to rest or off
  /// screen (1).
  late final AnimationController _settle =
      AnimationController.unbounded(vsync: this)..addListener(() {
        setState(() => _drag = Offset.lerp(_dragFrom, _dragTo, _settle.value)!);
      });

  Offset _drag = Offset.zero, _dragFrom = Offset.zero, _dragTo = Offset.zero;

  /// Swiping up or sideways dismisses the pill; pulling it down opens a
  /// long message.
  bool _dragging = false, _hover = false, _expanded = false;

  /// Whether the text is cut off at two lines; set while laying it out.
  bool _truncated = false;

  /// A toast shown before this layer was mounted (the first toast on an
  /// overlay) appears once the layer has its dependencies.
  bool _pending = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    _pending = widget.controller.current != null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_pending) {
      _pending = false;
      _changed();
    }
  }

  @override
  void didUpdateWidget(ToastLayer old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _timer?.cancel();
    _presence.dispose();
    _bump.dispose();
    _settle.dispose();
    super.dispose();
  }

  bool get _still => MediaQuery.maybeDisableAnimationsOf(context) == true;

  void _changed() {
    final message = widget.controller.current;
    if (message == null) {
      _hide();
      return;
    }
    final replacing = _shown != null && _presence.value > .05;
    setState(() {
      _shown = message;
      _serial = widget.controller.serial;
      _repeat = widget.controller.repeat;
      _expanded = false;
      if (!_dragging) _drag = Offset.zero;
    });
    if (replacing) {
      // An action can replace its own toast while _hide is animating to zero.
      // Stop that animation so the new action remains visible and tappable.
      _presence.value = 1;
      if (!_still) _bump.forward(from: 0);
    } else {
      _settle.stop();
      _drag = Offset.zero;
      if (_still) {
        _presence.value = 1;
      } else {
        _presence.animateWith(SpringSimulation(_arrive, _presence.value, 1, 0));
      }
    }
    _haptic(message.kind);
    final slow = MediaQuery.maybeAccessibleNavigationOf(context) == true;
    _timer?.cancel();
    _timer = null;
    _clock
      ..stop()
      ..reset();
    _left = message.lifetime * (slow ? 2 : 1);
    _resume();
  }

  void _haptic(ToastKind kind) {
    switch (kind) {
      case ToastKind.error || ToastKind.warning:
        HapticFeedback.mediumImpact();
      case ToastKind.success:
        HapticFeedback.lightImpact();
      case ToastKind.info:
        break;
    }
  }

  Future<void> _hide() async {
    _timer?.cancel();
    _timer = null;
    final serial = _serial;
    await _presence.animateTo(
      0,
      duration: Motion.durationOf(context, Motion.medium1),
      curve: Motion.emphasizedAccelerate,
    );
    if (!mounted || serial != _serial || widget.controller.current != null) {
      return;
    }
    setState(() {
      _shown = null;
      _drag = Offset.zero;
      _expanded = false;
    });
  }

  void _dismiss() {
    if (widget.controller.current != null &&
        widget.controller.serial == _serial) {
      widget.controller.dismiss();
    }
  }

  /// The countdown runs only while nobody is reading or handling the toast.
  void _resume() {
    final paused = _hover || _dragging || _expanded;
    if (paused || _shown == null) {
      if (_timer == null) return;
      _timer!.cancel();
      _timer = null;
      _left -= _clock.elapsed;
      _clock
        ..stop()
        ..reset();
    } else if (_timer == null) {
      _clock.start();
      _timer = Timer(_left, _dismiss);
    }
  }

  /// Springs the pill to [target], starting at the speed it was let go.
  void _settleTo(Offset target, [Offset velocity = Offset.zero]) {
    _dragFrom = _drag;
    _dragTo = target;
    final span = target - _drag;
    if (_still || span.distance < .5) {
      setState(() => _drag = target);
      return;
    }
    final along =
        (velocity.dx * span.dx + velocity.dy * span.dy) / span.distanceSquared;
    _settle.value = 0;
    _settle.animateWith(SpringSimulation(_release, 0, 1, along));
  }

  void _dragStart(DragStartDetails _) {
    _settle.stop();
    setState(() => _dragging = true);
    _resume();
  }

  void _dragUpdate(DragUpdateDetails d) => setState(() => _drag += d.delta);

  void _dragEnd(DragEndDetails d) {
    final v = d.velocity.pixelsPerSecond;
    setState(() => _dragging = false);
    if (_drag.dy < -24 || v.dy < -400) {
      HapticFeedback.selectionClick();
      _settleTo(Offset(_drag.dx, -120), v);
      _dismiss();
    } else if (_drag.dx.abs() > 96 || v.dx.abs() > 700) {
      HapticFeedback.selectionClick();
      final side = (_drag.dx.abs() > 24 ? _drag.dx : v.dx).sign;
      _settleTo(Offset(side * 280, _drag.dy.clamp(-24.0, 24.0)), v);
      _dismiss();
    } else {
      // A pull down opens a cut-off message in full.
      if (_drag.dy > 32 && _truncated && !_expanded) {
        HapticFeedback.selectionClick();
        setState(() => _expanded = true);
      }
      _settleTo(Offset.zero, v);
      _resume();
    }
  }

  void _toggle() {
    if (!_truncated && !_expanded) return;
    setState(() => _expanded = !_expanded);
    _resume();
  }

  @override
  Widget build(BuildContext context) {
    final message = _shown;
    if (message == null) return const SizedBox.shrink();
    final mq = MediaQuery.of(context);
    final compact = context.isCompact;
    final maxWidth = math.min(
      compact ? 560.0 : 480.0,
      mq.size.width - Space.md * 2,
    );
    // Pulling down meets resistance; pushing up and sideways follows the
    // finger.
    final pull = _drag.dy > 0 ? 28 * (1 - math.exp(-_drag.dy / 56)) : _drag.dy;
    return Stack(
      children: [
        Positioned(
          top: mq.padding.top + math.min(message.topClearance, mq.size.height * .4) +
              (compact ? Space.sm : Space.md),
          left: 0,
          right: 0,
          child: Align(
            alignment: Alignment.topCenter,
            child: AnimatedBuilder(
              animation: Listenable.merge([_presence, _bump]),
              builder: (context, child) {
                final p = _presence.value;
                final bump = math.sin(math.pi * _bump.value);
                final fade = 1 - (_drag.dx.abs() / 240).clamp(0.0, .7);
                // The pill drops out of the edge wider than it is tall, as a
                // drop does, and leans a little toward a sideways swipe.
                final grow = Matrix4.diagonal3Values(
                  (.76 + .24 * p) * (1 + .03 * bump),
                  (.62 + .38 * p) * (1 - .03 * bump),
                  1,
                );
                return Transform.translate(
                  offset: Offset(_drag.dx, (1 - p) * -40 + pull),
                  child: Transform.rotate(
                    angle: _drag.dx * .0005,
                    child: Transform(
                      alignment: Alignment.topCenter,
                      transform: grow,
                      child: Opacity(
                        opacity: ((p * 1.8).clamp(0.0, 1.0) * fade).toDouble(),
                        child: child,
                      ),
                    ),
                  ),
                );
              },
              child: RepaintBoundary(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: _pill(context, message),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _pill(BuildContext context, ToastMessage m) {
    final messageSerial = _serial;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final tone = _Tone.of(cs, m.kind);
    final dark = cs.brightness == Brightness.dark;
    final base = dark
        ? Color.lerp(cs.surfaceContainerHigh, cs.surfaceBright, .35)!
        : cs.surfaceContainerLowest;
    final tint = m.kind == ToastKind.error
        ? Color.lerp(base, cs.errorContainer, dark ? .3 : .22)
        : null;
    final closable =
        _hover ||
        _expanded ||
        MediaQuery.maybeAccessibleNavigationOf(context) == true;
    final trailing = m.action != null || closable || _repeat > 1;
    final duration = Motion.durationOf(context, Motion.medium4);
    return MouseRegion(
      onEnter: (_) {
        setState(() => _hover = true);
        _resume();
      },
      onExit: (_) {
        setState(() => _hover = false);
        _resume();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggle,
        onPanStart: _dragStart,
        onPanUpdate: _dragUpdate,
        onPanEnd: _dragEnd,
        child: Semantics(
          container: true,
          liveRegion: true,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: _expanded ? Corners.lgIncreased : Corners.xl),
            duration: duration,
            curve: Motion.emphasized,
            builder: (context, radius, child) => GlassSurface(
              depth: GlassDepth.float,
              radius: radius,
              tint: tint,
              padding: EdgeInsetsDirectional.fromSTEB(
                Space.sm,
                Space.sm,
                trailing ? Space.xs : Space.lg,
                Space.sm,
              ),
              child: child!,
            ),
            child: _SizeMorph(
              still: _still,
              duration: duration,
              alignment: Alignment.topCenter,
              child: AnimatedSwitcher(
                duration: Motion.durationOf(context, Motion.medium2),
                switchInCurve: Motion.emphasizedDecelerate,
                switchOutCurve: Motion.emphasizedAccelerate,
                layoutBuilder: (current, previous) => Stack(
                  alignment: AlignmentDirectional.centerStart,
                  children: [...previous, ?current],
                ),
                // The new message rolls up into place as the old one
                // rolls away above it.
                transitionBuilder: (child, a) {
                  final incoming = child.key == ValueKey(_serial);
                  return FadeTransition(
                    opacity: a,
                    child: SlideTransition(
                      position: Tween(
                        begin: Offset(0, incoming ? .5 : -.5),
                        end: Offset.zero,
                      ).animate(a),
                      child: child,
                    ),
                  );
                },
                child: Row(
                  key: ValueKey(_serial),
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: _expanded
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.center,
                  children: [
                    _Badge(
                      kind: m.kind,
                      icon: m.icon,
                      tone: tone,
                      still: _still,
                    ),
                    const SizedBox(width: Space.md),
                    Flexible(
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: _expanded ? Space.sm : 0,
                        ),
                        child: LayoutBuilder(
                          builder: (context, c) {
                            final style = tt.bodyMedium?.copyWith(
                              color: cs.onSurface,
                              height: 1.35,
                            );
                            final painter = TextPainter(
                              text: TextSpan(text: m.text, style: style),
                              maxLines: 2,
                              textDirection: Directionality.of(context),
                              textScaler: MediaQuery.textScalerOf(context),
                            )..layout(maxWidth: c.maxWidth);
                            _truncated = painter.didExceedMaxLines;
                            painter.dispose();
                            return Text(
                              m.text,
                              style: style,
                              maxLines: _expanded ? 12 : 2,
                              overflow: TextOverflow.ellipsis,
                            );
                          },
                        ),
                      ),
                    ),
                    if (_repeat > 1) ...[
                      const SizedBox(width: Space.sm),
                      _Count(count: _repeat, tone: tone),
                    ],
                    if (m.action != null) ...[
                      const SizedBox(width: Space.xs),
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: tone.strong,
                          shape: const StadiumBorder(),
                          visualDensity: VisualDensity.compact,
                          textStyle: tt.labelLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: () {
                          // Ignore a second tap before the next frame. A callback
                          // may synchronously publish a new message of its own.
                          if (widget.controller.serial != messageSerial ||
                              widget.controller.current != m) {
                            return;
                          }
                          _dismiss();
                          m.onAction?.call();
                        },
                        child: Text(m.action!),
                      ),
                    ],
                    AnimatedSwitcher(
                      duration: Motion.durationOf(context, Motion.short4),
                      transitionBuilder: (child, a) => FadeTransition(
                        opacity: a,
                        child: SizeTransition(
                          sizeFactor: a,
                          axis: Axis.horizontal,
                          child: ScaleTransition(scale: a, child: child),
                        ),
                      ),
                      child: closable
                          ? Semantics(
                              button: true,
                              label: l10n.commonClose,
                              excludeSemantics: true,
                              child: IconButton(
                                visualDensity: VisualDensity.compact,
                                iconSize: 18,
                                color: cs.onSurfaceVariant,
                                onPressed: _dismiss,
                                icon: const Icon(Icons.close_rounded),
                              ),
                            )
                          : const SizedBox.shrink(),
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

/// Morphs the pill to the size of each new message. With motion off the
/// pill takes its new size at once: a zero-length AnimatedSize would relayout
/// itself inside its own layout.
class _SizeMorph extends StatelessWidget {
  const _SizeMorph({
    required this.still,
    required this.duration,
    required this.alignment,
    required this.child,
  });
  final bool still;
  final Duration duration;
  final Alignment alignment;
  final Widget child;
  @override
  Widget build(BuildContext context) => still
      ? child
      : AnimatedSize(
          duration: duration,
          curve: Motion.emphasized,
          alignment: alignment,
          child: child,
        );
}

/// The colours of one kind of toast.
class _Tone {
  const _Tone(this.strong, this.container, this.onContainer);
  final Color strong, container, onContainer;

  static _Tone of(ColorScheme cs, ToastKind kind) => switch (kind) {
    ToastKind.success => _Tone(
      cs.primary,
      cs.primaryContainer,
      cs.onPrimaryContainer,
    ),
    ToastKind.warning => _Tone(
      cs.tertiary,
      cs.tertiaryContainer,
      cs.onTertiaryContainer,
    ),
    ToastKind.error => _Tone(cs.error, cs.errorContainer, cs.onErrorContainer),
    ToastKind.info => _Tone(
      cs.secondary,
      cs.secondaryContainer,
      cs.onSecondaryContainer,
    ),
  };
}

/// Where [v] is between [a] and [b], from 0 to 1.
double _span(double v, double a, double b) =>
    ((v - a) / (b - a)).clamp(0.0, 1.0);

/// The kind's mark, drawn rather than set from a font. Each kind has its own
/// M3 Expressive shape of glass, which morphs in from a circle and turns
/// into place while one ring pulses out. Then the glyph draws itself with a
/// gesture of its kind: the tick pops, the cross shakes, the exclamation
/// mark wobbles and the dot of the i hops. A custom icon pops in with a
/// wiggle instead.
class _Badge extends StatefulWidget {
  const _Badge({
    required this.kind,
    required this.tone,
    required this.still,
    this.icon,
  });
  final ToastKind kind;
  final _Tone tone;
  final bool still;
  final IconData? icon;

  static const size = 40.0;

  @override
  State<_Badge> createState() => _BadgeState();
}

class _BadgeState extends State<_Badge> with SingleTickerProviderStateMixin {
  late final _play = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void initState() {
    super.initState();
    if (widget.still) {
      _play.value = 1;
    } else {
      _play.forward();
    }
  }

  @override
  void dispose() {
    _play.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final icon = widget.icon;
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: _Badge.size,
        child: CustomPaint(
          painter: _BadgePainter(
            _play,
            kind: widget.kind,
            tone: widget.tone,
            dark: Theme.of(context).brightness == Brightness.dark,
            custom: icon != null,
          ),
          child: icon == null
              ? null
              : AnimatedBuilder(
                  animation: _play,
                  builder: (context, child) {
                    final v = _play.value;
                    final pop = Curves.easeOutBack.transform(_span(v, .2, .6));
                    final wiggle = _span(v, .55, 1);
                    return Opacity(
                      opacity: _span(v, .2, .3),
                      child: Transform.rotate(
                        angle:
                            math.sin(wiggle * math.pi * 2) * .22 * (1 - wiggle),
                        child: Transform.scale(
                          scale: math.max(pop, .01),
                          child: child,
                        ),
                      ),
                    );
                  },
                  child: Icon(icon, size: 19, color: widget.tone.onContainer),
                ),
        ),
      ),
    );
  }
}

class _BadgePainter extends CustomPainter {
  _BadgePainter(
    this.play, {
    required this.kind,
    required this.tone,
    required this.dark,
    required this.custom,
  }) : super(repaint: play);
  final Animation<double> play;
  final ToastKind kind;
  final _Tone tone;
  final bool dark, custom;

  OrganicShape get _shape => custom
      ? OrganicShape.cookie9
      : switch (kind) {
          ToastKind.info => OrganicShape.cookie6,
          ToastKind.success => OrganicShape.sunny,
          ToastKind.warning => OrganicShape.softBurst,
          ToastKind.error => OrganicShape.cookie4,
        };

  @override
  void paint(Canvas canvas, Size size) {
    final v = play.value;
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final shape = _shape;
    final grow = Curves.easeOutBack.transform(_span(v, 0, .45));
    final morph = Curves.easeInOutCubic.transform(_span(v, .05, .55));
    final turn = -.9 * (1 - Curves.easeOutCubic.transform(_span(v, 0, .7)));
    final shake = kind == ToastKind.error && !custom ? _span(v, .6, 1) : 0.0;
    final dx = math.sin(shake * math.pi * 5) * 2.4 * (1 - shake);

    // One ring pulses out as the badge lands.
    final ring = _span(v, .15, .8);
    if (ring > 0 && ring < 1) {
      final e = Curves.easeOutCubic.transform(ring);
      canvas.drawPath(
        shapePath(
          shapeRadii(shape),
          Rect.fromCircle(center: c, radius: r * (.86 + .5 * e)),
          rotation: turn * .5,
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .5 + 1.5 * (1 - e)
          ..color = tone.strong.withValues(alpha: .45 * (1 - e)),
      );
    }

    canvas.save();
    canvas.translate(c.dx + dx, c.dy);
    canvas.scale(math.max(grow, .01));
    canvas.translate(-c.dx, -c.dy);
    final rect = Rect.fromCircle(center: c, radius: r * .86);
    final body = shapePath(
      morphRadii(OrganicShape.circle, shape, morph),
      rect,
      rotation: turn,
    );
    // A soft shadow in the kind's colour lifts the badge off the glass.
    canvas.drawPath(
      body.shift(const Offset(0, 1.5)),
      Paint()
        ..color = tone.strong.withValues(alpha: dark ? .45 : .28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5),
    );
    canvas.drawPath(
      body,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(tone.container, Colors.white, dark ? .1 : .3)!,
            Color.lerp(tone.container, tone.strong, dark ? .28 : .22)!,
          ],
        ).createShader(rect),
    );
    // A sheen across the top, like the glass around it, and a lit rim.
    canvas.save();
    canvas.clipPath(body);
    canvas.drawOval(
      Rect.fromCenter(
        center: rect.topCenter + Offset(-r * .2, r * .3),
        width: r * 1.4,
        height: r * .8,
      ),
      Paint()
        ..color = Colors.white.withValues(alpha: dark ? .12 : .4)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.restore();
    canvas.drawPath(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: dark ? .25 : .7),
            tone.strong.withValues(alpha: .22),
          ],
        ).createShader(rect),
    );
    if (!custom) _glyph(canvas, c, r * .46, v);
    canvas.restore();
  }

  /// The kind's glyph in a box of ±[u] around [c], [v] into the animation.
  void _glyph(Canvas canvas, Offset c, double u, double v) {
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = u * .26
      ..color = tone.onContainer;
    final ink = Paint()..color = tone.onContainer;
    Offset at(double x, double y) => c + Offset(x, y) * u;
    void stroke(List<Offset> points, double progress) {
      if (progress <= 0) return;
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (final p in points.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      for (final m in path.computeMetrics()) {
        canvas.drawPath(m.extractPath(0, m.length * progress), pen);
      }
    }

    void dot(Offset at, double scale) {
      if (scale > 0) canvas.drawCircle(at, u * .2 * scale, ink);
    }

    void around(
      Offset pivot,
      double angle,
      double scale,
      void Function() draw,
    ) {
      canvas.save();
      canvas.translate(pivot.dx, pivot.dy);
      canvas.rotate(angle);
      canvas.scale(scale);
      canvas.translate(-pivot.dx, -pivot.dy);
      draw();
      canvas.restore();
    }

    switch (kind) {
      case ToastKind.success:
        // The tick draws itself, then pops.
        final pop = math.sin(math.pi * _span(v, .7, .92));
        around(c, 0, 1 + .16 * pop, () {
          stroke([
            at(-.8, .05),
            at(-.25, .6),
            at(.85, -.55),
          ], Curves.easeInOutCubic.transform(_span(v, .3, .7)));
        });
      case ToastKind.error:
        // The cross strikes twice; the badge shakes after it.
        stroke([
          at(-.6, -.6),
          at(.6, .6),
        ], Curves.easeOutCubic.transform(_span(v, .3, .5)));
        stroke([
          at(.6, -.6),
          at(-.6, .6),
        ], Curves.easeOutCubic.transform(_span(v, .42, .62)));
      case ToastKind.warning:
        // The mark grows, its dot lands, and it wobbles for attention.
        final w = _span(v, .68, 1);
        around(at(0, .8), math.sin(w * math.pi * 3) * .24 * (1 - w), 1, () {
          stroke([
            at(0, -.85),
            at(0, .25),
          ], Curves.easeOutCubic.transform(_span(v, .3, .56)));
          dot(at(0, .78), Curves.easeOutBack.transform(_span(v, .5, .68)));
        });
      case ToastKind.info:
        // The dot pops in, the stem grows under it, and the dot hops.
        final hop = math.sin(math.pi * _span(v, .7, .92));
        dot(
          at(0, -.72 - .35 * hop),
          Curves.easeOutBack.transform(_span(v, .3, .48)),
        );
        stroke([
          at(0, -.15),
          at(0, .8),
        ], Curves.easeOutCubic.transform(_span(v, .42, .68)));
    }
  }

  @override
  bool shouldRepaint(_BadgePainter old) =>
      old.kind != kind ||
      old.custom != custom ||
      old.dark != dark ||
      old.tone.strong != tone.strong ||
      old.tone.container != tone.container ||
      old.tone.onContainer != tone.onContainer;
}

/// The same message again while it is still on screen: ×2, ×3…
class _Count extends StatelessWidget {
  const _Count({required this.count, required this.tone});
  final int count;
  final _Tone tone;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    key: ValueKey(count),
    tween: Tween(begin: 1.4, end: 1),
    duration: Motion.durationOf(context, Motion.medium4),
    curve: Curves.elasticOut,
    builder: (context, s, child) => Transform.scale(scale: s, child: child),
    child: Container(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.sm,
        vertical: Space.xxs,
      ),
      decoration: BoxDecoration(
        color: tone.container,
        borderRadius: BorderRadius.circular(Corners.full),
      ),
      child: Text(
        '×$count',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: tone.onContainer,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ),
  );
}
