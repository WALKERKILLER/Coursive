part of 'study_canvas.dart';

class _StudyControlLayout {
  StudyDockPlacement penPlacement = const StudyDockPlacement(
    StudyDockEdge.bottom,
  );
  bool dockSmall = false;
  final penItemKeys = <int, GlobalKey>{};
  final eraserKey = GlobalKey();
  final selectionMenuKey = GlobalKey();
  final cardActionsKey = GlobalKey();
  bool selectionToolbarDocked = false;
  bool selectionMeasurePending = false;
  List<Rect> selectionObstacles = [];
  final topBarKey = GlobalKey();
  final moduleKey = GlobalKey();
  final toolbarKey = GlobalKey();
  bool hasLocalDock = false;
  final dockKey = GlobalKey();
  final zoomKey = GlobalKey();

  Iterable<GlobalKey> get controls => [
    dockKey,
    zoomKey,
    selectionMenuKey,
    cardActionsKey,
    moduleKey,
    toolbarKey,
    topBarKey,
  ];
}
