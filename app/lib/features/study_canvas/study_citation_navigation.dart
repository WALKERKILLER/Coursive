part of 'study_canvas.dart';

class _StudyCitationNavigation {
  final pending = <String, Future<void>>{};

  /// Views left by following citations, newest last; see [_goBack].
  final bookmarks = <_ViewMark>[];

  /// The citation under the pointer or keyboard focus, or the one just followed.
  final focus = ValueNotifier<Map?>(null);
  late final sweep = AnimationController(
    vsync: vsync,
    duration: Motion.medium2,
  );
  late final landing = AnimationController(
    vsync: vsync,
    duration: const Duration(milliseconds: 2400),
  );
  Rect? highlight;

  _StudyCitationNavigation(this.vsync);
  final TickerProvider vsync;
  void dispose() {
    focus.dispose();
    sweep.dispose();
    landing.dispose();
  }
}
