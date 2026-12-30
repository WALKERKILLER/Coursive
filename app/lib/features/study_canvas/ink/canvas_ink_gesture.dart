import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../../../core/ink_curve.dart';
import '../../../core/stylus_contact.dart';
import '../model/study_document.dart';
import '../model/study_shape.dart';

/// Fixed-length, read-only view. Prefixes live only for this gesture. The
/// optional prediction is display-only and never enters the committed points.
class _Samples extends ListBase<InkPoint> {
  _Samples(this.real, this.start, this.count, [this.forecast = const []]);
  final List<InkPoint> real, forecast;
  final int start, count;
  @override
  int get length => count + forecast.length;
  @override
  set length(int value) => throw UnsupportedError('read only');
  @override
  InkPoint operator [](int index) {
    RangeError.checkValidIndex(index, this);
    return index < count ? real[start + index] : forecast[index - count];
  }

  @override
  void operator []=(int index, InkPoint point) => throw UnsupportedError('read only');
}

/// Owns the active samples and the pen settings captured at contact-down.
/// On commit the document receives this list and the next stroke gets a new one.
class CanvasInkGesture {
  List<InkPoint> points = [];
  final prefix = <StudyStroke>[];
  int _prefixEnd = 0;
  final prefixRevision = ValueNotifier(0);
  final press = PenPress();
  final hold = StudyShapeHold();
  final motion = PenMotion();
  final _curve = InkCurve();
  int _budget = 0;
  StudyBrush brush = const StudyBrush();
  StudyBrush get tailBrush => brush.section(_prefixEnd == 0, true);
  String anchor = '', tool = 'pen';
  double width = 3;
  int color = 0;
  Path? _marker;
  int _markerEnd = 0;

  void begin(
    StudyDocument d,
    InkPoint first, {
    required String surface,
    required StudyBrush preset,
    required double size,
    required int argb,
    required bool highlighter,
    Duration time = Duration.zero,
  }) {
    anchor = surface;
    brush = preset;
    width = size;
    color = argb;
    tool = highlighter ? 'highlighter' : 'pen';
    final remaining = 499900 - d.inkPointCount;
    _budget = highlighter ? remaining : math.min(remaining * 64 ~/ 65, (29999 - d.strokes.length) * 64);
    _curve.reset();
    motion.reset(first.p, time);
    points = [first];
    clearPrefix();
  }

  StudyStroke stroke(StudyDocument d, [List<InkPoint>? samples]) {
    // If the surface disappeared mid-contact, keep the real world samples
    // as free ink. A dangling anchor would invalidate the entire save.
    final target = anchor.isNotEmpty && d.cardById(anchor) == null ? '' : anchor;
    return StudyStroke(
      id: studyId(),
      layer: d.activeLayer,
      points: samples ?? points,
      color: color,
      width: width,
      brush: samples == null ? brush : brush.section(_prefixEnd == 0, false),
      tool: tool,
      anchor: target,
      page: d.inkPage(target),
    );
  }

  void append(StudyDocument d, Offset p, double pressure, {bool lift = false, Duration time = Duration.zero}) {
    if (!p.isFinite || points.isEmpty) return;
    final previous = points.last;
    final response = lift ? 1.0 : motion.response(p, time, d.zoom, brush.smoothing);
    final delta = (p - previous.p) * response;
    if (delta.distance < (lift ? .001 : .4) / d.zoom || points.length >= _budget) {
      return;
    }
    if (tool == 'pen' && !lift) {
      pressure = motion.pressure(pressure, brush.velocityPressure);
    }
    _curve.append(
      previous.p,
      previous.p + delta,
      d.zoom,
      (position, t) {
        points.add(InkPoint(position, previous.pressure + (pressure - previous.pressure) * t));
      },
      limit: _budget - points.length,
      maxStep: lift || tool == 'highlighter' ? double.infinity : 4,
    );
    if (lift || tool == 'highlighter') return;
    final old = _prefixEnd;
    while (points.length - _prefixEnd > 65) {
      prefix.add(stroke(d, _Samples(points, _prefixEnd, 65)));
      _prefixEnd += 64;
    }
    if (old != _prefixEnd) prefixRevision.value++;
  }

  List<InkPoint> tail(List<InkPoint> forecast) => _Samples(points, _prefixEnd, points.length - _prefixEnd, forecast);

  /// Translucent ink must composite once. Extend only the real prefix, then
  /// append prediction to a temporary path so corrections leave no dark joins.
  Path? markerPath(List<InkPoint> forecast) {
    if (tool != 'highlighter' || points.isEmpty) return null;
    if (_marker == null) {
      final first = points.first.p;
      _marker = Path()..moveTo(first.dx, first.dy);
      _markerEnd = 1;
    }
    for (; _markerEnd < points.length; _markerEnd++) {
      final p = points[_markerEnd].p;
      _marker!.lineTo(p.dx, p.dy);
    }
    if (forecast.isEmpty) return _marker;
    final preview = Path.from(_marker!);
    for (final point in forecast) {
      preview.lineTo(point.p.dx, point.p.dy);
    }
    return preview;
  }

  void clearPrefix() {
    _marker = null;
    _markerEnd = _prefixEnd = 0;
    if (prefix.isEmpty) return;
    prefix.clear();
    prefixRevision.value++;
  }

  void clear() {
    press.reset();
    hold.reset();
    points = [];
    clearPrefix();
  }

  void dispose() {
    clear();
    prefixRevision.dispose();
  }
}

/// Filters only real samples. Extrapolation consumes the direction and speed
/// estimates but has no way to feed forecast coordinates back into the filter.
class PenMotion {
  Offset _last = Offset.zero, _direction = Offset.zero;
  Duration _time = Duration.zero;
  double _reach = 0;
  double _velocity = 0;
  double pressure(double raw, double weight) {
    if (weight <= 0) return raw;
    // Blend the device signal with a low-pass velocity estimate. The value
    // recorded in InkPoint is the final sample, never recomputed on replay.
    final simulated = .25 + .7 / (1 + _velocity / 580);
    return (raw + (simulated - raw) * weight).clamp(0, 1);
  }

  void reset(Offset first, Duration time) {
    _last = first;
    _time = time;
    _velocity = 0;
    _direction = Offset.zero;
    _reach = 0;
  }

  double response(Offset actual, Duration time, double zoom, double smoothing) {
    final step = (actual - _last) * zoom;
    final micros = (time - _time).inMicroseconds;
    final speed = step.distance * 1e6 / (micros > 0 ? micros.clamp(1000, 64000) : 8333);
    _velocity += (speed.clamp(0, 4500) - _velocity) * .42;
    _last = actual;
    _time = time;
    if (step.distance < .18) {
      _reach = 0;
      return 1 - smoothing * .8;
    }
    final direction = step / step.distance;
    final turn = _direction == Offset.zero ? 1.0 : _dot(_direction, direction);
    _direction = direction;
    // Drop predictions at reversals and on slow stops. A shallow turn
    // shortens the horizon, as does a low instantaneous speed.
    _reach = speed < 65 ? 0 : math.min(48.0, speed * .013) * ((turn - .45) / .5).clamp(0.0, 1.0);
    final follow = ((speed - 90) / 1200).clamp(0.0, 1.0);
    return turn < .45 ? 1 : 1 - smoothing * (.84 - .82 * follow);
  }

  static double _dot(Offset a, Offset b) => a.dx * b.dx + a.dy * b.dy;

  /// Coordinates here are screen pixels relative to the real tip.
  bool accepts(Offset offset, Offset previous) {
    if (_reach == 0 || !offset.isFinite || offset.distance > _reach) {
      return false;
    }
    final along = _dot(offset, _direction);
    return along > _dot(previous, _direction) && along >= offset.distance * .8;
  }
}

typedef _Sample = ({Offset point, int us, int count});

/// One screen-space dwell detector shared by canvas and page ink. Lengths
/// are indices into the actual trajectory, independent of the input rate.
class StudyShapeHold {
  static const dwell = Duration(milliseconds: 400);
  static const _radius = 9.0;
  final _window = <_Sample>[];
  Timer? _timer;
  Offset? _origin;
  int? _frozenCount;
  bool _outside = false;

  // The tip can finish a short hook after the sample count freezes. Use the
  // latest median for both fit attempts, leaving the original ink untouched.
  Offset? get settledTip => frozen ? _median(_window) : null;
  bool get frozen => _frozenCount != null;
  int fitCount(int count) => _frozenCount ?? count;

  /// Once stationary, wait for two outside observations before admitting
  /// motion again. The first may be a single spurious stylus report.
  bool suppress(Offset p) => frozen && (!_outside || (p - _origin!).distance <= _radius);

  void observe(Offset point, Duration time, int count, bool Function() tryFit) {
    final previous = _window.lastOrNull;
    var now = time.inMicroseconds;
    if (previous != null && previous.us >= now) now = previous.us + 8333;
    final sample = (point: point, us: now, count: count);
    final far = _origin != null && (point - _origin!).distance > _radius;
    if (_origin == null || far && _outside) {
      _window.clear();
      _origin = point;
      _frozenCount = null;
      _outside = false;
      _arm(tryFit);
    } else {
      _outside = far;
    }
    _window.add(sample);
    while (_window.length > 32 || now - _window.first.us > 80000) {
      _window.removeAt(0);
    }
    if (frozen || _window.length < 6 || now - _window.first.us < 48000) return;
    // Sort only the bounded dwell window, never the entire stroke.
    final center = _median(_window);
    final radii = [for (final s in _window) (s.point - center).distance]..sort();
    final n = _window.length ~/ 2;
    final delta = _median(_window.skip(n)) - _median(_window.take(n));
    final speed = delta.distance * 1e6 / (_window[n].us - _window.first.us);
    if (radii[(radii.length * .85).floor()] <= _radius && speed <= 90) {
      _origin = center;
      // Do not trim an intentional short hook entering the dwell window.
      // Keep everything up to the first sample in the settled inner cluster.
      _frozenCount = _window.firstWhere((s) => (s.point - center).distance <= 2, orElse: () => _window.last).count;
    } else if (!far && speed > 90) {
      // A slow deliberate stroke can remain within the radius. Its filtered
      // direction still advances, unlike an isolated outlier or hand tremor.
      _origin = point;
      _arm(tryFit);
    }
  }

  Offset _median(Iterable<_Sample> points) {
    final x = [for (final s in points) s.point.dx]..sort();
    final y = [for (final s in points) s.point.dy]..sort();
    return Offset(x[x.length ~/ 2], y[y.length ~/ 2]);
  }

  void _arm(bool Function() tryFit) {
    _timer?.cancel();
    _timer = Timer(dwell, () {
      if (!tryFit()) {
        _timer = Timer(const Duration(milliseconds: 100), tryFit);
      }
    });
  }

  void reset() {
    _timer?.cancel();
    _timer = null;
    _window.clear();
    _origin = null;
    _outside = false;
    _frozenCount = null;
  }
}

/// Presentation-only interpolation. Lifting during the animation always
/// commits the final geometry and never an intermediate frame.
class ShapeSnap {
  int? _frame;
  void cancel() {
    if (_frame != null) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(_frame!);
    }
    _frame = null;
  }

  void start(StudyShape shape, List<Offset> raw, void Function(List<Offset>) draw) {
    cancel();
    final from = StudyShape.transitionSource(raw);
    final to = shape.transitionTarget(from);
    Duration? start;
    void tick(Duration stamp) {
      _frame = null;
      final fraction = (stamp - (start ??= stamp)).inMicroseconds / 90000;
      if (fraction >= 1) {
        draw(shape.points);
        return;
      }
      final value = 1 - (1 - fraction) * (1 - fraction);
      draw([for (var i = 0; i < from.length; i++) Offset.lerp(from[i], to[i], value)!]);
      _frame = SchedulerBinding.instance.scheduleFrameCallback(tick);
    }

    draw(from);
    _frame = SchedulerBinding.instance.scheduleFrameCallback(tick);
  }
}

/// Require three quick direction reversals on the same axis. Ordinary
/// endpoint adjustments and small involuntary jitter should not cancel.
class ShapeWiggle {
  Offset? _extreme, _axis;
  Duration? _start;
  int _reversals = 0;

  void reset(Offset first) {
    _extreme = first;
    _axis = null;
    _start = null;
    _reversals = 0;
  }

  bool add(Offset p, Duration stamp) {
    if (_extreme == null || _start != null && (stamp - _start!).inMilliseconds > 450) {
      reset(p);
      return false;
    }
    final delta = p - _extreme!;
    if (delta.distance > 55) {
      reset(p);
      return false;
    }
    if (_axis == null) {
      if (delta.distance >= 9) {
        _axis = delta / delta.distance;
        _start = stamp;
        _extreme = p;
      }
      return false;
    }
    final axis = _axis!;
    final along = axis.dx * delta.dx + axis.dy * delta.dy;
    final across = (axis.dx * delta.dy - axis.dy * delta.dx).abs();
    if (across > 16) {
      reset(p);
    } else if (along > 0) {
      _extreme = p;
    } else if (along <= -10) {
      _axis = -axis;
      _extreme = p;
      _reversals++;
    }
    return _reversals >= 3;
  }
}

/// A short-lived capability to adjust the most recent fitted gesture.
/// As soon as another edit, undo or layer change occurs, its original
/// checkpoint is no longer at the head of history and must be left alone.
class ShapeTail {
  ShapeTail(this._ink, this._start, [this.document])
    : _last = _ink.last,
      _revision = document?.edit,
      _scroll = document?.paperScroll[_ink.last.anchor];

  final List<StudyStroke> _ink;
  final int _start;
  final StudyDocument? document;
  final double? _scroll;
  int? _revision;
  StudyStroke _last;
  StudyStroke get last => _last;

  bool get valid =>
      _ink.length > _start &&
      identical(_ink.last, _last) &&
      document?.edit == _revision &&
      document?.paperScroll[_last.anchor] == _scroll &&
      (document?.editable(_last.layer) ?? true);

  bool replace(List<StudyStroke> pieces) {
    if (!valid || pieces.length != _ink.length - _start) return false;
    for (final (i, piece) in pieces.indexed) {
      if (_ink[_start + i].id != piece.id || piece.gesture != _last.gesture) {
        return false;
      }
    }
    _ink.replaceRange(_start, _ink.length, pieces);
    _last = pieces.last;
    document?.shapeAdjusted(_last);
    _revision = document?.edit;
    return true;
  }
}
