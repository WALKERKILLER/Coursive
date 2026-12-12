part of 'study_canvas.dart';

extension _CanvasCamera on StudyCanvasState {
  Offset _world(Offset p) => (p - document!.camera) / document!.zoom;
  StudyTool get _brushTool =>
      _brush.family == 'highlighter' ? StudyTool.highlighter : StudyTool.pen;
  bool get _ink => _tool == StudyTool.pen || _tool == StudyTool.highlighter;
  bool get _writing =>
      _ink || _tool == StudyTool.eraser || _tool == StudyTool.region;
  void _cameraChanged() {
    _motion.interrupt();
    _motion.queueFrame();
  }

  void _publishCamera() {
    final d = document;
    if (!mounted || d == null) return;
    _camera.value++;
    _scheduleViewportSave();
    final stage = _motion.stage, view = _visibleWorld;
    if (_visibility.needsLayout(view, d.zoom) ||
        stage == null ||
        !stage.contains(view.topLeft) ||
        !stage.contains(view.bottomRight)) {
      _worldLayout.value++;
    }
    _cullTimer?.cancel();
    if (_motion.stageZoom != d.zoom || _visibility.overview) {
      _cullTimer = Timer(const Duration(milliseconds: 300), () {
        if (mounted && identical(document, d)) _worldLayout.value++;
      });
    }
  }

  void _flyTo(Offset camera, double zoom) {
    final d = document!;
    _motion.flyTo(
      d,
      camera,
      zoom,
      reduceMotion: MediaQuery.disableAnimationsOf(context),
      isCurrent: () => identical(document, d),
    );
  }

  void _scroll(PointerSignalEvent e) {
    if (e is! PointerScrollEvent ||
        _cardLinkDrag != null ||
        _drawingPointer != null ||
        _overControls(e.position, includePdf: _tool != StudyTool.pan) ||
        (_tool == StudyTool.select &&
            _overReader(e.localPosition) &&
            !HardwareKeyboard.instance.isMetaPressed &&
            !HardwareKeyboard.instance.isControlPressed)) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      final d = document!;
      if (HardwareKeyboard.instance.isMetaPressed ||
          HardwareKeyboard.instance.isControlPressed) {
        _motion.zoomBy(d, e.localPosition, math.exp(-e.scrollDelta.dy * .002));
      } else {
        _motion.interrupt();
        _motion.position(d, d.camera - e.scrollDelta);
      }
    });
  }

  void _zoomBy(double factor) =>
      _motion.zoomBy(document!, _viewport.center(Offset.zero), factor);

  void _centerCard(StudyCard card) {
    final bounds = card.visualBounds;
    final area = _openArea();
    if (bounds.isEmpty || area.isEmpty) return;
    final zoom = math
        .min(area.width / bounds.width, area.height / bounds.height)
        .clamp(.05, 1.25)
        .toDouble();
    _flyTo(area.center - bounds.center * zoom, zoom);
  }

  void _fit({bool animate = true}) {
    final d = document!;
    final cards = d.cards.where((a) => a.onCanvas && d.visible(a.layer));
    var r = cards.isEmpty
        ? const Rect.fromLTWH(0, 0, 880, 550)
        : cards.first.rect;
    for (final c in cards) {
      r = r.expandToInclude(c.rect);
    }
    _fitBounds(r, animate: animate);
  }

  void _fitBounds(Rect r, {bool animate = true}) {
    final d = document!;
    final zoom = math
        .min(
          (_viewport.width - 100) / r.width,
          (_viewport.height - 100) / r.height,
        )
        .clamp(.05, 1.5)
        .toDouble();
    final camera = _viewport.center(Offset.zero) - r.center * zoom;
    if (animate) {
      _flyTo(camera, zoom);
    } else {
      d.camera = camera;
      d.zoom = zoom;
      _cameraChanged();
    }
  }

  Rect get _visibleWorld => Rect.fromLTWH(
    -document!.camera.dx / document!.zoom,
    -document!.camera.dy / document!.zoom,
    _viewport.width / document!.zoom,
    _viewport.height / document!.zoom,
  );
}
