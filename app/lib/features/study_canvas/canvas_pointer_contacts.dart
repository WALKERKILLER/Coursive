import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../../core/stylus_contact.dart';

enum CanvasGesture {
  idle,
  speculativeTouch,
  cameraPan,
  cameraPinch,
  objectDragging,
  objectTransform,
  marqueeSelecting,
  connectionDragging,
  contentReading,
  textEditing,
  inkDrawing,
  inkErasing,
}

enum ContactDecision { route, blocked, pinch }

/// Owns the camera contact sequence and its right to displace a nested reader.
/// Roles are exclusive. A provisional finger may move its target immediately,
/// but a pen can still roll it back. Suppressed contacts never rejoin a stroke.
class CanvasGestureArbiter implements GestureArenaMember {
  CanvasGestureArbiter({required this.editing});
  final bool Function() editing;
  final controlPointers = <int>{};
  final videoSurfacePointers = <int>{};
  final pointers = <int, Offset>{};
  final touchPointers = <int>{};
  final pinching = ValueNotifier(false);
  final holdCue = ValueNotifier<Offset?>(null);
  final panning = ValueNotifier(false);
  final _arenas = <int, GestureArenaEntry>{};

  CanvasGesture _role = CanvasGesture.idle;
  CanvasGesture get role => _role == CanvasGesture.idle && editing()
      ? CanvasGesture.textEditing
      : _role;
  CanvasGesture get state =>
      _speculation != null ? CanvasGesture.speculativeTouch : role;
  int? _pen, _waiting;
  int? get drawingPointer =>
      role == CanvasGesture.inkDrawing ? pointers.keys.firstOrNull : null;
  Timer? _speculation, _guard, _hold;
  Offset? _holdOrigin;
  bool get holding => _hold != null;
  bool get active => pointers.isNotEmpty || trackpad != null;
  Offset? start, last;
  Offset? panCamera;
  double? pinchZoom;
  Offset? pinchWorld;
  double? _distance;
  (Offset, double)? initialView;
  VoidCallback? restoreSelection;
  (ScrollableState, double)? _scroll;

  static bool _large(PointerDownEvent e) =>
      e.radiusMajor >= 44 && (e.radiusMinor >= 16 || e.size >= .45) ||
      e.radiusMajor >= 65 ||
      e.size >= .8 && e.radiusMinor >= 20;

  Offset? _hover;
  void hover(PointerHoverEvent e) {
    if (!isPen(e) || _pen != null) return;
    _hover = e.localPosition;
    _protect();
  }

  /// Explicit tool selection ends post-pen cooldown for new contacts only.
  void toolSelected() {
    if (_hover != null || active) return;
    _guard?.cancel();
    _guard = null;
  }

  void _protect() {
    _guard?.cancel();
    _guard = Timer(const Duration(milliseconds: 140), () {
      _guard = null;
      _hover = null;
      // A fresh finger resting still through cooldown can now navigate.
      if (_waiting != null) {
        _waiting = null;
        claim(CanvasGesture.cameraPan);
      }
    });
  }

  void claimInk(PointerEvent e, CanvasGesture role) {
    // An explicit mouse brush competes with selectable text just like a pen.
    // Fingers still belong to the reader when the brush is selected.
    GestureBinding.instance.gestureArena
        .add(e.pointer, this)
        .resolve(GestureDisposition.accepted);
    claim(role);
  }

  void _capture(int pointer) {
    _arenas.remove(pointer)?.resolve(GestureDisposition.accepted);
  }

  @override
  void acceptGesture(int pointer) => _arenas.remove(pointer);
  @override
  void rejectGesture(int pointer) => _arenas.remove(pointer);

  ContactDecision begin(PointerDownEvent e, Offset camera, double zoom) {
    final finger = e.kind == PointerDeviceKind.touch;
    final id = e.pointer;
    if (finger) {
      _arenas[id] = GestureBinding.instance.gestureArena.add(id, this);
    }
    if (_pen != null ||
        (finger && _large(e)) ||
        (pointers.isNotEmpty && (!finger || touchPointers.length != 1))) {
      _capture(id);
      return ContactDecision.blocked;
    }
    if (isPen(e)) {
      _pen = id;
      _hover = null;
      _guard?.cancel();
      _guard = null;
    }
    initialView ??= (camera, zoom);
    pointers[id] = e.localPosition;
    if (!finger) return ContactDecision.route;
    touchPointers.add(id);
    if (touchPointers.length == 2) {
      _capture(id);
      _capture(touchPointers.first);
      _waiting = null;
      _guard?.cancel();
      _guard = null;
      cancelCardHold();
      _stopReader(rollback: false);
      _promote(camera, zoom);
      return ContactDecision.pinch;
    }
    // Hover protects a hand-sized area around the nib. A distant finger can
    // still work independently. Pen-up protection applies to the whole paper.
    if (_guard != null &&
        (_hover == null || (_hover! - e.localPosition).distance <= 360)) {
      _capture(id);
      _waiting = id;
      start = e.localPosition;
      panCamera = camera;
      claim(CanvasGesture.speculativeTouch);
      return ContactDecision.blocked;
    }
    _speculation = Timer(
      const Duration(milliseconds: 110),
      () => _speculation = null,
    );
    return ContactDecision.route;
  }

  (Offset, double)? trackpad;
  void beginTrackpad(
    PointerPanZoomStartEvent e,
    Offset camera,
    double zoom, {
    required bool reading,
  }) {
    initialView = (camera, zoom);
    trackpad = ((e.localPosition - camera) / zoom, zoom);
    claim(reading ? CanvasGesture.contentReading : CanvasGesture.cameraPan);
  }

  void _promote(Offset camera, double zoom) {
    _speculation?.cancel();
    _speculation = null;
    final a = pointers.values.first, b = pointers.values.last;
    _distance = (a - b).distance;
    pinchZoom = zoom;
    pinchWorld = ((a + b) / 2 - camera) / zoom;
    panCamera = null;
    claim(CanvasGesture.cameraPinch);
  }

  void claim(CanvasGesture role) {
    _role = role;
    if (role != CanvasGesture.cameraPan) panning.value = false;
    pinching.value = role == CanvasGesture.cameraPinch;
  }

  void watchHold(Offset at, Duration delay, VoidCallback action) {
    _holdOrigin = holdCue.value = at;
    _hold = Timer(delay, () {
      cancelCardHold();
      _capture(touchPointers.single);
      _stopReader(rollback: false);
      action();
    });
  }

  void cancelCardHold() {
    _hold?.cancel();
    _hold = null;
    _holdOrigin = holdCue.value = null;
  }

  bool move(PointerMoveEvent e) {
    if (!pointers.containsKey(e.pointer)) return false;
    pointers[e.pointer] = e.localPosition;
    if (_waiting != null) {
      // A blocked palm must not turn into a pan when cooldown expires.
      if ((e.localPosition - start!).distance > kTouchSlop) _waiting = null;
      return false;
    }
    if (_role == CanvasGesture.speculativeTouch) return false;
    if (_holdOrigin != null) {
      if ((e.localPosition - _holdOrigin!).distance <= 8) return false;
      cancelCardHold();
    }
    panning.value = role == CanvasGesture.cameraPan;
    return true;
  }

  (Offset, Offset, double) get pinch {
    final a = pointers.values.first, b = pointers.values.last;
    final distance = (a - b).distance;
    if (_distance! < 1) _distance = distance < 1 ? 1 : distance;
    return (pinchWorld!, (a + b) / 2, pinchZoom! * distance / _distance!);
  }

  bool observeScroll(ScrollStartNotification event) {
    final context = event.context;
    if (role == CanvasGesture.contentReading &&
        context != null &&
        _scroll == null) {
      final scrollable = Scrollable.maybeOf(context);
      if (scrollable != null) _scroll = (scrollable, event.metrics.pixels);
    }
    return false;
  }

  void _stopReader({required bool rollback}) {
    final view = _scroll;
    _scroll = null;
    if (view == null || !view.$1.mounted) return;
    final pos = view.$1.position;
    // Ends an already accepted ScrollDragController, including its ballistic.
    pos.jumpTo(rollback ? view.$2 : pos.pixels);
  }

  /// Returns true when the remaining finger has inherited the camera.
  bool lift(PointerEvent e, Offset camera) {
    if (_pen == e.pointer) {
      _pen = null;
      _protect();
    }
    _arenas.remove(e.pointer)?.resolve(GestureDisposition.rejected);
    pointers.remove(e.pointer);
    touchPointers.remove(e.pointer);
    cancelCardHold();
    if (_role != CanvasGesture.cameraPinch || touchPointers.length != 1) {
      return false;
    }
    start = pointers.values.single;
    panCamera = camera;
    pinchZoom = null;
    pinchWorld = null;
    claim(CanvasGesture.cameraPan);
    return true;
  }

  void reset({bool rollback = false}) {
    if (pointers.isNotEmpty) _stopReader(rollback: rollback);
    if (rollback) restoreSelection?.call();
    for (final pointer in _arenas.keys.toList()) {
      _capture(pointer);
    }
    _scroll = null;
    restoreSelection = null;
    trackpad = null;
    initialView = null;
    if (_pen != null) _protect();
    _pen = _waiting = null;
    _speculation?.cancel();
    _speculation = null;
    cancelCardHold();
    pointers.clear();
    touchPointers.clear();
    panCamera = start = last = pinchWorld = null;
    pinchZoom = _distance = null;
    claim(CanvasGesture.idle);
  }

  void dispose() {
    reset();
    _guard?.cancel();
    holdCue.dispose();
    pinching.dispose();
    panning.dispose();
  }
}
