part of 'study_canvas.dart';

extension _StudyCanvasNavigation on StudyCanvasState {
  Offset _world(Offset p) => (p - document!.camera) / document!.zoom;

  Map<String,dynamic> _viewportData(StudyDocument d) => {
    'camera': {'x': d.camera.dx, 'y':d.camera.dy, 'z':d.zoom},
    'collapsed_ids': [for(final c in d.cards) if(c.collapsed) c.id],
    'dock_state': {'small':_chromeLayout.dockSmall, 'pen':_chromeLayout.penPlacement.json()},
  };

  void _applyViewport(StudyDocument d, Map view) {
    final camera = view['camera'] as Map?;
    if (camera != null) {
      d.camera = Offset((camera['x'] as num).toDouble(), (camera['y'] as num).toDouble());
      d.zoom = (camera['z'] as num).toDouble();
    }
    final collapsed = (view['collapsed_ids'] as List?)?.toSet();
    for (final c in d.cards) {
      final folded = collapsed?.contains(c.id) ?? c.collapsed;
      if (c.pdfColumn.isEmpty && (c.collapsed != folded || (c.passageLinked && folded))) {
        _setCardCollapsed(c, folded);
      }
    }
    final dock = view['dock_state'] as Map?;
    if(dock != null && dock.isNotEmpty){
      _chromeLayout.hasLocalDock = true;
      _chromeLayout.dockSmall = dock['small'] == true;
      _chromeLayout.penPlacement = StudyDockPlacement.parse(dock['pen'], _chromeLayout.penPlacement);
    }
  }

  Future<bool> _flushViewport() async {
    final d = document;
    if (d == null) {
      _deviceView.cancelTimer();
      return true;
    }
    final hadError = _deviceView.error != null;
    final saved = await _deviceView.flush(widget.host, () => _viewportData(d));
    if (mounted && !_disposed && hadError != (_deviceView.error != null)) {
      _update(() {});
    }
    return saved;
  }

  void _scheduleViewport() {
    _deviceView.schedule(() {
      if (!mounted) return;
      _update(() {});
      unawaited(_flushViewport());
    });
  }

  void _cameraChanged() {
    _scheduleViewport();
    _view.revision.value++;
    if (_view.visibility.needsLayout(_visibleWorld, document!.zoom)) {
      _update(() {});
    }
  }

  bool _selectsPdf(String id) =>
      _palette.tool == StudyTool.region ||
      (_palette.tool == StudyTool.select &&
          _selected.cardIds.contains(id) &&
          _selected.detail.objectId == null);

  bool _overControls(
    Offset global, {
    bool expandedInk = false,
    bool includePdf = true,
  }) {
    for (final key in [
      ..._chromeLayout.controls,
      _drawer.key,
      if (includePdf)
        for (final entry in _reader.pdfBodies.entries)
          if (!_selectsPdf(entry.key) &&
              (entry.value.currentState?.widget.root == null || expandedInk))
            entry.value,
    ]) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box != null &&
          box.hasSize &&
          box.size.contains(box.globalToLocal(global))) {
        return true;
      }
    }
    return false;
  }

  void _flyTo(Offset camera, double zoom) => _view.flyTo(
    document!, camera, zoom,
    reduceMotion: MediaQuery.disableAnimationsOf(context),
    isCurrent: (d) => document == d,
    changed: _cameraChanged,
  );

  void _scroll(PointerSignalEvent e) {
    if (e is! PointerScrollEvent ||
        _edges.drag != null ||
        _stroke.drawingPointer != null ||
        _overControls(e.position, includePdf: _palette.tool != StudyTool.pan) ||
        (_palette.tool == StudyTool.select &&
            _overReader(e.localPosition) &&
            !HardwareKeyboard.instance.isMetaPressed &&
            !HardwareKeyboard.instance.isControlPressed)) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      _view.fly.stop();
      final d = document!;
      if (HardwareKeyboard.instance.isMetaPressed ||
          HardwareKeyboard.instance.isControlPressed) {
        final p = _world(e.localPosition);
        d.zoom = (d.zoom * math.exp(-e.scrollDelta.dy * .002)).clamp(.05, 8);
        d.camera = e.localPosition - p * d.zoom;
      } else {
        d.camera -= e.scrollDelta;
      }
      _cameraChanged();
    });
  }

  void _zoomBy(double factor) {
    _view.fly.stop();
    final d = document!,
        center = _view.size.center(Offset.zero),
        p = _world(_view.size.center(Offset.zero));
    d.zoom = (d.zoom * factor).clamp(.05, 8);
    d.camera = center - p * d.zoom;
    _cameraChanged();
  }

  void _fit() {
    final d = document!;
    final cards = d.cards.where(
      (a) => a.onCanvas && d.visible(a.layer),
    );
    var r = cards.isEmpty
        ? const Rect.fromLTWH(0, 0, 880, 550)
        : cards.first.rect;
    for (final c in cards) {
      r = r.expandToInclude(c.rect);
    }
    _fitBounds(r);
  }

  void _fitBounds(Rect r) {
    final zoom = math
        .min(
          (_view.size.width - 100) / r.width,
          (_view.size.height - 100) / r.height,
        )
        .clamp(.05, 1.5)
        .toDouble();
    _flyTo(_view.size.center(Offset.zero) - r.center * zoom, zoom);
  }
}
