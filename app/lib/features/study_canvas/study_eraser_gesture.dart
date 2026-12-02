import 'dart:async';
import 'dart:ui';

class StudyEraserGesture {
  final lasso = <Offset>[];
  Offset? cursor;
  Offset? pressureOrigin;
  Offset? pressureStart;
  double cursorRadius = 18;
  bool temporary = false;
  Timer? pressureTimer;
  int pressureKeep = 0;
  bool active = false;

  void cancelPressureHold() {
    pressureTimer?.cancel();
    pressureTimer = null;
  }
}
