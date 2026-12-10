import 'dart:io';

import '../../theme/tokens.dart';

/// Shared by the canvas controls and the application overlays above a route.
abstract final class CanvasToolbarLayout {
  static const height = 36.0;
  static double get top => Platform.isMacOS ? 28 : Space.sm;
  static bool stacked(double width) => width < 900;
  static double bottom(double width) =>
      top + (stacked(width) ? 2 * height + Space.sm : height);
}
