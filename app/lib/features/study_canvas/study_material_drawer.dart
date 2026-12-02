part of 'study_canvas.dart';

class _StudyMaterialDrawer {
  /// The open 课次素材 tab, or null when the shelf is away.
  _ShelfTab? tab;

  /// The open 课次素材 tab, or null when the shelf is away.
  _ShelfTab? lastTab;
  final key = GlobalKey();

  /// Where a dragged shelf item would land, in canvas pixels.
  final dropHint = ValueNotifier<Rect?>(null);

  void toggle(_ShelfTab? requested, _ShelfTab initial) {
    tab = tab == null || (requested != null && requested != tab)
        ? requested ?? lastTab ?? initial
        : null;
    lastTab = tab ?? lastTab;
  }
}
