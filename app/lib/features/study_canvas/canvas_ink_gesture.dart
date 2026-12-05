import 'package:flutter/foundation.dart';

import '../../core/ink_curve.dart';
import 'study_document.dart';

class CanvasInkGesture {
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

  final inkCurve = InkCurve();
  int pointBudget = 20000;
  void dispose() => prefixRevision.dispose();
}
