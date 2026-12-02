import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

import '../../core/ink_curve.dart';
import 'study_document.dart';
import 'study_shape.dart';

class StudyStrokeInput {
  StudyBrush gestureBrush = const StudyBrush();
  double gestureWidth = 3;
  int gestureColor = 0xff25344a;
  Timer? shapeTimer;
  Timer? predictionExpiry;
  List<InkPoint> predicted = [];
  int acceptedPredictions = 0;
  int? lastRealStylusTime;
  Offset lastRealStylusPosition = Offset.zero;
  Offset? shapeHoldOrigin;
  Offset? shapeHandle;
  StudyShape? shape;
  List<InkPoint>? shapePreview;
  final live = ValueNotifier(0);
  List<InkPoint> points = [];
  final List<StudyStroke> prefix = [];
  int prefixEnd = 0;
  final prefixRevision = ValueNotifier<int>(0);
  void clearPrefix() {
    prefixEnd = 0;
    if (prefix.isEmpty) return;
    prefix.clear();
    prefixRevision.value++;
  }

  String anchor = '';
  int? drawingPointer;
  bool committingPlainInk = false;
  final curve = InkCurve();
  int pointBudget = 20000;
  void cancelShapeHold() {
    shapeTimer?.cancel();
    shapeTimer = null;
    shapeHoldOrigin = null;
  }

  void resetShape() {
    cancelShapeHold();
    shape = null;
    shapeHandle = null;
    shapePreview = null;
  }

  void clearPrediction() {
    predictionExpiry?.cancel();
    predictionExpiry = null;
    if (predicted.isEmpty) return;
    predicted = [];
    live.value++;
  }

  void recordStylusSample(PointerEvent e) {
    clearPrediction();
    lastRealStylusTime = e.kind == PointerDeviceKind.stylus
        ? e.timeStamp.inMilliseconds
        : null;
    lastRealStylusPosition = e.position;
  }

  void appendSample(
    StudyDocument d,
    Offset p,
    double pressure, {
    required bool highlighter,
  }) {
    final previous = points.last,
        delta = (p - previous.p) * (1 - gestureBrush.smoothing * .7);
    if (delta.distance < .4 / d.zoom || points.length >= pointBudget) return;

    curve.append(
      previous.p,
      previous.p + delta,
      d.zoom,
      (position, t) {
        points.add(
          InkPoint(
            position,
            previous.pressure + (pressure - previous.pressure) * t,
          ),
        );
      },
      limit: pointBudget - points.length,
      maxStep: gestureBrush.family == 'highlighter' ? double.infinity : 4,
    );
    // Painting translucent chunks separately leaves dark bands at their joins.
    while (gestureBrush.family != 'highlighter' &&
        points.length - prefixEnd > 65) {
      prefix.add(
        StudyStroke(
          id: studyId(),
          layer: d.activeLayer,
          points: points.sublist(prefixEnd, prefixEnd + 65),
          color: gestureColor,
          width: gestureWidth,
          brush: gestureBrush,
          tool: highlighter ? 'highlighter' : 'pen',
          anchor: anchor,
          page:
              d.cards
                  .where((c) => c.id == anchor && c.type == 'pdfdoc')
                  .firstOrNull
                  ?.page ??
              0,
        ),
      );
      prefixEnd += 64;
      prefixRevision.value++;
    }
    live.value++;
  }

  void dispose() {
    cancelShapeHold();
    predictionExpiry?.cancel();
    prefixRevision.dispose();
    live.dispose();
  }
}
