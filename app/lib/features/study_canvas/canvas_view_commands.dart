import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'canvas_ports.dart';

/// Called after the canvas has excluded text fields, material focus and
/// active gestures. Brackets without Command leave citation navigation intact.
bool canvasShortcut(
  CanvasScope scope,
  LogicalKeyboardKey key,
  HardwareKeyboard keys,
) {
  if (keys.isAltPressed || scope.edits.textCard != null) return false;
  final modified = keys.isControlPressed || keys.isMetaPressed;
  final shift = keys.isShiftPressed;
  if (modified) return false;
  final actions = CanvasViewActions(scope);
  if (shift && key == LogicalKeyboardKey.digit1) {
    scope.viewport.fit();
  } else if (!shift && key == LogicalKeyboardKey.keyF ||
      shift && key == LogicalKeyboardKey.digit2) {
    actions.fitSelection();
  } else if (!shift &&
      (key == LogicalKeyboardKey.digit0 || key == LogicalKeyboardKey.numpad0)) {
    actions.actual();
  } else if (!shift &&
      (key == LogicalKeyboardKey.bracketLeft ||
          key == LogicalKeyboardKey.bracketRight)) {
    actions.visit(key == LogicalKeyboardKey.bracketRight);
  } else {
    return false;
  }
  return true;
}

class CanvasViewActions {
  CanvasViewActions(this.scope);
  final CanvasScope scope;
  ViewportBase get viewport => scope.viewport;
  void visit(bool forward) {
    final d = scope.document!;
    viewport.visibility.clearSearchHit();
    viewport.motion.visit(
      d,
      forward: forward,
      reduceMotion: MediaQuery.disableAnimationsOf(scope.context),
      isCurrent: () => identical(d, scope.document),
    );
  }

  void fitSelection() {
    final r = scope.edits.boundsOfSelection() ?? scope.edits.regionSelection;
    if (r != null) viewport.fitBounds(r);
  }

  void actual() {
    final center = scope.evidence.openArea().center;
    viewport.flyTo(center - viewport.toWorld(center), 1);
  }
}
