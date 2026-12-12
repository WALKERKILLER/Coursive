part of 'study_canvas.dart';

extension _CanvasInput on StudyCanvasState {
  bool _overReader(Offset local) {
    final point = _world(local);
    final card = document!.cardAt(point);
    return card != null &&
        !card.collapsed &&
        card.readingSurface &&
        !_inHeader(card, point);
  }

  bool _inHeader(StudyCard card, Offset world) {
    final transform = StudyCardTransform(card);
    return studyHeaderHit(
      transform.toLocal(world).dy,
      transform.layoutSize.height,
      card.contentScale * document!.zoom,
    );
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

  bool _routeContact(PointerDownEvent e) {
    final d = document!;
    if (_contacts.trackpad != null) _contacts.reset();
    final decision = _contacts.begin(e, d.camera, d.zoom);
    if (decision == ContactDecision.blocked) return false;
    _motion.interrupt();
    if (decision == ContactDecision.pinch) {
      _discardPreview();
      _contacts.restoreSelection?.call();
      _contacts.restoreSelection = null;
      return false;
    }
    _rememberSelection();
    return true;
  }

  void _rememberSelection() {
    final cards = Set.of(_selection), ink = Set.of(_detail.strokeIds);
    final (id, start, end, region) = (
      _detail.objectId,
      _detail.start,
      _detail.end,
      _detail.region,
    );
    final (bounds, crop, polygon, ready) = (
      _selectionBounds,
      _regionSelection,
      _selectionPolygon,
      _selectionReady,
    );
    _contacts.restoreSelection = () {
      _selection
        ..clear()
        ..addAll(cards);
      _detail
        ..objectId = id
        ..start = start
        ..end = end
        ..region = region;
      _detail.strokeIds
        ..clear()
        ..addAll(ink);
      _selectionBounds = bounds;
      _regionSelection = crop;
      _selectionPolygon = polygon;
      _selectionReady = ready;
    };
  }

  void _beginCardDrag(StudyCard card, Offset point) {
    final d = document!;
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
    if (d.canTransformCard(card)) {
      _contacts.claim(CanvasGesture.objectDragging);
      _transform.transformSession = StudyTransformSession(
        d,
        Set.of(_selection),
        {},
        pivot: card.rect.center,
      );
      _transform.transformStart = point;
      _storage.cancelSave();
    }
    _update(() {});
  }

  void _down(PointerDownEvent e) {
    final d = document!;
    if (_editingConnectionId != null) _dismissConnection();
    // Controls remain usable by the other hand during pen contact.
    if (_overControls(e.position, includePdf: false) ||
        _contacts.controlPointers.contains(e.pointer)) {
      return;
    }
    if (isCanvasPen(e) && _contacts.touchPointers.isNotEmpty) {
      _cancelInteraction(
        rollback: _contacts.state == CanvasGesture.speculativeTouch,
      );
    }
    final point = _world(e.localPosition);
    final card = d.cardAt(point);
    _drawerBlankTap =
        card == null &&
            _drawerKey.currentState?.dismissible == true &&
            _contacts.pointers.isEmpty &&
            e.kind != PointerDeviceKind.stylus &&
            !d
                .inkIn(Rect.fromCircle(center: point, radius: 3 / d.zoom))
                .any(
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
    if (!_routeContact(e)) return;
    _realStylus(e);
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
        !isCanvasPen(e) &&
        _beginConnectionPress(e, d, point)) {
      _contacts.claim(CanvasGesture.connectionDragging);
      _clearSelection();
      return;
    }
    _dispatchContact(e, point, card, pan);
  }

  void _dispatchContact(
    PointerDownEvent e,
    Offset point,
    StudyCard? card,
    bool pan,
  ) {
    final d = document!;
    final header = card != null && _inHeader(card, point);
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
      if (card != null && d.editable(card.layer)) _beginCardDrag(card, point);
      return;
    }
    if (owner == StudyContactOwner.paper ||
        owner == StudyContactOwner.reading) {
      _contacts.claim(CanvasGesture.contentReading);
      _contacts.start = _contacts.last = null;
      return;
    }
    switch (owner) {
      case StudyContactOwner.selection:
        _beginRegion(point);
      case StudyContactOwner.ink:
        _beginInk(e, point, card);
      case StudyContactOwner.camera:
        _beginNavigation(e, point, card, pan);
      default:
        return;
    }
  }

  void _beginRegion(Offset point) {
    final d = document!;
    final selected = _selectionReady && _selectionBounds != null;
    final handle = selected && _cropOnly
        ? studySelectionHandleAt(_selectionBounds!, point, 16 / d.zoom)
        : null;
    if (handle != null) {
      _transform.selectionHandle = handle;
      _transform.selectionResizeStart = _selectionBounds;
      _transform.selectionResizePolygon = List.of(_selectionPolygon);
      _contacts.claim(CanvasGesture.objectTransform);
    } else if (_insideGroup(point)) {
      _transform.transformSession = StudyTransformSession(
        d,
        Set.of(_selection),
        Set.of(_detail.strokeIds),
        pivot: _selectionBounds!.center,
      );
      _transform.transformStart = point;
      _contacts.claim(CanvasGesture.objectDragging);
    } else {
      _selectionReady = false;
      _selectionBounds = null;
      _detail.clear();
      _selection.clear();
      _regionSelection = null;
      _contacts.claim(CanvasGesture.marqueeSelecting);
      _lasso
        ..clear()
        ..add(point);
      _marquee = Rect.fromPoints(point, point);
    }
    _scene.value++;
    _update(() {});
  }

  void _beginInk(PointerDownEvent e, Offset point, StudyCard? card) {
    final d = document!, stylus = isCanvasPen(e);
    final switchToPen = _tool == StudyTool.select && stylus;
    if (switchToPen) _tool = _brushTool;
    final temporary =
        e.kind == PointerDeviceKind.invertedStylus ||
        (_penButtons && stylus && (e.buttons & kPrimaryStylusButton) != 0);
    if (_tool == StudyTool.eraser || temporary) {
      _startErase(e.localPosition, point);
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
    _contacts.claim(CanvasGesture.inkDrawing);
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
  }

  void _beginNavigation(
    PointerDownEvent e,
    Offset point,
    StudyCard? card,
    bool pan,
  ) {
    final d = document!;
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
    _contacts.claim(CanvasGesture.cameraPan);
    if (!pan &&
        card != null &&
        e.kind == PointerDeviceKind.touch &&
        d.canTransformCard(card) &&
        d.editable(card.layer)) {
      _contacts.watchHold(e.localPosition, canvasCardHoldDelay, () {
        if (!mounted || d.cardById(card.id) != card) return;
        _contacts.panCamera = null;
        _motion.interrupt();
        _beginCardDrag(card, point);
        unawaited(HapticFeedback.selectionClick());
      });
    }
    _motion.beginPan(e, defaultTargetPlatform);
    _contacts.panCamera = d.camera;
    _contacts.start = e.localPosition;
  }

  double _pressure(PointerEvent event) {
    if (event.kind != PointerDeviceKind.stylus &&
        event.kind != PointerDeviceKind.invertedStylus)
      return .7;
    final pressure =
        ((event.pressure - event.pressureMin) /
                math.max(.001, event.pressureMax - event.pressureMin))
            .clamp(.05, 1.0);
    if (MobilePlatform.embedded &&
        _brush.family == 'pencil' &&
        event.tilt.isFinite) {
      // A tilted pencil lays down a broader mark. Persist the effective sample
      // in the shared ink format so other clients replay the same stroke.
      return pressure +
          (1 - pressure) *
              .5 *
              math.sin(event.tilt.abs().clamp(0, math.pi / 2));
    }
    return pressure;
  }

  void _move(PointerMoveEvent e) {
    if (!_contacts.move(e)) return;
    if (_drawingPointer == e.pointer) _realStylus(e);
    final d = document!;
    if (_moveConnectionPress(e)) return;
    if (_contacts.role == CanvasGesture.cameraPinch) {
      final (world, screen, zoom) = _contacts.pinch;
      _motion.anchor(d, world, screen, zoom);
      return;
    }
    if (_contacts.role == CanvasGesture.contentReading) return;
    final p = _world(e.localPosition);
    if (_contacts.role == CanvasGesture.cameraPan) {
      _motion.sample(e);
      _motion.position(
        d,
        _contacts.panCamera! + e.localPosition - _contacts.start!,
      );
      return;
    }
    switch (_contacts.role) {
      case CanvasGesture.inkDrawing:
        _moveInk(e, p);
      case CanvasGesture.inkErasing:
        _moveEraser(e, p);
      case CanvasGesture.objectDragging:
        _moveHeldCard(p);
      case CanvasGesture.objectTransform:
        _resizeCrop(p);
      case CanvasGesture.marqueeSelecting:
        _moveMarquee(p);
      default:
        return;
    }
  }

  void _moveInk(PointerMoveEvent e, Offset p) {
    final d = document!;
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
          page: d.inkPage(_anchor),
        ),
      );
      _inkGesture.prefixEnd += 64;
      _inkGesture.prefixRevision.value++;
    }
    _live.value++;
  }

  void _moveEraser(PointerMoveEvent e, Offset p) {
    final d = document!;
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
  }

  void _resizeCrop(Offset p) {
    final d = document!;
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
                        (point.dx - original.left) * to.width / original.width,
                    to.top +
                        (point.dy - original.top) * to.height / original.height,
                  ),
                )
                .toList();
      // Only the crop geometry is needed while the edge follows the pointer.
      // Resolve card and ink membership once on release.
      _selectionBounds = to;
      _selectionPolygon = polygon;
      _cursor.value++;
    }
  }

  void _moveMarquee(Offset p) {
    final d = document!;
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
    _cursor.value++;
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

  void _clearInkInput() {
    _clearPrediction();
    _lastRealStylusTime = null;
    _pressureTimer?.cancel();
    _pressureTimer = null;
    _pressureOrigin = _pressureStart = null;
    _resetShape();
    _inkGesture.points = [];
    _inkGesture.clearPrefix();
    _live.value++;
  }

  void _discardPreview() {
    _drawerBlankTap = null;
    _connectionPress = null;
    if (_cardLinkDrag != null) _clearCardLink();
    _finishTransform(cancel: true);
    _transform.clearResize();
    _marquee = null;
    _lasso.clear();
    _eraserLasso.clear();
    _eraserCursor = null;
    _cursor.value++;
  }

  void _cancelInteraction({bool rollback = true}) {
    _motion.interrupt();
    final d = document;
    final origin = _contacts.initialView;
    if (d != null &&
        origin != null &&
        rollback &&
        (d.camera != origin.$1 || d.zoom != origin.$2)) {
      d.zoom = origin.$2;
      _motion.position(d, origin.$1);
    }
    final redraw =
        _erasing ||
        _drawingPointer != null ||
        _contacts.restoreSelection != null ||
        _transformSession != null;
    if (_erasing) d?.finishErase(cancel: true);
    if (_drawingPointer != null || _erasing) _clearInkInput();
    _discardPreview();
    _contacts.reset(rollback: rollback);
    if (redraw) {
      _scene.value++;
      _update(() {});
    }
  }

  void _commitInk(PointerEvent e, StudyDocument d, bool repaintInkOnly) {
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
          page: d.inkPage(_anchor),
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
    final anchored = d.cardById(_anchor);
    if (anchored != null) {
      _selection.add(anchored.id);
      _detail.objectId = anchored.id;
      region = region.intersect(_sourceBounds(anchored));
      _detail.region = _normalizeRegion(region, _sourceBounds(anchored));
    } else {
      _detail.region = region;
    }
  }

  void _finishRegion(PointerEvent e) {
    if (_tool == StudyTool.region && _marquee != null) {
      _finishSelection(_world(e.localPosition));
    }
    if (_transform.selectionHandle != null) {
      _setRegionSelection(_selectionBounds!, _selectionPolygon, keepCrop: true);
      _transform.clearResize();
    }
    _marquee = null;
    _lasso.clear();
  }

  void _up(PointerEvent e) {
    if (!_contacts.pointers.containsKey(e.pointer)) return;
    if (e is PointerCancelEvent) {
      _cancelInteraction();
      return;
    }
    final d = document!, role = _contacts.role;
    final tap = _drawerBlankTap;
    _drawerBlankTap = null;
    if (tap != null &&
        tap.$1 == e.pointer &&
        (e.position - tap.$2).distance <= kTouchSlop) {
      _drawerKey.currentState?.dismiss();
    }
    if (_connectionPress != null) {
      _endConnectionPress(e);
    } else if (_cardLinkDrag != null) {
      _endCardLink(e);
    }
    if (_transformSession != null) _finishTransform();
    final cameraOnly =
        role == CanvasGesture.cameraPan ||
        role == CanvasGesture.cameraPinch ||
        role == CanvasGesture.speculativeTouch;
    if (role == CanvasGesture.cameraPan) {
      _motion.endPan(
        d,
        e,
        reduceMotion: MediaQuery.disableAnimationsOf(context),
      );
    }
    final repaintInkOnly =
        _drawingPointer == e.pointer &&
        d.canUndo &&
        !d.canRedo &&
        _sameInkSurface(_anchor);
    if (_drawingPointer == e.pointer) _commitInk(e, d, repaintInkOnly);
    if (_erasing) {
      if (_eraserMode == 'lasso') d.eraseLasso(_eraserLasso);
      d.finishErase(cancel: false);
      _eraserLasso.clear();
      _eraserCursor = null;
    }
    if (_drawingPointer != null || _erasing) _clearInkInput();
    if (_contacts.lift(e, d.camera)) return;
    _finishRegion(e);
    _contacts.reset();
    _cursor.value++;
    if (!cameraOnly) {
      _scene.value++;
      if (!repaintInkOnly) _update(() {});
    }
  }
}
