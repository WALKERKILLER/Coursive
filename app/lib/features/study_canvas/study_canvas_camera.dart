import 'canvas_config.dart';
import 'canvas_ports.dart';
import 'study_viewport.dart';
import 'canvas_camera_motion.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'study_card.dart';
import 'study_document.dart';
import 'study_viewport_culling.dart';

class ViewportController extends ViewportBase with StudyViewport {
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
  void releaseOverviewReaders() {
    if (canvasScope.input.pdfPinching) return;
    visibility.endPinch();
    if (visibility.overview &&
        canvasScope.reader.pdfBodies.values.any((key) => key.currentState != null)) {
      visibility.revision.value++;
    }
  }

  @override
  ViewportTransform get transform => ViewportTransform.of(document!);
  @override
  Offset toWorld(Offset p) => transform.world(p);
  @override
  Offset toScreen(Offset p) => transform.screen(p);
  @override
  StudyTool get brushTool =>
      canvasScope.tools.brush.family == 'highlighter' ? StudyTool.highlighter : StudyTool.pen;
  @override
  bool get inking =>
      canvasScope.tools.activeTool == StudyTool.pen || canvasScope.tools.activeTool == StudyTool.highlighter;
  @override
  bool get writing =>
      inking ||
      canvasScope.tools.activeTool == StudyTool.eraser ||
      canvasScope.tools.activeTool == StudyTool.region;
  @override
  void cameraChanged() {
    motion.interrupt();
    motion.queueFrame();
  }

  void _publishCamera() {
    final d = document;
    if (!mounted || d == null) return;
    motion.syncZoom(d);
    cameraRevision.value++;
    scheduleViewportSave();
    visibility.cameraMoved(visibleWorld, d.zoom, pinching: canvasScope.input.pdfPinching);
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
        canvasScope.input.overControls(
          e.position,
          includePdf: canvasScope.tools.activeTool != StudyTool.pan,
        ) ||
        (canvasScope.tools.activeTool == StudyTool.select &&
            canvasScope.input.overReader(e.localPosition) &&
            !HardwareKeyboard.instance.isMetaPressed &&
            !HardwareKeyboard.instance.isControlPressed)) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      final d = document!;
      if (HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed) {
        motion.zoomBy(d, e.localPosition, math.exp(-e.scrollDelta.dy * .002));
      } else {
        motion.interrupt();
        motion.position(d, d.camera - e.scrollDelta);
      }
    });
  }

  @override
  void zoomBy(double factor) => motion.zoomBy(document!, size.center(Offset.zero), factor);

  @override
  void centerCard(StudyCard card) {
    final bounds = card.visualBounds;
    final area = canvasScope.evidence.openArea();
    if (bounds.isEmpty || area.isEmpty) return;
    final zoom = math.min(area.width / bounds.width, area.height / bounds.height).clamp(.05, 1.25).toDouble();
    flyTo(area.center - bounds.center * zoom, zoom);
  }

  @override
  void fit({bool animate = true}) {
    final d = document!;
    final cards = d.cards.where((a) => a.onCanvas && d.visible(a.layer));
    var r = cards.isEmpty ? const Rect.fromLTWH(0, 0, 880, 550) : cards.first.rect;
    for (final c in cards) {
      r = r.expandToInclude(c.rect);
    }
    fitBounds(r, animate: animate);
  }

  @override
  void fitBounds(Rect r, {bool animate = true}) {
    final d = document!;
    final zoom = math
        .min((size.width - 100) / r.width, (size.height - 100) / r.height)
        .clamp(.05, 1.5)
        .toDouble();
    final camera = size.center(Offset.zero) - r.center * zoom;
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
}
