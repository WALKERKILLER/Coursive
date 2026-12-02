import 'dart:ui';

import 'study_document.dart';
import 'study_selection_geometry.dart';

class CanvasSelectionController {
  final lasso = <Offset>[];
  Rect? bounds;
  bool ready = false;
  bool dragging = false;
  bool groupTransform = false;
  bool cropOnly = false;
  bool get groupSelected =>
      ready &&
      !cropOnly &&
      bounds != null &&
      (cardIds.length > 1 || detail.strokeIds.isNotEmpty);
  bool insideGroup(Offset point) =>
      groupSelected &&
      bounds!.contains(point) &&
      (groupTransform ||
          polygon.isEmpty ||
          (Path()..addPolygon(polygon, true)).contains(point));
  StudySelectionHandle? handle;
  Rect? resizeStart;
  List<Offset> resizePolygon = [];
  bool lassoRectangle = false;
  bool captureLasso = false;
  final kinds = StudySelectionKind.values.toSet();
  bool busy = false;
  List<Offset> polygon = [];
  final cardIds = <String>{};
  final detail = StudySelection();
  Rect? region;
  Rect? marquee;
  bool get wholeCardSelected => cardIds.isNotEmpty && detail.objectId == null;

  void clear() {
    ready = false;
    bounds = null;
    region = null;
    cardIds.clear();
    detail.clear();
  }

  void setCrop(Rect value, List<Offset> outline) {
    polygon = List.of(outline);
    region = bounds = detail.region = value;
    ready = true;
  }
}
