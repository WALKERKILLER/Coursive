part of 'study_canvas.dart';

extension _CanvasInput on StudyCanvasState {
  bool _overReader(Offset local) {
    final point = _world(local);
    final card = document!.cards
        .where((c) => document!.visible(c.layer) && c.containsWorld(point))
        .lastOrNull;
    return card != null &&
        !card.collapsed &&
        card.readingSurface &&
        StudyCardTransform(card).toLocal(point).dy >= 36;
  }

  bool _onPdf(Offset global) => _pdfBodies.values.any((key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    return box != null &&
        box.hasSize &&
        box.size.contains(box.globalToLocal(global));
  });
  void _clearPaperCursor() {
    if (_eraserCursor != null) {
      _eraserCursor = null;
      _cursor.value++;
    }
  }

  // Repainting the ink is sufficient between consecutive strokes on the same
  // surface. A selection, sidebar, history change or tool switch needs chrome.
  bool _sameInkSurface(String anchor) =>
      !_selectionReady &&
      !_wholeCardSelected &&
      _shelfTab == null &&
      (anchor.isEmpty
          ? _selection.isEmpty
          : _selection.length == 1 &&
                _selection.contains(anchor) &&
                _detail.objectId == anchor);

  bool _selectsPdf(String id) =>
      _tool == StudyTool.region ||
      (_tool == StudyTool.select &&
          _selection.contains(id) &&
          _detail.objectId == null);

  bool _overControls(
    Offset global, {
    bool expandedInk = false,
    bool includePdf = true,
  }) {
    for (final key in [
      _dockKey,
      _zoomKey,
      _draftBarKey,
      _selectionMenuKey,
      _cardActionsKey,
      _overviewActionsKey,
      _moduleKey,
      _toolbarKey,
      _topBarKey,
      _shelfKey,
      if (includePdf)
        for (final entry in _pdfBodies.entries)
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

  void _down(PointerDownEvent e) {
    final d = document!;
    if (_editingConnectionId != null) _dismissConnection();
    final linkDrag = _cardLinkDrag;
    if (linkDrag != null &&
        (linkDrag.reconnect == null ||
            e.kind != PointerDeviceKind.touch ||
            !_contacts.touchPointers.contains(linkDrag.pointer))) {
      return;
    }
    // Controls remain usable by the other hand during pen contact.
    if (_overControls(e.position, includePdf: false) ||
        _contacts.controlPointers.contains(e.pointer)) {
      return;
    }
    final point = _world(e.localPosition);
    final card = d.cards
        .where(
          (c) => c.onCanvas && d.visible(c.layer) && c.containsWorld(point),
        )
        .lastOrNull;
    _drawerBlankTap =
        card == null &&
            _drawerKey.currentState?.dismissible == true &&
            _contacts.pointers.isEmpty &&
            e.kind != PointerDeviceKind.stylus &&
            !d.strokes.any(
              (stroke) => stroke.bounds.inflate(3 / d.zoom).contains(point),
            )
        ? (e.pointer, e.position)
        : null;
    if (_textCard?.containsWorld(point) == true) return;
    final actions = card == null
        ? null
        : _cardHeaderActions[card.id]?.currentContext?.findRenderObject()
              as RenderBox?;
    if (actions != null &&
        actions.hasSize &&
        actions.size.contains(actions.globalToLocal(e.position))) {
      return;
    }
    _trackStylusPresence(e);
    if (e.kind == PointerDeviceKind.touch &&
        (_touchBlocked || _contacts.blockedTouches.contains(e.pointer))) {
      _contacts.blockedTouches.add(e.pointer);
      return;
    }
    _contacts.cancelCardHold();
    _realStylus(e);
    _motion.interrupt();
    if (_drawingPointer != null && _drawingPointer != e.pointer) return;
    final stylus =
        e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus;
    _contacts.pointers[e.pointer] = e.localPosition;
    if (e.kind == PointerDeviceKind.touch) {
      _contacts.touchPointers.add(e.pointer);
    }
    if (_contacts.touchPointers.length == 2 && _drawingPointer == null) {
      _connectionPress = null;
      if (linkDrag != null) _clearCardLink();
      final selecting = _selectionDragging || _marquee != null;
      _finishTransform();
      _marquee = null;
      _lasso.clear();
      _selectionDragging = false;
      final touches = _contacts.touchPointers
          .map((id) => _contacts.pointers[id]!)
          .toList();
      _contacts.pinchDistance = (touches.first - touches.last).distance;
      _contacts.pinchZoom = d.zoom;
      _contacts.pinchWorld = _world((touches.first + touches.last) / 2);
      _contacts.panCamera = null;
      _pinching.value = true;
      if (selecting) _update(() {});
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
    final reading =
        card != null &&
        !header &&
        (paper ||
            card.readerCard ||
            card.type == 'text' ||
            (_tool == StudyTool.select && card.readingSurface));
    final pan =
        _tool == StudyTool.pan ||
        e.buttons == kMiddleMouseButton ||
        (e.kind == PointerDeviceKind.mouse &&
            HardwareKeyboard.instance.logicalKeysPressed.contains(
              LogicalKeyboardKey.space,
            ));
    if (_tool == StudyTool.select &&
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
      inkTool: _ink || _tool == StudyTool.eraser,
      lasso: _tool == StudyTool.region,
      selectionHandle:
          _insideGroup(point) ||
          (_cropOnly &&
              _selectionReady &&
              _selectionBounds != null &&
              studySelectionHandleAt(_selectionBounds!, point, 16 / d.zoom) !=
                  null),
      pan: pan,
    );
    _contacts.start = _contacts.last = point;
    if (owner == StudyContactOwner.card ||
        (owner == StudyContactOwner.selection &&
            card != null &&
            card == _singleFrameCard)) {
      if (card == null || !d.editable(card.layer)) return;
      if (!_selection.contains(card.id)) {
        _selection
          ..clear()
          ..add(card.id);
      }
      _detail.clear();
      _selectionReady = false;
      _regionSelection = null;
      _selectionPolygon = [];
      _selectionBounds = null;
      if (!d.canTransformCard(card)) {
        _update(() {});
        return;
      }
      _dragCard = card.id;
      _transform.transformSession = StudyTransformSession(
        d,
        Set.of(_selection),
        {},
        pivot: card.rect.center,
      );
      _transform.transformStart = point;
      _storage.cancelSave();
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
      final selected = _selectionReady && _selectionBounds != null;
      final handle = selected && _cropOnly
          ? studySelectionHandleAt(_selectionBounds!, point, 16 / d.zoom)
          : null;
      if (handle != null) {
        _transform.selectionHandle = handle;
        _transform.selectionResizeStart = _selectionBounds;
        _transform.selectionResizePolygon = List.of(_selectionPolygon);
        _selectionDragging = true;
      } else if (_insideGroup(point)) {
        _transform.transformSession = StudyTransformSession(
          d,
          Set.of(_selection),
          Set.of(_detail.strokeIds),
          pivot: _selectionBounds!.center,
        );
        _transform.transformStart = point;
        _selectionDragging = true;
      } else {
        _selectionReady = false;
        _selectionBounds = null;
        _detail.clear();
        _selection.clear();
        _regionSelection = null;
        _lasso
          ..clear()
          ..add(point);
        _marquee = Rect.fromPoints(point, point);
      }
      _scene.value++;
      _update(() {});
      return;
    }
    if (owner == StudyContactOwner.ink) {
      final switchToPen = _tool == StudyTool.select && stylus;
      if (switchToPen) _tool = _brushTool;
      final temporary =
          e.kind == PointerDeviceKind.invertedStylus ||
          (_penButtons && stylus && (e.buttons & kPrimaryStylusButton) != 0);
      if (_tool == StudyTool.eraser || temporary) {
        _temporaryEraser = temporary;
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
      final remaining = 499900 - used;
      _inkGesture.pointBudget = _tool == StudyTool.highlighter
          ? remaining
          : math.min(remaining * 64 ~/ 65, (29999 - d.strokes.length) * 64);
      _drawingPointer = e.pointer;
      _pressureStart = e.localPosition;
      _resetShape();
      _gestureBrush = _brush;
      _gestureWidth = _penWidth;
      _gestureColor = _color;
      _inkGesture.inkCurve.reset();
      _inkGesture.points = [InkPoint(point, _pressure(e))];
      _inkGesture.clearPrefix();
      _anchor = card?.id ?? '';
      _watchPressure(e);
      _watchShape(e);
      _live.value++;
      if (switchToPen || !_sameInkSurface(_anchor)) _update(() {});
      return;
    }
    if (e.kind == PointerDeviceKind.mouse && card != null && !pan) {
      _selection
        ..clear()
        ..add(card.id);
      _detail.clear();
      _regionSelection = null;
      _update(() {});
      return;
    }
    if (card == null && !pan) {
      final hadSelection =
          _selection.isNotEmpty ||
          _selectionReady ||
          _selectionBounds != null ||
          _detail.objectId != null ||
          _detail.region != null ||
          _detail.strokeIds.isNotEmpty;
      _selection.clear();
      _detail.clear();
      _selectionReady = false;
      _selectionBounds = null;
      if (hadSelection) {
        _scene.value++;
        _update(() {});
      }
    }
    _motion.beginPan(e, defaultTargetPlatform);
    _contacts.panCamera = d.camera;
    _contacts.start = e.localPosition;
  }

  double _pressure(PointerEvent event) {
    if (event.kind != PointerDeviceKind.stylus &&
        event.kind != PointerDeviceKind.invertedStylus) return .7;
    final pressure = ((event.pressure - event.pressureMin) /
        math.max(.001, event.pressureMax - event.pressureMin)).clamp(.05, 1.0);
    if (MobilePlatform.embedded && _brush.family == 'pencil' && event.tilt.isFinite) {
      // A tilted pencil lays down a broader mark. Persist the effective sample
      // in the shared ink format so other clients replay the same stroke.
      return pressure + (1 - pressure) * .5 * math.sin(event.tilt.abs().clamp(0, math.pi / 2));
    }
    return pressure;
  }

  void _move(PointerMoveEvent e) {
    _trackStylusPresence(e);
    if (_drawingPointer == e.pointer) _realStylus(e);
    final d = document!;
    if (!_contacts.pointers.containsKey(e.pointer)) return;
    if (_moveConnectionPress(e)) return;
    if (_contacts.cardHoldOrigin != null) {
      final pen = e.kind == PointerDeviceKind.stylus;
      if ((e.localPosition - _contacts.cardHoldOrigin!).distance >
          (pen ? 6 : 8)) {
        _contacts.cancelCardHold();
      } else if (!pen && _contacts.panCamera == null) {
        _contacts.pointers[e.pointer] = e.localPosition;
        return;
      }
    }
    _contacts.pointers[e.pointer] = e.localPosition;
    if (!_gesturing.value) _gesturing.value = true;
    if (_contacts.pointers.length == 2 &&
        _contacts.pinchDistance != null &&
        _drawingPointer == null) {
      final p = _contacts.pointers.values.toList();
      _motion.anchor(
        d, _contacts.pinchWorld!, (p[0] + p[1]) / 2,
        _contacts.pinchZoom! * (p[0] - p[1]).distance /
            math.max(1, _contacts.pinchDistance!),
      );
      return;
    }
    if (_contacts.pointers.length > 1) return;
    if (_contacts.readingContacts.contains(e.pointer)) return;
    final p = _world(e.localPosition);
    if (_pdfPinching) return;
    if (_contacts.panCamera != null) {
      _motion.sample(e);
      _motion.position(d, _contacts.panCamera! + e.localPosition - _contacts.start!);
      return;
    }
    if (_drawingPointer == e.pointer) {
      if (_shape != null) {
        _adjustShape(p);
        return;
      }
      _watchPressure(e);
      _watchShape(e);
      final previous = _inkGesture.points.last,
          delta = (p - previous.p) * (1 - _gestureBrush.smoothing * .7);
      if (delta.distance < .4 / d.zoom ||
          _inkGesture.points.length >= _inkGesture.pointBudget) {
        return;
      }
      final pressure = _pressure(e);
      _inkGesture.inkCurve.append(
        previous.p,
        previous.p + delta,
        d.zoom,
        (position, t) {
          _inkGesture.points.add(
            InkPoint(
              position,
              previous.pressure + (pressure - previous.pressure) * t,
            ),
          );
        },
        limit: _inkGesture.pointBudget - _inkGesture.points.length,
        maxStep: _gestureBrush.family == 'highlighter' ? double.infinity : 4,
      );
      // Painting translucent chunks separately leaves dark bands at their joins.
      while (_gestureBrush.family != 'highlighter' &&
          _inkGesture.points.length - _inkGesture.prefixEnd > 65) {
        _inkGesture.prefix.add(
          StudyStroke(
            id: studyId(),
            layer: d.activeLayer,
            points: _inkGesture.points.sublist(
              _inkGesture.prefixEnd,
              _inkGesture.prefixEnd + 65,
            ),
            color: _gestureColor,
            width: _gestureWidth,
            brush: _gestureBrush,
            tool: _tool == StudyTool.highlighter ? 'highlighter' : 'pen',
            anchor: _anchor,
            page:
                d.cards
                    .where((c) => c.id == _anchor && c.type == 'pdfdoc')
                    .firstOrNull
                    ?.page ??
                0,
          ),
        );
        _inkGesture.prefixEnd += 64;
        _inkGesture.prefixRevision.value++;
      }
      _live.value++;
      return;
    }
    if (_erasing) {
      _updateEraserCursor(e.localPosition);
      if (_eraserMode == 'lasso') {
        if (_eraserLasso.length < 1024 &&
            (_eraserLasso.last - p).distance > 3 / d.zoom) {
          _eraserLasso.add(p);
        }
        _cursor.value++;
      } else {
        _eraseAt(_contacts.last!, p);
      }
      _contacts.last = p;
      return;
    }
    if (_selectionDragging && _selectionBounds != null) {
      if (_transform.selectionHandle != null) {
        final to = studyResizeSelection(
          _transform.selectionResizeStart!,
          _transform.selectionHandle!,
          p - _contacts.start!,
          24 / d.zoom,
        );
        final original = _transform.selectionResizeStart!;
        final polygon = _transform.selectionResizePolygon.isEmpty
            ? [to.topLeft, to.topRight, to.bottomRight, to.bottomLeft]
            : _transform.selectionResizePolygon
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
        _selectionBounds = to;
        _selectionPolygon = polygon;
        _cursor.value++;
        _update(() {});
      } else {
        _transform.transformSession?.preview(
          translation: p - _transform.transformStart,
        );
        _scene.value++;
        _update(() {});
      }
      _contacts.last = p;
      return;
    }
    if (_dragCard != null) {
      _moveHeldCard(p);
      return;
    }
    if (_marquee != null) {
      _marquee = _lassoRectangle
          ? Rect.fromPoints(_contacts.start!, p)
          : _marquee!.expandToInclude(Rect.fromPoints(p, p));
      if (!_lassoRectangle && (_lasso.last - p).distance > 2 / d.zoom) {
        if (_lasso.length >= 2048) {
          final reduced = [
            for (var i = 0; i < _lasso.length; i += 2) _lasso[i],
          ];
          _lasso
            ..clear()
            ..addAll(reduced);
        }
        _lasso.add(p);
      }
      _cursor.value++;
    }
  }

  void _moveHeldCard(Offset p) {
    _transform.transformSession?.preview(
      translation: p - _transform.transformStart,
    );
    _scene.value++;
    _update(() {});
  }

  Widget _videoInput(Widget child) => VideoCardHoldScope(
    writing: _writing,
    onSurfaceDown: (e) => _contacts.videoSurfacePointers.add(e.pointer),
    onControlDown: (e) => _contacts.controlPointers.add(e.pointer),
    onSurfaceEnd: (e) {
      _contacts.videoSurfacePointers.remove(e.pointer);
      _contacts.controlPointers.remove(e.pointer);
    },
    child: child,
  );

  void _up(PointerEvent e) {
    final tap = _drawerBlankTap;
    if (tap != null && tap.$1 == e.pointer) {
      _drawerBlankTap = null;
      if (e is PointerUpEvent && (e.position - tap.$2).distance <= kTouchSlop) {
        _drawerKey.currentState?.dismiss();
      }
    }
    _trackStylusPresence(e);
    _contacts.blockedTouches.remove(e.pointer);
    _contacts.readingContacts.remove(e.pointer);
    final d = document!;
    if (!_contacts.pointers.containsKey(e.pointer)) return;
    _endConnectionPress(e);
    if (_transform.transformSession != null &&
        _transform.transformPointer == null) {
      _finishTransform(cancel: e is PointerCancelEvent);
    }
    _contacts.cancelCardHold();
    final cameraOnlyGesture =
        _gesturing.value &&
        (_contacts.panCamera != null || _pdfPinching) &&
        _drawingPointer == null;
    if (_contacts.panCamera != null) {
      _motion.endPan(d, e, reduceMotion: MediaQuery.disableAnimationsOf(context));
    }
    _contacts.touchPointers.remove(e.pointer);
    if (_pdfPinching && _contacts.touchPointers.isEmpty) {
      _pinching.value = false;
    }
    if (_drawingPointer == e.pointer) {
      _clearPrediction();
      _lastRealStylusTime = null;
      _cancelShapeHold();
    }
    _pressureTimer?.cancel();
    _pressureTimer = null;
    _pressureOrigin = null;
    _pressureStart = null;
    _contacts.pointers.remove(e.pointer);
    if (_contacts.pointers.isEmpty) _gesturing.value = false;
    if (e is PointerCancelEvent && _drawingPointer == e.pointer) {
      _resetShape();
      _inkGesture.points = [];
      _inkGesture.clearPrefix();
      _drawingPointer = null;
      _scene.value++;
      _live.value++;
    }
    var repaintInkOnly = false;
    if (_drawingPointer == e.pointer) {
      final d = document!;
      repaintInkOnly = d.canUndo && !d.canRedo && _sameInkSurface(_anchor);
      if (_shape == null &&
          _inkGesture.points.isNotEmpty &&
          _inkGesture.points.length < _inkGesture.pointBudget) {
        final last = _inkGesture.points.last, tip = _world(e.localPosition);
        if ((tip - last.p).distance * d.zoom > .4) {
          _inkGesture.inkCurve.append(last.p, tip, d.zoom, (p, t) {
            _inkGesture.points.add(InkPoint(p, last.pressure));
          }, limit: _inkGesture.pointBudget - _inkGesture.points.length);
        }
      }
      final firstNew = d.strokes.length;
      _committingPlainInk = repaintInkOnly;
      try {
        d.addStroke(
          StudyStroke(
            id: studyId(),
            layer: d.activeLayer,
            points: List.of(_inkGesture.points),
            color: _gestureColor,
            width: _gestureWidth,
            brush: _gestureBrush,
            tool: _tool == StudyTool.highlighter ? 'highlighter' : 'pen',
            anchor: _anchor,
            page:
                d.cards
                    .where((c) => c.id == _anchor && c.type == 'pdfdoc')
                    .firstOrNull
                    ?.page ??
                0,
          ),
        );
        _commitShape(firstNew);
      } finally {
        _committingPlainInk = false;
      }
      final added = d.strokes.getRange(firstNew, d.strokes.length);
      _detail.clear();
      _detail.strokeIds.addAll(added.map((s) => s.id));
      var region = added
          .map((s) => s.bounds)
          .reduce((a, b) => a.expandToInclude(b))
          .inflate(16);
      _selectionPolygon = [];
      _regionSelection = region;
      _selection.clear();
      final anchored = d.cards.where((c) => c.id == _anchor).firstOrNull;
      if (anchored != null) {
        _selection.add(anchored.id);
        _detail.objectId = anchored.id;
        region = region.intersect(_sourceBounds(anchored));
        _detail.region = _normalizeRegion(region, _sourceBounds(anchored));
      } else {
        _detail.region = region;
      }
      _inkGesture.points = [];
      _inkGesture.clearPrefix();
      _drawingPointer = null;
      _resetShape();
      _scene.value++;
      _live.value++;
    }
    if (_contacts.pointers.length == 1 && _contacts.pinchDistance != null) {
      _contacts.pinchDistance = null;
      _contacts.panCamera = d.camera;
      _contacts.start = _contacts.pointers.values.single;
    }
    if (_contacts.pointers.isEmpty) {
      if (_erasing && _eraserMode == 'lasso' && e is! PointerCancelEvent) {
        d.eraseLasso(_eraserLasso);
        _eraserLasso.clear();
      }
      if (_tool == StudyTool.region &&
          _marquee != null &&
          e is! PointerCancelEvent) {
        _finishSelection(_world(e.localPosition));
      }
      if (_transform.selectionHandle != null) {
        final cancelled = e is PointerCancelEvent;
        _setRegionSelection(
          cancelled ? _transform.selectionResizeStart! : _selectionBounds!,
          cancelled ? _transform.selectionResizePolygon : _selectionPolygon,
          keepCrop: true,
        );
      }
      // The composer's screenshot follows the resized region.
      _transform.clearResize();
      _selectionDragging = false;
      _temporaryEraser = false;
      _eraserCursor = null;
      _cursor.value++;
      _lasso.clear();
      _eraserLasso.clear();
      _contacts.panCamera = null;
      _contacts.start = _contacts.last = null;
      _marquee = null;
      _dragCard = null;
      _erasing = false;
      _contacts.pinchDistance = null;
      if (!cameraOnlyGesture) {
        _scene.value++;
        if (!repaintInkOnly) _update(() {});
      }
    }
  }
}
