import 'dart:ui';

import 'study_transform.dart';

class StudyTransformGesture {
  Offset? rotatePivot;
  double rotateLast = 0;
  StudyTransformSession? session;
  int? pointer;
  int? corner;
  Offset start = Offset.zero;
  Offset vector = Offset.zero;
  double rotationRaw = 0;
  double rotationBase = 0;
  String? rotationLabel;
  StudyAngleSnap angleSnap = StudyAngleSnap();
  String? draggedCard;

  StudyTransformSession? finish({required bool cancel}) {
    final current = session;
    session = null;
    pointer = null;
    corner = null;
    rotatePivot = null;
    draggedCard = null;
    if (cancel) {
      current?.cancel();
    } else {
      current?.commit();
    }
    return current;
  }
}
