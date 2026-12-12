import 'dart:async';
import 'dart:ui';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';

bool isPenKind(PointerDeviceKind? kind) =>
    kind == PointerDeviceKind.stylus ||
    kind == PointerDeviceKind.invertedStylus;

bool isPen(PointerEvent e) => isPenKind(e.kind);

bool temporaryEraser(PointerEvent e, {required bool buttons}) =>
    e.kind == PointerDeviceKind.invertedStylus ||
    (buttons && isPen(e) && (e.buttons & kPrimaryStylusButton) != 0);

double penPressure(PointerEvent e, {bool pencil = false}) {
  if (!isPen(e) || e.pressureMax <= e.pressureMin) return .7;
  final raw =
      (e.pressure - e.pressureMin) /
      math.max(.001, e.pressureMax - e.pressureMin);
  final pressure = raw.isFinite ? raw.clamp(.05, 1.0) : .7;
  if (!pencil || !e.tilt.isFinite) return pressure;
  return pressure +
      (1 - pressure) * .5 * math.sin(e.tilt.abs().clamp(0, math.pi / 2));
}

/// A pressure hold only belongs to touchdown. Leaving that envelope gives
/// endpoint holds to shape recognition for the remainder of the contact.
class PenPress {
  Offset? _down;
  Timer? _timer;
  bool get pending => _timer != null;

  void observe(PointerEvent e, double? threshold, VoidCallback activate) {
    if (e is PointerDownEvent) {
      reset();
      if (e.kind == PointerDeviceKind.stylus) _down = e.position;
    }
    if (_down == null) return;
    if ((e.position - _down!).distance > 6) return reset();
    // A device reporting no force range cannot request an erase.
    if (threshold == null ||
        e.pressureMax <= e.pressureMin ||
        !e.pressure.isFinite ||
        penPressure(e) < threshold) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer(const Duration(milliseconds: 380), () {
      reset();
      activate();
    });
  }

  void reset() {
    _timer?.cancel();
    _timer = null;
    _down = null;
  }
}
