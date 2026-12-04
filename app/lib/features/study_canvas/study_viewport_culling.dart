import 'dart:ui';

/// The camera transforms the existing scene until the viewport approaches its
/// edge. A smaller inner margin triggers layout before new cards enter view.
class StudyViewportCulling {
  Rect _inner = Rect.zero;
  bool overview = false;
  Rect? capture;

  bool needsLayout(Rect view, double zoom) =>
      !_inner.contains(view.topLeft) ||
      !_inner.contains(view.bottomRight) ||
      overview != _overviewAt(zoom);

  bool _overviewAt(double zoom) => overview ? zoom < .36 : zoom < .30;

  Rect layout(Rect view, double zoom) {
    overview = _overviewAt(zoom);
    _inner = view.inflate(192 / zoom);
    return view.inflate(288 / zoom);
  }

  bool showsDetail(Rect card) =>
      !overview || (capture?.overlaps(card) ?? false);
}
