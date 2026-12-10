import 'dart:ui';

import 'study_selection_geometry.dart';
import 'study_transform.dart';

class CanvasSelectionTransform {
  Offset? rotatePivot;
  double rotateLast = 0;
  StudyTransformSession? transformSession;
  int? transformPointer, transformCorner;
  Offset transformStart = Offset.zero, transformVector = Offset.zero;
  double rotationRaw = 0, rotationBase = 0;
  String? rotationLabel;
  StudyAngleSnap angleSnap = StudyAngleSnap();
  StudySelectionHandle? selectionHandle;
  Rect? selectionResizeStart;
  List<Offset> selectionResizePolygon = [];
  void clearResize() {
    selectionHandle = null;
    selectionResizeStart = null;
    selectionResizePolygon = [];
  }
}
