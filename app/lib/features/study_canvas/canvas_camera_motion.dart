import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../../theme/tokens.dart';
import 'study_document.dart';
import 'canvas_edge_scroll.dart';

/// The document holds the full precision input target for same-frame hit tests.
/// Only the frame callback publishes that target to the retained scene.
class CameraController {
  CameraController(this.vsync, this.publish);
  final TickerProvider vsync;
  final VoidCallback publish;
  final revision = ValueNotifier(0);
  final zoomPercent = ValueNotifier(100);

  // This display projection also needs seeding when a saved view is restored.
  void syncZoom(StudyDocument d) => zoomPercent.value = (d.zoom * 100).round();

  Size viewport = const Size(1000, 700);
  int? _frame;
  late final fly = AnimationController(vsync: vsync, duration: Motion.long2)
    ..addListener(() => _flyStep?.call());
  void Function()? _flyStep;
  VelocityTracker? _velocity;
  Duration? _lastSample;
  void Function(Duration)? _glide;

  void queueFrame() {
    _frame ??= WidgetsBinding.instance.scheduleFrameCallback((time) {
      _frame = null;
      _glide?.call(time);
      final move = _edge;
      if (move != null) {
        final dt = _edgeTime == null
            ? 0.0
            : ((time - _edgeTime!).inMicroseconds / 1e6).clamp(0.0, .032);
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

  void trackEdge(
    StudyDocument d,
    Offset local, {
    required bool Function() active,
    required VoidCallback reproject,
  }) {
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
    d.zoom = zoom.clamp(.05, 8);
    position(d, screen - world * d.zoom);
  }

  void zoomBy(StudyDocument d, Offset screen, double factor) {
    interrupt();
    anchor(d, ViewportTransform.of(d).world(screen), screen, d.zoom * factor);
  }

  // Wheel and PanZoom streams carry native momentum. Only a raw, one-finger
  // Android drag can seed a fling. A pinch, cancellation or pause clears it.
  void beginPan(PointerDownEvent e, TargetPlatform platform) {
    interrupt();
    if (e.kind != PointerDeviceKind.touch || platform != TargetPlatform.android) {
      return;
    }
    _velocity = VelocityTracker.withKind(e.kind);
    sample(e);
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
    if (estimate == null || estimate.duration.inMilliseconds < 30 || estimate.offset.distance < 24) {
      return;
    }
    final velocity = estimate.pixelsPerSecond;
    if (!velocity.isFinite || velocity.distance < 420) return;
    final initial = velocity / velocity.distance * math.min(velocity.distance, 5000);
    final origin = d.camera;
    Duration? start;
    _glide = (time) {
      final seconds = (time - (start ??= time)).inMicroseconds / 1e6;
      final decay = math.exp(-6 * seconds);
      d.camera = origin + initial * ((1 - decay) / 6);
      if (initial.distance * decay > 10) {
        queueFrame();
      } else {
        _glide = null;
      }
    };
    queueFrame();
  }

  /// Moves the view to [camera] at [zoom] along one eased path. The point
  /// at the centre of the window travels in a straight line while the zoom
  /// changes geometrically, so the way there stays readable. Any touch,
  /// wheel or zoom stops it where it is.
  void flyTo(
    StudyDocument d,
    Offset camera,
    double zoom, {
    required bool reduceMotion,
    required bool Function() isCurrent,
  }) {
    interrupt();
    if (reduceMotion || ((d.camera - camera).distance < 1 && (d.zoom - zoom).abs() < .001)) {
      d
        ..zoom = zoom
        ..camera = camera;
      queueFrame();
      return;
    }
    final centre = viewport.center(Offset.zero);
    final z0 = d.zoom, from = (centre - d.camera) / z0;
    final to = (centre - camera) / zoom;
    _flyStep = () {
      if (!isCurrent()) return interrupt();
      if (fly.isCompleted) {
        _flyStep = null;
        d.zoom = zoom;
        d.camera = camera;
      } else {
        final t = Motion.emphasized.transform(fly.value);
        d.zoom = z0 * math.pow(zoom / z0, t);
        d.camera = centre - Offset.lerp(from, to, t)! * d.zoom;
      }
      queueFrame();
    };
    fly.forward(from: 0);
  }

  void dispose() {
    interrupt();
    fly.dispose();
    if (_frame case final frame?) {
      WidgetsBinding.instance.cancelFrameCallbackWithId(frame);
    }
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
