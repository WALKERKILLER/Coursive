import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../theme/prefs.dart';
import '../../theme/tokens.dart';
import 'scope/canvas_ports.dart';

/// The drawer's width and scroll position. A resize keeps the turn being read
/// in place.
mixin DrawerFrame<W extends StatefulWidget> on CanvasDrawerBase<W> {
  VoidCallback? get onWidthChanged;
  double? _dragWidth;
  @override
  double prefWidth = 0;
  @override
  bool resizing = false;
  @override
  bool resizeHover = false;
  final _turnKeys = <String, GlobalKey>{};
  @override
  String? anchorTurnId;
  @override
  bool showScrollDown = false;

  @override
  GlobalKey turnKey(String id) => _turnKeys.putIfAbsent(id, GlobalKey.new);
  void forgetTurnKeys() => _turnKeys.clear();

  @override
  double drawerWidth(double width) {
    if (width <= 420) return width;
    final maxW = math.max(360.0, math.min(680.0, width * 0.65));
    final custom = _dragWidth ?? (prefWidth > 0 ? prefWidth : null);
    if (custom != null) return custom.clamp(340.0, maxW);
    return math.min(width, (width * .38).clamp(360.0, 420.0));
  }

  @override
  void setResizeHover(bool hover) {
    if (resizeHover != hover) setState(() => resizeHover = hover);
  }

  @override
  void resizeDrawer(double delta, double viewportWidth) {
    if (viewportWidth <= 420) return;
    final maxW = math.max(360.0, math.min(680.0, viewportWidth * 0.65));
    final current = drawerWidth(viewportWidth);
    final anchor = _turnKeys[anchorTurnId]?.currentContext?.findRenderObject();
    final viewport = anchor == null ? null : RenderAbstractViewport.maybeOf(anchor);
    final position = scroll.hasClients ? scroll.position : null;
    final previous = viewport != null && anchor is RenderBox && position != null
        ? viewport.getOffsetToReveal(anchor, 0).offset - position.pixels
        : null;
    if (previous != null &&
        anchor is RenderBox &&
        previous + anchor.size.height > 0 &&
        previous < position!.viewportDimension) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !scroll.hasClients || !anchor.attached || !viewport!.attached) {
          return;
        }
        final target = viewport.getOffsetToReveal(anchor, 0).offset - previous;
        scroll.jumpTo(target.clamp(scroll.position.minScrollExtent, scroll.position.maxScrollExtent));
      });
    }
    setState(() {
      resizing = true;
      _dragWidth = (current - delta).clamp(340.0, maxW);
    });
    onWidthChanged?.call();
  }

  @override
  void finishResizeDrawer(UiPrefs? prefs) {
    final next = _dragWidth;
    setState(() {
      resizing = false;
      if (next != null) prefWidth = next;
      _dragWidth = null;
    });
    if (next != null && prefs != null) {
      prefs.update((p) => p.drawerWidth = next);
    }
  }

  void updateScrollDown() {
    if (!mounted || !scroll.hasClients) return;
    final pos = scroll.position;
    final far = pos.maxScrollExtent - pos.pixels > 48;
    if (far != showScrollDown) setState(() => showScrollDown = far);
  }

  void scheduleScrollCheck() => WidgetsBinding.instance.addPostFrameCallback((_) => updateScrollDown());

  void scrollToTurn(String id, {bool jumped = false}) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    final ctx = _turnKeys[id]?.currentContext;
    if (ctx != null) {
      unawaited(
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.0,
          duration: Motion.durationOf(context, Motion.short4),
          curve: Curves.easeOutCubic,
        ).whenComplete(updateScrollDown),
      );
    } else if (!jumped && scroll.hasClients) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      scrollToTurn(id, jumped: true);
    } else {
      updateScrollDown();
    }
  });

  @override
  void scrollToBottom() {
    if (!mounted || !scroll.hasClients) return;
    final target = scroll.position.maxScrollExtent;
    final dur = Motion.durationOf(context, Motion.short4);
    if (dur == Duration.zero) {
      scroll.jumpTo(target);
      updateScrollDown();
    } else {
      unawaited(scroll.animateTo(target, duration: dur, curve: Curves.easeOutCubic).whenComplete(updateScrollDown));
    }
  }
}
