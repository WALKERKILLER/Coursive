import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../camera/canvas_camera_motion.dart';
import '../ink/study_viewport_culling.dart';
import '../model/study_card.dart';
import '../model/study_document.dart';
import 'canvas_config.dart';
import 'canvas_ports.dart';

class ViewportController extends ViewportBase {
  ViewportController(super.canvasScope);
  @override
  late final motion = CameraController(canvasScope.mount, _publishCamera);
  @override
  Size get size => motion.viewport;
  @override
  ValueNotifier<int> get cameraRevision => motion.revision;
  @override
  AnimationController get fly => motion.fly;
  @override
  final visibility = StudyViewportCulling();
  @override
  Timer? viewportTimer;
  @override
  ViewportTransform get transform => ViewportTransform.of(document!);
  @override
  Offset toWorld(Offset p) => transform.world(p);
  @override
  Offset toScreen(Offset p) => transform.screen(p);
  @override
  StudyTool get brushTool => canvasScope.tools.brush.family == 'highlighter' ? StudyTool.highlighter : StudyTool.pen;
  @override
  bool get inking =>
      canvasScope.tools.activeTool == StudyTool.pen || canvasScope.tools.activeTool == StudyTool.highlighter;
  @override
  bool get writing =>
      inking || canvasScope.tools.activeTool == StudyTool.eraser || canvasScope.tools.activeTool == StudyTool.region;
  @override
  void cameraChanged() {
    motion.interrupt();
    motion.queueFrame();
  }

  void _publishCamera() {
    final d = document;
    if (!mounted || d == null) return;
    motion.syncZoom(d);
    canvasScope.scene.cameraMoved();
    cameraRevision.value++;
    scheduleViewportSave();
    visibility.cameraMoved(visibleWorld, d.zoom);
  }

  @override
  void flyTo(Offset camera, double zoom) {
    final d = document!;
    motion.flyTo(
      d,
      camera,
      zoom,
      reduceMotion: MediaQuery.disableAnimationsOf(context),
      isCurrent: () => identical(document, d),
    );
  }

  @override
  void scroll(PointerSignalEvent e) {
    if (e is! PointerScrollEvent ||
        canvasScope.edits.links.press != null ||
        canvasScope.input.contacts.active ||
        canvasScope.input.overControls(e.position, includePdf: canvasScope.tools.activeTool != StudyTool.pan) ||
        (canvasScope.tools.activeTool == StudyTool.select &&
            canvasScope.input.overReader(e.localPosition) &&
            !HardwareKeyboard.instance.isMetaPressed &&
            !HardwareKeyboard.instance.isControlPressed)) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      final d = document!;
      motion.wheel(
        d,
        e.localPosition,
        e.scrollDelta,
        windows: defaultTargetPlatform == TargetPlatform.windows && e.kind == PointerDeviceKind.mouse,
        zooming: HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed,
        reduceMotion: MediaQuery.disableAnimationsOf(context),
        isCurrent: () => identical(d, document),
      );
    });
  }

  @override
  void zoomBy(double factor) {
    final area = canvasScope.evidence.openArea(mayDismiss: false);
    motion.zoomBy(document!, area.isEmpty ? size.center(Offset.zero) : area.center, factor);
  }

  @override
  void centerCard(StudyCard card) {
    final target = centeredCardView(card.visualBounds, canvasScope.evidence.openArea());
    if (target != null) flyTo(target.$1, target.$2);
  }

  @override
  void fit({bool animate = true}) {
    final d = document!;
    Rect? extent;
    void include(Rect r) {
      if (r.isFinite) extent = extent?.expandToInclude(r) ?? r;
    }

    for (final c in d.cards) {
      if (c.onCanvas && d.visible(c.layer)) include(c.visualBounds);
    }
    for (final s in d.strokes) {
      if (d.strokeVisible(s)) include(s.bounds);
    }
    for (final item in d.pluginObjects) {
      include(item.rect);
    }
    fitBounds(extent ?? const Rect.fromLTWH(0, 0, 880, 550), animate: animate);
  }

  @override
  void fitBounds(Rect r, {bool animate = true}) {
    final d = document!;
    final available = canvasScope.evidence.openArea(mayDismiss: false);
    if (!r.isFinite || available.isEmpty) return;
    final area = available.shortestSide > 80 ? available.deflate(24) : available;
    final zoom = math
        .min(area.width / math.max(1, r.width), area.height / math.max(1, r.height))
        .clamp(.05, 1.5)
        .toDouble();
    final camera = area.center - r.center * zoom;
    if (animate) {
      flyTo(camera, zoom);
    } else {
      d.camera = camera;
      d.zoom = zoom;
      cameraChanged();
    }
  }

  @override
  Rect get visibleWorld => transform.visible(size);

  String get _viewportKey => 'study.viewport.v1:${canvasScope.edits.canvasId}';

  @override
  Future<(Offset, double)?> savedViewport() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_viewportKey);
      if (raw == null) return null;
      final v = jsonDecode(raw);
      if (v case {'x': num x, 'y': num y, 'z': num z} when x.isFinite && y.isFinite && z >= .05 && z <= 8) {
        return (Offset(x.toDouble(), y.toDouble()), z.toDouble());
      }
    } catch (_) {
      // A damaged preference only loses the remembered view.
    }
    return null;
  }

  @override
  void scheduleViewportSave() {
    viewportTimer?.cancel();
    viewportTimer = Timer(const Duration(milliseconds: 800), () {
      saveViewport();
      if (mounted) canvasScope.mount.viewChanged();
      if (mounted && canvasScope.repository.externalAttached) {
        unawaited(canvasScope.repository.touchExternalDesk());
      }
    });
  }

  @override
  void saveViewport() {
    viewportTimer?.cancel();
    final d = document;
    if (d == null) return;
    // A soft keyboard's temporary lift is not part of the view.
    final camera = d.camera + Offset(0, d.keyboardLift);
    final value = jsonEncode({'x': camera.dx, 'y': camera.dy, 'z': d.zoom});
    final key = _viewportKey;
    unawaited(SharedPreferences.getInstance().then((p) => p.setString(key, value)));
  }
}
