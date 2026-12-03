part of 'study_canvas.dart';

extension _StudyPointerInput on StudyCanvasState {
  void _down(PointerDownEvent e) {
    final d = document!;
    if (_edges.editing != null) _dismissConnection();
    final linkDrag = _edges.drag;
    if (linkDrag != null &&
        (linkDrag.reconnect == null ||
            e.kind != PointerDeviceKind.touch ||
            !_contacts.touchPointers.contains(linkDrag.pointer))) {
      return;
    }
    // Controls remain usable by the other hand during pen contact.
    if (_overControls(e.position, includePdf: false) ||
        _contacts.videoControlPointers.contains(e.pointer)) {
      return;
    }
    final point = _world(e.localPosition);
    final card = d.cardAt(point);
    final actions = card == null
        ? null
        : _reader.cardHeaderActions[card.id]?.currentContext?.findRenderObject()
              as RenderBox?;
    if (actions != null &&
        actions.hasSize &&
        actions.size.contains(actions.globalToLocal(e.position))) {
      return;
    }
    _trackStylusPresence(e);
    if (e.kind == PointerDeviceKind.touch &&
        (_contacts.touchBlocked || _contacts.blockedTouches.contains(e.pointer))) {
      _contacts.blockedTouches.add(e.pointer);
      return;
    }
    _contacts.cancelCardHold();
    _stroke.recordStylusSample(e);
    _view.fly.stop();
    if (_stroke.drawingPointer != null && _stroke.drawingPointer != e.pointer) return;
    final stylus =
        e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus;
    _contacts.pointers[e.pointer] = e.localPosition;
    if (e.kind == PointerDeviceKind.touch) _contacts.touchPointers.add(e.pointer);
    if (_contacts.touchPointers.length == 2 && _stroke.drawingPointer == null) {
      _edges.press = null;
      if (linkDrag != null) _clearCardLink();
      _finishTransform();
      _selected.marquee = null;
      _selected.lasso.clear();
      _selected.dragging = false;
      final touches = _contacts.touchPointers.map((id) => _contacts.pointers[id]!).toList();
      _contacts.pinchDistance = (touches.first - touches.last).distance;
      _contacts.pinchZoom = d.zoom;
      _contacts.pinchWorld = _world((touches.first + touches.last) / 2);
      _contacts.panCamera = null;
      _update(() => _contacts.pdfPinching = true);
      return;
    }
    if (_contacts.pointers.length > 1) return;
    final local = card == null
        ? Offset.zero
        : StudyCardTransform(card).toLocal(point);
    final header = card != null && local.dy < 36;
    final paper =
        card != null &&
        _inlinePDF &&
        (card.type == 'pdfdoc' || _pdfPageCard(card)) &&
        !header;
    final reading = card != null && !header && (paper || card.readerCard ||
        card.type == 'markdown' || (_palette.tool == StudyTool.select && card.readingSurface));
    final pan =
        _palette.tool == StudyTool.pan ||
        e.buttons == kMiddleMouseButton ||
        (e.kind == PointerDeviceKind.mouse &&
            HardwareKeyboard.instance.logicalKeysPressed.contains(
              LogicalKeyboardKey.space,
            ));
    if (_palette.tool == StudyTool.select &&
        !pan &&
        card == null &&
        _beginConnectionPress(e, d, point)) {
      _clearSelection();
      return;
    }
    final owner = studyContactOwner(
      kind: e.kind,
      header: header,
      paper: paper,
      reading: reading,
      inkTool: _palette.isInk || _palette.tool == StudyTool.eraser,
      lasso: _palette.tool == StudyTool.region,
      selectionHandle:
          _selected.insideGroup(point) || (_selected.cropOnly && _selected.ready &&
          _selected.bounds != null &&
          studySelectionHandleAt(_selected.bounds!, point, 16 / d.zoom) != null),
      pan: pan,
    );
    _contacts.start = _contacts.last = point;
    if (owner == StudyContactOwner.card ||
        (owner == StudyContactOwner.selection && !_composer.open &&
            card != null && card == _singleFrameCard)) {
      if (card == null || !d.editable(card.layer)) return;
      if (!_selected.cardIds.contains(card.id)) {
        _selected.cardIds
          ..clear()
          ..add(card.id);
      }
      _selected.detail.clear();
      _selected.ready = false;
      _selected.region = null;
      _selected.polygon = [];
      _selected.bounds = null;
      if (!d.canTransformCard(card)) {
        _update(() {});
        return;
      }
      _grip.draggedCard = card.id;
      _grip.session = StudyTransformSession(
        d,
        Set.of(_selected.cardIds),
        {},
        pivot: card.rect.center,
      );
      _grip.start = point;
      _persistence.cancelScheduledSave();
      _update(() {});
      return;
    }
    if (owner == StudyContactOwner.paper ||
        owner == StudyContactOwner.reading) {
      _contacts.readingContacts.add(e.pointer);
      _contacts.start = _contacts.last = null;
      return;
    }
    if (owner == StudyContactOwner.selection) {
      final selected = _selected.ready && _selected.bounds != null;
      final handle = selected && _selected.cropOnly
          ? studySelectionHandleAt(_selected.bounds!, point, 16 / d.zoom)
          : null;
      if (handle != null) {
        _selected.handle = handle;
        _selected.resizeStart = _selected.bounds;
        _selected.resizePolygon = List.of(_selected.polygon);
        _selected.dragging = true;
      } else if (_selected.insideGroup(point)) {
        _grip.session = StudyTransformSession(
          d,
          Set.of(_selected.cardIds),
          Set.of(_selected.detail.strokeIds),
          pivot: _selected.bounds!.center,
        );
        _grip.start = point;
        _selected.dragging = true;
      } else {
        _selected.ready = false;
        _selected.bounds = null;
        _selected.detail.clear();
        _selected.cardIds.clear();
        _selected.region = null;
        _selected.lasso
          ..clear()
          ..add(point);
        _selected.marquee = Rect.fromPoints(point, point);
      }
      _scene.value++;
      _update(() {});
      return;
    }
    if (owner == StudyContactOwner.ink) {
      final switchToPen = _palette.tool == StudyTool.select && stylus;
      if (switchToPen) _palette.tool = StudyTool.pen;
      final temporary =
          e.kind == PointerDeviceKind.invertedStylus ||
          (_palette.penButtons && stylus && (e.buttons & kPrimaryStylusButton) != 0);
      if (_palette.tool == StudyTool.eraser || temporary) {
        _eraser.temporary = temporary;
        _beginErase(e, point);
        return;
      }
      if (!d.editable(d.activeLayer)) {
        _toast(l10n.studyLayerUnavailable);
        return;
      }
      final used = d.inkPointCount;
      if (d.strokes.length >= 29000 || used >= 490000) {
        _toast(l10n.studyInkLimit);
        return;
      }
      _stroke.pointBudget = math.min(20000, 499900 - used);
      _stroke.drawingPointer = e.pointer;
      _eraser.pressureStart = e.localPosition;
      _stroke.resetShape();
      _stroke.gestureBrush = _palette.brush;
      _stroke.gestureWidth = _palette.penWidth;
      _stroke.gestureColor = _palette.color;
      _stroke.curve.reset();
      _stroke.points = [InkPoint(point, _pressure(e))];
      _stroke.clearPrefix();
      _stroke.anchor = card?.id ?? '';
      _watchPressure(e);
      _watchShape(e);
      _stroke.live.value++;
      if (switchToPen || !_sameInkSurface(_stroke.anchor)) _update(() {});
      return;
    }
    if (e.kind == PointerDeviceKind.mouse && card != null && !pan) {
      _selected.cardIds
        ..clear()
        ..add(card.id);
      _selected.detail.clear();
      _selected.region = null;
      _update(() {});
      return;
    }
    if (card == null && !pan) {
      _selected.cardIds.clear();
      _selected.detail.clear();
      _selected.ready = false;
      _selected.bounds = null;
    }
    _contacts.panCamera = d.camera;
    _contacts.start = e.localPosition;
    _scene.value++;
    _update(() {});
  }

  double _pressure(PointerEvent e) =>
      e.kind == PointerDeviceKind.stylus ||
          e.kind == PointerDeviceKind.invertedStylus
      ? ((e.pressure - e.pressureMin) /
                math.max(.001, e.pressureMax - e.pressureMin))
            .clamp(.05, 1)
      : .7;
  void _move(PointerMoveEvent e) {
    _trackStylusPresence(e);
    if (_stroke.drawingPointer == e.pointer) _stroke.recordStylusSample(e);
    final d = document!;
    if (!_contacts.pointers.containsKey(e.pointer)) return;
    if (_moveConnectionPress(e)) return;
    if (_contacts.cardHoldOrigin != null) {
      final pen = e.kind == PointerDeviceKind.stylus;
      if ((e.localPosition - _contacts.cardHoldOrigin!).distance > (pen ? 6 : 8)) {
        _contacts.cancelCardHold();
      } else if (!pen && _contacts.panCamera == null) {
        _contacts.pointers[e.pointer] = e.localPosition;
        return;
      }
    }
    _contacts.pointers[e.pointer] = e.localPosition;
    if (_contacts.pointers.length == 2 &&
        _contacts.pinchDistance != null &&
        _stroke.drawingPointer == null) {
      final p = _contacts.pointers.values.toList();
      d.zoom =
          (_contacts.pinchZoom! * (p[0] - p[1]).distance / math.max(1, _contacts.pinchDistance!))
              .clamp(.05, 8);
      d.camera = (p[0] + p[1]) / 2 - _contacts.pinchWorld! * d.zoom;
      _cameraChanged();
      return;
    }
    if (_contacts.pointers.length > 1) return;
    if (_contacts.readingContacts.contains(e.pointer)) return;
    final p = _world(e.localPosition);
    if (_contacts.pdfPinching) return;
    if (_contacts.panCamera != null) {
      d.camera = _contacts.panCamera! + e.localPosition - _contacts.start!;
      _cameraChanged();
      return;
    }
    if (_stroke.drawingPointer == e.pointer) {
      if (_stroke.shape != null) {
        _adjustShape(p);
        return;
      }
      _watchPressure(e);
      _watchShape(e);
      _stroke.appendSample(d, p, _pressure(e), highlighter: _palette.tool == StudyTool.highlighter);
      return;
    }
    if (_eraser.active) {
      _updateEraserCursor(e.localPosition);
      if (_palette.eraserMode == 'lasso') {
        if (_eraser.lasso.length < 1024 &&
            (_eraser.lasso.last - p).distance > 3 / d.zoom) {
          _eraser.lasso.add(p);
        }
        _cursor.value++;
      } else {
        _eraseAt(_contacts.last!, p);
      }
      _contacts.last = p;
      return;
    }
    if (_selected.dragging && _selected.bounds != null) {
      if (_selected.handle != null) {
        final to = studyResizeSelection(
          _selected.resizeStart!,
          _selected.handle!,
          p - _contacts.start!,
          24 / d.zoom,
        );
        final original = _selected.resizeStart!;
        final polygon = _selected.resizePolygon.isEmpty
            ? [to.topLeft, to.topRight, to.bottomRight, to.bottomLeft]
            : _selected.resizePolygon
                  .map(
                    (point) => Offset(
                      to.left +
                          (point.dx - original.left) *
                              to.width /
                              original.width,
                      to.top +
                          (point.dy - original.top) *
                              to.height /
                              original.height,
                    ),
                  )
                  .toList();
        // Only the crop geometry is needed while the edge follows the pointer.
        // Resolve card and ink membership once on release.
        _selected.bounds = to;
        _selected.polygon = polygon;
        _cursor.value++;
        _update(() {});
      } else {
        _grip.session?.preview(translation: p - _grip.start);
        _scene.value++;
        _update(() {});
      }
      _contacts.last = p;
      return;
    }
    if (_grip.draggedCard != null) {
      _moveHeldCard(p);
      return;
    }
    if (_selected.marquee != null) {
      _selected.marquee = _selected.lassoRectangle
          ? Rect.fromPoints(_contacts.start!, p)
          : _selected.marquee!.expandToInclude(Rect.fromPoints(p, p));
      if (!_selected.lassoRectangle && (_selected.lasso.last - p).distance > 2 / d.zoom) {
        if (_selected.lasso.length >= 2048) {
          final reduced = [for (var i = 0; i < _selected.lasso.length; i += 2) _selected.lasso[i]];
          _selected.lasso..clear()..addAll(reduced);
        }
        _selected.lasso.add(p);
      }
      _cursor.value++;
    }
  }

  void _moveHeldCard(Offset p) {
    _grip.session?.preview(translation: p - _grip.start);
    _scene.value++;
    _update(() {});
  }

  Widget _videoInput(Widget child) => VideoCardHoldScope(
    writing: _palette.usesDrawingSurface,
    onSurfaceDown: (e) => _contacts.videoSurfacePointers.add(e.pointer),
    onControlDown: (e) => _contacts.videoControlPointers.add(e.pointer),
    onSurfaceEnd: (e) {
      _contacts.videoSurfacePointers.remove(e.pointer);
      _contacts.videoControlPointers.remove(e.pointer);
    },
    child: child,
  );

  void _up(PointerEvent e) {
    _trackStylusPresence(e);
    _contacts.blockedTouches.remove(e.pointer);
    _contacts.readingContacts.remove(e.pointer);
    final d = document!;
    if (!_contacts.pointers.containsKey(e.pointer)) return;
    _endConnectionPress(e);
    if (_grip.session != null && _grip.pointer == null) {
      _finishTransform(cancel: e is PointerCancelEvent);
    }
    _contacts.cancelCardHold();
    _contacts.touchPointers.remove(e.pointer);
    if (_contacts.pdfPinching && _contacts.touchPointers.isEmpty) {
      _update(() => _contacts.pdfPinching = false);
    }
    if (_stroke.drawingPointer == e.pointer) {
      _stroke.clearPrediction();
      _stroke.lastRealStylusTime = null;
      _stroke.cancelShapeHold();
    }
    _eraser.cancelPressureHold();
    _eraser.pressureOrigin = null;
    _eraser.pressureStart = null;
    _contacts.pointers.remove(e.pointer);
    if (e is PointerCancelEvent && _stroke.drawingPointer == e.pointer) {
      _stroke.resetShape();
      _stroke.points = [];
      _stroke.clearPrefix();
      _stroke.drawingPointer = null;
      _scene.value++;
      _stroke.live.value++;
    }
    var repaintInkOnly = false;
    if (_stroke.drawingPointer == e.pointer) {
      final d = document!;
      repaintInkOnly = d.canUndo && !d.canRedo && _sameInkSurface(_stroke.anchor);
      if (_stroke.shape == null && _stroke.points.isNotEmpty && _stroke.points.length < _stroke.pointBudget) {
        final last = _stroke.points.last, tip = _world(e.localPosition);
        if ((tip - last.p).distance * d.zoom > .4) {
          _stroke.curve.append(last.p, tip, d.zoom, (p, t) {
            _stroke.points.add(InkPoint(p, last.pressure));
          }, limit: _stroke.pointBudget - _stroke.points.length);
        }
      }
      final firstNew = d.strokes.length;
      _stroke.committingPlainInk = repaintInkOnly;
      try {
        d.addStroke(
          StudyStroke(
            id: studyId(),
            layer: d.activeLayer,
            points: List.of(_stroke.points),
            color: _stroke.gestureColor,
            width: _stroke.gestureWidth,
            brush: _stroke.gestureBrush,
            tool: _palette.tool == StudyTool.highlighter ? 'highlighter' : 'pen',
            anchor: _stroke.anchor,
            page:
                d.cards
                    .where((c) => c.id == _stroke.anchor && c.type == 'pdfdoc')
                    .firstOrNull
                    ?.page ??
                0,
          ),
        );
        _commitShape(firstNew);
      } finally {
        _stroke.committingPlainInk = false;
      }
      final added = d.strokes.getRange(firstNew, d.strokes.length);
      _selected.detail.clear();
      _selected.detail.strokeIds.addAll(added.map((s) => s.id));
      var region = added
          .map((s) => s.bounds)
          .reduce((a, b) => a.expandToInclude(b))
          .inflate(16);
      _selected.polygon = [];
      _selected.region = region;
      _selected.cardIds.clear();
      final anchored = d.cards.where((c) => c.id == _stroke.anchor).firstOrNull;
      if (anchored != null) {
        _selected.cardIds.add(anchored.id);
        _selected.detail.objectId = anchored.id;
        region = region.intersect(_sourceBounds(anchored));
        _selected.detail.region = _normalizeRegion(region, _sourceBounds(anchored));
      } else {
        _selected.detail.region = region;
      }
      _stroke.points = [];
      _stroke.clearPrefix();
      _stroke.drawingPointer = null;
      _stroke.resetShape();
      _scene.value++;
      _stroke.live.value++;
    }
    if (_contacts.pointers.length == 1 && _contacts.pinchDistance != null) {
      _contacts.pinchDistance = null;
      _contacts.panCamera = d.camera;
      _contacts.start = _contacts.pointers.values.single;
    }
    if (_contacts.pointers.isEmpty) {
      if (_eraser.active && _palette.eraserMode == 'lasso' && e is! PointerCancelEvent) {
        d.eraseLasso(_eraser.lasso);
        _eraser.lasso.clear();
      }
      if (_palette.tool == StudyTool.region &&
          _selected.marquee != null &&
          e is! PointerCancelEvent) {
        _finishSelection(_world(e.localPosition));
      }
      if (_selected.handle != null) {
        final cancelled = e is PointerCancelEvent;
        _setRegionSelection(
          cancelled ? _selected.resizeStart! : _selected.bounds!,
          cancelled ? _selected.resizePolygon : _selected.polygon,
          keepCrop: true,
        );
      }
      // The composer's screenshot follows the resized region.
      if (_selected.handle != null && _composer.open && _composer.allowImages) {
        unawaited(_previewQuickVision());
      }
      _selected.handle = null;
      _selected.resizeStart = null;
      _selected.resizePolygon = [];
      _selected.dragging = false;
      _eraser.temporary = false;
      _eraser.cursor = null;
      _cursor.value++;
      _selected.lasso.clear();
      _eraser.lasso.clear();
      _contacts.panCamera = null;
      _contacts.start = _contacts.last = null;
      _selected.marquee = null;
      _grip.draggedCard = null;
      _eraser.active = false;
      _contacts.pinchDistance = null;
      _scene.value++;
      if (!repaintInkOnly) _update(() {});
    }
  }
}
