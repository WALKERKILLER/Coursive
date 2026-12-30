import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../model/study_document.dart';

/// The document holds the full precision input target for same-frame hit tests.
/// Only the frame callback publishes that target to the retained scene.
class CameraController {
  CameraController(this.vsync, this.publish);
  final TickerProvider vsync;
  final VoidCallback publish;
  final revision = ValueNotifier(0);
  final zoomPercent = ValueNotifier(100);
  final paintZoom = ValueNotifier(1.0);

  // This display projection also needs seeding when a saved view is restored.
  void syncZoom(StudyDocument d) {
    paintZoom.value = d.zoom;
    zoomPercent.value = (d.zoom * 100).round();
  }

  Size viewport = const Size(1000, 700);
  int? _frame;
  late final fly = AnimationController.unbounded(vsync: vsync)..addListener(() => _flyStep?.call());
  void Function()? _flyStep;
  CameraFlight? _flight;
  bool get animating => _flight != null || _glide != null || _edge != null;
  final _trails = Expando<ViewTrail>();
  final _clock = Stopwatch()..start();
  ViewTrail _trail(StudyDocument d) => _trails[d] ??= ViewTrail();
  (StudyDocument, CameraView)? _visiting;

  // Commit one stop per sequence, including a view handed off to a pen.
  void finishGesture(StudyDocument d, CameraView origin) {
    if (d.zoom != origin.$2 || (d.camera - origin.$1).distanceSquared > 1e-16) {
      _trail(d).remember(origin);
    }
  }

  void _rememberWheel(StudyDocument d) => _trail(d).remember((d.camera, d.zoom), continuous: _clock.elapsed);

  bool canVisit(StudyDocument d, bool forward) {
    final pending = _visiting;
    final current = pending != null && identical(pending.$1, d) ? pending.$2 : (d.camera, d.zoom);
    return _trail(d).canVisit(current, forward);
  }

  bool visit(StudyDocument d, {required bool forward, required bool reduceMotion, required bool Function() isCurrent}) {
    if (!isCurrent()) return false;
    // A second navigation key can arrive before the first animation ticks.
    // Exchange whole stops, never a frame between two stops.
    final pending = _visiting;
    final current = pending != null && identical(pending.$1, d) ? pending.$2 : (d.camera, d.zoom);
    final next = _trail(d).visit(current, forward: forward);
    if (next == null) return false;
    flyTo(d, next.$1, next.$2, reduceMotion: reduceMotion, isCurrent: isCurrent, record: false);
    if (_flight != null) _visiting = (d, next);
    return true;
  }

  double? _wheelTarget;
  Offset? _wheelFocus;
  double _wheelDirection = 0;
  VelocityTracker? _velocity;
  Duration? _lastSample;
  void Function(Duration)? _glide;

  void queueFrame() {
    _frame ??= WidgetsBinding.instance.scheduleFrameCallback((time) {
      _frame = null;
      _glide?.call(time);
      final move = _edge;
      if (move != null) {
        final dt = _edgeTime == null ? 0.0 : ((time - _edgeTime!).inMicroseconds / 1e6).clamp(0.0, .032);
        _edgeTime = time;
        if (move(dt)) {
          queueFrame();
        } else {
          stopEdge();
        }
      }
      publish();
    });
  }

  bool Function(double dt)? _edge;
  Duration? _edgeTime;
  void stopEdge() {
    _edge = null;
    _edgeTime = null;
  }

  void trackEdge(StudyDocument d, Offset local, {required bool Function() active, required VoidCallback reproject}) {
    if (edgeVelocity(local, viewport) == Offset.zero) {
      stopEdge();
      return;
    }
    _edge = (dt) {
      if (!active()) return false;
      final speed = edgeVelocity(local, viewport);
      if (speed == Offset.zero) return false;
      if (dt > 0) {
        d.camera += speed * dt;
        reproject();
      }
      return true;
    };
    queueFrame();
  }

  void interrupt() {
    stopEdge();
    fly.stop();
    _visiting = null;
    _flight = null;
    _wheelFocus = null;
    _wheelTarget = null;
    _flyStep = null;
    _glide = null;
    _velocity = null;
    _lastSample = null;
  }

  void position(StudyDocument d, Offset camera) {
    if (!camera.isFinite) return;
    d.camera = camera;
    queueFrame();
  }

  void anchor(StudyDocument d, Offset world, Offset screen, double zoom) {
    if (!zoom.isFinite || !world.isFinite || !screen.isFinite) return;
    final scale = zoom.clamp(.05, 8.0);
    final at = screen - world * scale;
    if (!at.isFinite || (d.zoom == scale && at == d.camera)) return;
    d.zoom = scale;
    position(d, at);
  }

  void zoomBy(StudyDocument d, Offset screen, double factor) {
    if (!screen.isFinite || !factor.isFinite || factor <= 0) return;
    final target = (d.zoom * factor).clamp(.05, 8.0);
    if (target == d.zoom) return;
    interrupt();
    _trail(d).remember((d.camera, d.zoom));
    anchor(d, ViewportTransform.of(d).world(screen), screen, target);
  }

  // Wheel and PanZoom streams carry native momentum. Only a raw, one-finger
  // Android or iOS drag can seed a fling. A pinch, cancellation or pause clears it.
  void beginPan(PointerDownEvent e, TargetPlatform platform) =>
      startTracking(e.kind, platform, e.localPosition, e.timeStamp);

  // A pinch handoff starts with the surviving finger, never the lifted one.
  void startTracking(PointerDeviceKind kind, TargetPlatform platform, Offset at, Duration time) {
    interrupt();
    if (kind != PointerDeviceKind.touch || (platform != TargetPlatform.android && platform != TargetPlatform.iOS)) {
      return;
    }
    _velocity = VelocityTracker.withKind(kind)..addPosition(time, at);
    _lastSample = time;
  }

  void sample(PointerEvent e) {
    if (_velocity == null) return;
    _lastSample = e.timeStamp;
    _velocity!.addPosition(e.timeStamp, e.localPosition);
  }

  void endPan(StudyDocument d, PointerEvent e, {required bool reduceMotion}) {
    final tracker = _velocity, last = _lastSample;
    _velocity = null;
    _lastSample = null;
    if (tracker == null ||
        e is! PointerUpEvent ||
        reduceMotion ||
        last == null ||
        e.timeStamp - last > const Duration(milliseconds: 50)) {
      return;
    }
    final estimate = tracker.getVelocityEstimate();
    if (estimate == null || estimate.duration.inMilliseconds < 20 || estimate.offset.distance < 10) {
      return;
    }
    final velocity = estimate.pixelsPerSecond;
    final speed = velocity.distance;
    if (!speed.isFinite || speed < 160) return;
    // Compress only the high end. Exponential decay integrates identically at
    // 60 and 120 Hz and leaves less than one logical pixel at rest.
    final initial = velocity / math.sqrt(1 + (speed / 7200) * (speed / 7200));
    const friction = 4.8;
    final origin = d.camera;
    Duration? start;
    _glide = (time) {
      final seconds = (time - (start ??= time)).inMicroseconds / 1e6;
      final decay = math.exp(-friction * seconds);
      d.camera = origin + initial * ((1 - decay) / friction);
      if (initial.distance * decay > friction) {
        queueFrame();
      } else {
        _glide = null;
      }
    };
    queueFrame();
  }

  void wheel(
    StudyDocument d,
    Offset focus,
    Offset delta, {
    required bool windows,
    required bool zooming,
    required bool reduceMotion,
    required bool Function() isCurrent,
  }) {
    if (!delta.isFinite || !focus.isFinite || delta == Offset.zero || (zooming && delta.dy == 0)) {
      return;
    }
    final steps = windows ? wheelSteps(delta) : 0.0;
    if (!zooming) {
      _rememberWheel(d);
      interrupt();
      position(d, d.camera - (steps == 0 ? delta : Offset(0, steps * 72)));
      return;
    }
    final world = ViewportTransform.of(d).world(focus);
    if (steps == 0) {
      final target = (d.zoom * math.exp((-delta.dy * .002).clamp(-6.0, 6.0))).clamp(.05, 8.0);
      if (target == d.zoom) return;
      _rememberWheel(d);
      interrupt();
      anchor(d, world, focus, target);
      return;
    }
    final base = _wheelFocus == focus && _wheelDirection == steps.sign ? _wheelTarget ?? d.zoom : d.zoom;
    final target = (base * math.pow(1.14, -steps)).clamp(.05, 8.0);
    if (target == d.zoom) return;
    _rememberWheel(d);
    // Apply part of the step on dispatch. Only the remainder is animated.
    final first = math.exp(math.log(d.zoom) * .65 + math.log(target) * .35);
    interrupt();
    anchor(d, world, focus, first);
    flyTo(
      d,
      focus - world * target,
      target,
      focus: focus,
      record: false,
      reduceMotion: reduceMotion,
      isCurrent: isCurrent,
    );
    _wheelTarget = target;
    _wheelFocus = focus;
    _wheelDirection = steps.sign;
  }

  void flyTo(
    StudyDocument d,
    Offset camera,
    double zoom, {
    required bool reduceMotion,
    required bool Function() isCurrent,
    bool record = true,
    Offset? focus,
  }) {
    if (!camera.isFinite || !zoom.isFinite || zoom <= 0 || !isCurrent()) return;
    zoom = zoom.clamp(.05, 8.0);
    final centre = focus ?? viewport.center(Offset.zero);
    final previous = _flight;
    final time = fly.value;
    final carry = previous != null && previous.focus == centre;
    final path = CameraFlight(
      origin: (centre - d.camera) / d.zoom,
      target: (centre - camera) / zoom,
      zoom: d.zoom,
      targetZoom: zoom,
      focus: centre,
      frequency: focus == null ? 31 : 70,
      velocity: carry ? previous.velocity(time) : Offset.zero,
      logVelocity: carry ? previous.logVelocity(time) : 0,
    );
    interrupt();
    if (record && (camera != d.camera || zoom != d.zoom)) {
      _trail(d).remember((d.camera, d.zoom));
    }
    void land() {
      _visiting = null;
      _flight = null;
      _flyStep = null;
      d.zoom = zoom;
      position(d, camera);
    }

    if (reduceMotion || path.isDone(0)) return land();
    _flight = path;
    _flyStep = () {
      if (!isCurrent()) return interrupt();
      final t = fly.value;
      if (path.isDone(t)) return land();
      d.zoom = path.zoom(t);
      position(d, centre - path.world(t) * d.zoom);
    };
    fly.animateWith(path);
  }

  void dispose() {
    interrupt();
    fly.dispose();
    if (_frame case final frame?) {
      WidgetsBinding.instance.cancelFrameCallbackWithId(frame);
    }
    paintZoom.dispose();
    zoomPercent.dispose();
    revision.dispose();
  }
}

/// Immutable snapshot of camera translation and uniform scale for one frame.
class ViewportTransform {
  const ViewportTransform(this.camera, this.zoom) : assert(zoom > 0);
  factory ViewportTransform.of(DocumentModel model) => ViewportTransform(model.camera, model.zoom);
  final Offset camera;
  final double zoom;
  Offset world(Offset screen) => (screen - camera) / zoom;
  Offset screen(Offset point) => camera + point * zoom;
  Rect visible(Size size) => world(Offset.zero) & (size / zoom);
  Matrix4 matrix(Offset origin) {
    final at = screen(origin);
    return Matrix4.identity()
      ..translateByDouble(at.dx, at.dy, 0, 1)
      ..scaleByDouble(zoom, zoom, 1, 1);
  }
}

/// The controller's value is elapsed seconds. All three axes therefore have
/// one clock, including when a target changes between two vsyncs.
class CameraFlight extends Simulation {
  CameraFlight({
    required this.origin,
    required this.target,
    required double zoom,
    required double targetZoom,
    required this.focus,
    this.frequency = 31,
    Offset velocity = Offset.zero,
    double logVelocity = 0,
  }) : _log = math.log(zoom),
       _targetLog = math.log(targetZoom) {
    // Preserve momentum toward a new goal, bounded by the no-overshoot
    // condition for a critically damped spring. A reversal brakes immediately.
    double limit(double speed, double delta) =>
        speed * delta <= 0 ? 0 : delta.sign * math.min(speed.abs(), delta.abs() * frequency);
    final delta = target - origin;
    _velocity = Offset(limit(velocity.dx, delta.dx), limit(velocity.dy, delta.dy));
    _logVelocity = limit(logVelocity, _targetLog - _log);
  }

  final Offset focus, origin, target;
  final double frequency, _log, _targetLog;
  late final Offset _velocity;
  late final double _logVelocity;

  double _decay(double t) => math.exp(-frequency * t);
  Offset get _slope => (origin - target) * frequency + _velocity;
  double get _logSlope => (_log - _targetLog) * frequency + _logVelocity;
  Offset world(double t) => target + (origin - target + _slope * t) * _decay(t);
  double zoom(double t) => math.exp(_targetLog + (_log - _targetLog + _logSlope * t) * _decay(t));
  Offset velocity(double t) => (_velocity - _slope * (t * frequency)) * _decay(t);
  double logVelocity(double t) => (_logVelocity - _logSlope * t * frequency) * _decay(t);

  @override
  double x(double time) => time;
  @override
  double dx(double time) => 1;
  @override
  bool isDone(double time) =>
      (world(time) - target).distance * math.exp(_targetLog) < .05 &&
      ((_log - _targetLog + _logSlope * time) * _decay(time)).abs() < .000025;
}

/// Windows drivers can report logical pixels or notches. Only quantized
/// single-axis events take the notch curve. Fractional input stays 1:1.
double wheelSteps(Offset delta) {
  if (delta.dx != 0 || !delta.isFinite || delta.dy == 0) return 0;
  for (final unit in const [120, 100, 60, 48]) {
    if (delta.dy % unit == 0) return (delta.dy / unit).clamp(-6.0, 6.0);
  }
  return 0;
}

typedef CameraView = (Offset, double);

CameraView? centeredCardView(Rect bounds, Rect area) {
  if (bounds.isEmpty || area.isEmpty) return null;
  final zoom = math.min(area.width / bounds.width, area.height / bounds.height).clamp(.05, 1.25);
  return (area.center - bounds.center * zoom, zoom);
}

/// Plain values only. Each controller keeps a separate trail per document.
class ViewTrail {
  final _back = <CameraView>[], _forward = <CameraView>[];
  Duration? _lastInput;
  void _push(List<CameraView> stack, CameraView view) {
    if (stack.lastOrNull == view) return;
    if (stack.length == 32) stack.removeAt(0);
    stack.add(view);
  }

  void remember(CameraView view, {Duration? continuous}) {
    final previous = _lastInput;
    _lastInput = continuous;
    if (continuous != null && previous != null && continuous - previous < const Duration(milliseconds: 300)) {
      return;
    }
    if (_back.lastOrNull == view) return;
    _push(_back, view);
    _forward.clear();
  }

  bool canVisit(CameraView current, bool forward) => (forward ? _forward : _back).any((item) => item != current);

  CameraView? visit(CameraView current, {required bool forward}) {
    final from = forward ? _forward : _back;
    _lastInput = null;
    while (from.isNotEmpty) {
      final next = from.removeLast();
      if (next == current) continue;
      _push(forward ? _back : _forward, current);
      return next;
    }
    return null;
  }
}

/// Translation of the paper in logical pixels per second. The quadratic
/// ramp starts at zero and remains bounded while a pointer is outside.
Offset edgeVelocity(Offset point, Size viewport) {
  if (!point.isFinite || viewport.isEmpty) return Offset.zero;
  double axis(double p, double extent) {
    final band = math.min(64.0, extent / 4);
    final depth = (1 - math.min(p, extent - p) / band).clamp(0.0, 1.0);
    return (p < extent / 2 ? 1 : -1) * depth * depth * 900;
  }

  return Offset(axis(point.dx, viewport.width), axis(point.dy, viewport.height));
}
