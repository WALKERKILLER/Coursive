part of 'study_canvas.dart';

extension _StudyTransforms on StudyCanvasState {
  PointerEvent _surfaceEvent(PointerEvent e) {
    final box = _inputSurface.currentContext!.findRenderObject() as RenderBox;
    return e.transformed(Matrix4.inverted(box.getTransformTo(null)));
  }

  Offset _surfacePoint(Offset global) =>
      (_inputSurface.currentContext!.findRenderObject() as RenderBox)
          .globalToLocal(global);

  bool _keyboardTransform(LogicalKeyboardKey key, HardwareKeyboard keys) {
    final zoom = switch (key) {
      LogicalKeyboardKey.equal ||
      LogicalKeyboardKey.add ||
      LogicalKeyboardKey.numpadAdd => 1.2,
      LogicalKeyboardKey.minus || LogicalKeyboardKey.numpadSubtract => 1 / 1.2,
      _ => null,
    };
    if (zoom != null) {
      _zoomBy(zoom);
      return true;
    }
    final direction = switch (key) {
      LogicalKeyboardKey.arrowLeft => const Offset(-1, 0),
      LogicalKeyboardKey.arrowRight => const Offset(1, 0),
      LogicalKeyboardKey.arrowUp => const Offset(0, -1),
      LogicalKeyboardKey.arrowDown => const Offset(0, 1),
      _ => null,
    };
    if (direction == null ||
        keys.isMetaPressed ||
        keys.isControlPressed ||
        _selectionBusy ||
        _detail.objectId != null ||
        (!_selectionReady && _selection.isEmpty) ||
        (_selectionReady && _cropOnly)) {
      return false;
    }
    final bounds = _boundsOfSelection();
    if (bounds == null || !_regionCanTransform) return false;
    final d = document!;
    _motion.interrupt();
    _transform.transformSession =
        StudyTransformSession(
          d,
          _selection,
          _detail.strokeIds,
          pivot: bounds.center,
        )..preview(
          translation: direction * ((keys.isShiftPressed ? 10 : 1) / d.zoom),
        );
    _finishTransform();
    return true;
  }

  void _refreshSelection() {
    // Region controls can dock below the workspace and resize it. Direct
    // manipulation in Select changes only placements and selection chrome.
    if (_tool != StudyTool.select || _selectionReady || _selectionToolbarDocked) {
      _update(() {});
      return;
    }
    _visibility.revision.value++;
    _transform.controls.value++;
    _measureSelectionControls();
  }

  void _finishTransform({bool cancel = false}) {
    final session = _transform.transformSession;
    final copy = _transform.drag?.operation == DragOperation.copy;
    _transform.drag = null;
    _transform.transformPointer = null;
    _transform.transformCorner = null;
    _transform.rotatePivot = null;
    if (session == null) return;
    if (cancel || copy) session.cancel();
    final committed = !cancel && !copy && session.commit();
    _transform.transformSession = null;
    if (copy && !cancel && session.changed) {
      _duplicateSelection(offset: session.translation);
    }
    final crop = _regionSelection;
    if (_selectionReady && crop != null) {
      if (committed) {
        final single = _singleFrameCard;
        final polygon = single?.corners ??
            (_selectionPolygon.isEmpty ? _rectCorners(crop) : _selectionPolygon)
                .map(session.project)
                .toList();
        _setSelectionCrop(_pointsBounds(polygon), polygon);
        if (_groupTransform && _groupSelected) _selectionBounds = _boundsOfSelection();
      }
    } else {
      _selectionBounds = _boundsOfSelection();
    }
    _scene.value++;
    _cursor.value++;
    _transform.rotationLabel = null;
    if (mounted) _refreshSelection();
    session.dispose();
    if (!committed && _hasUnsavedEdits) _storage.scheduleSave(_saveWhenIdle);
  }

  void _beginGrip(PointerDownEvent e, {int? corner}) {
    if (_contacts.active) {
      _down(_surfaceEvent(e) as PointerDownEvent);
      return;
    }
    final d = document!,
        bounds = _selectionReady ? _selectionBounds : _boundsOfSelection();
    if (bounds == null || !d.canRotateSelection(_selection, _detail.strokeIds)) {
      return;
    }
    final single = _singleFrameCard;
    final corners = single == null
        ? _rectCorners(bounds)
        : StudyCardTransform(single).corners;
    final local = _surfacePoint(e.position), world = _world(local);
    final pivot = corner == null ? bounds.center : corners[(corner + 2) % 4];
    final event = _surfaceEvent(e) as PointerDownEvent;
    if (!_routeContact(event)) return;
    _contacts.claim(CanvasGesture.objectTransform);
    _transform.transformSession = StudyTransformSession(
      d,
      Set.of(_selection),
      Set.of(_detail.strokeIds),
      pivot: pivot,
    );
    _transform.transformPointer = e.pointer;
    _transform.transformCorner = corner;
    _transform.transformStart = world;
    _transform.transformVector = corner == null ? world - pivot : corners[corner] - pivot;
    _transform.rotateLast = (world - pivot).direction;
    _transform.rotationRaw = 0;
    _transform.rotationBase = single == null ? 0 : StudyCardTransform(single).angle;
    _transform.angleSnap = StudyAngleSnap();
    _transform.rotatePivot = corner == null ? pivot : null;
    _storage.cancelSave();
    _update(() {});
  }

  void _moveGrip(PointerMoveEvent e) {
    if (_transform.transformPointer != e.pointer || _transform.transformSession == null) {
      _move(_surfaceEvent(e) as PointerMoveEvent);
      return;
    }
    final d = document!, session = _transform.transformSession!;
    final event = _surfaceEvent(e) as PointerMoveEvent;
    if (!_contacts.move(event)) return;
    final p = _world(event.localPosition);
    if (_transform.transformCorner != null &&
        _singleFrameCard != null &&
        session.resizesSingleCard) {
      session.previewCorner(_transform.transformCorner!, p - _transform.transformStart);
    } else if (_transform.transformCorner != null) {
      final v = p - session.pivot;
      final scale =
          (v.dx * _transform.transformVector.dx + v.dy * _transform.transformVector.dy) /
          math.max(1e-9, _transform.transformVector.distanceSquared);
      session.preview(scale: scale);
    } else {
      final v = p - session.pivot;
      if (v.distance * d.zoom < 4) return;
      final angle = v.direction;
      _transform.rotationRaw += studyAngle(angle - _transform.rotateLast);
      _transform.rotateLast = angle;
      final before = _transform.angleSnap.locked;
      final snapped = _transform.angleSnap.update(
        _transform.rotationBase + _transform.rotationRaw,
        enabled: !HardwareKeyboard.instance.isAltPressed,
      );
      session.preview(angle: snapped - _transform.rotationBase);
      if (_transform.angleSnap.locked != null &&
          before != _transform.angleSnap.locked &&
          e.kind != PointerDeviceKind.mouse) {
        unawaited(HapticFeedback.selectionClick());
      }
      final degrees = studyAngle(snapped) * 180 / math.pi;
      _transform.rotationLabel =
          '${(degrees.abs() == 180 ? 180 : degrees).toStringAsFixed(1)}°';
    }
    _cursor.value++;
  }

  void _endGrip(PointerEvent e) {
    _up(_surfaceEvent(e));
  }

  void _beginCardLink(PointerDownEvent e, StudyCard card, StudyCardEdge edge) {
    final d = document!;
    if (_contacts.active) {
      _down(_surfaceEvent(e) as PointerDownEvent);
      return;
    }
    if (e.buttons != kPrimaryButton || !d.editable(card.layer)) {
      return;
    }
    if (!_routeContact(_surfaceEvent(e) as PointerDownEvent)) return;
    _contacts.claim(CanvasGesture.connectionDragging);
    _links.begin(LinkPress(e.pointer, e.position, d, card, edge));
    _links.move(_surfacePoint(e.position));
  }

  void _endCardLink(PointerEvent e) {
    final drag = _links.press;
    if (drag == null || drag.pointer != e.pointer) return;
    final moved = _links.tip.value != null;
    _links.clear();
    final d = drag.document;
    if (!moved && drag.reconnect != null) {
      final link = drag.reconnect!.link;
      if (e is PointerUpEvent &&
          (e.position - drag.down).distance < drag.slop &&
          d == document &&
          d.connectionById(link.id) == link) {
        _update(() => _editingConnectionId = link.id);
      }
      return;
    }
    final card = drag.card;
    if (card == null) return;
    if (e is! PointerUpEvent ||
        (e.position - drag.down).distance < 6 ||
        document != d ||
        d.cardById(card.id) != card ||
        !d.editable(card.layer)) {
      return;
    }
    final drop = _surfacePoint(e.position);
    if (!(Offset.zero & _viewport).contains(drop)) return;
    final target = drag.resolve(drop);
    if (target == null) return;
    _commitCardLink(d, card, drag, target);
  }

  void _commitCardLink(
    StudyDocument d,
    StudyCard card,
    LinkPress drag,
    Port target,
  ) {
    final reconnect = drag.reconnect;
    final link = reconnect?.link;
    final index = link == null ? -1 : d.connectionSlot(link.id);
    if (link == null && d.connections.length >= 4000) return;
    if (link != null &&
        (index < 0 ||
            d.connections[index] != link ||
            _editableConnectionCard(d, link.from) == null ||
            _editableConnectionCard(d, link.to) == null)) {
      return;
    }
    final moveFrom = reconnect?.fromEnd == true;
    final from = moveFrom ? target.card.id : card.id;
    final to = moveFrom ? card.id : target.card.id;
    final fromEdge = moveFrom ? target.edge : drag.edge;
    final toEdge = moveFrom ? drag.edge : target.edge;
    bool matches(StudyConnection c) =>
        c.from == from &&
        c.to == to &&
        c.fromEdge == fromEdge &&
        c.toEdge == toEdge;
    if (d.connectionsFor([from]).any(matches)) return;
    final id = link?.id ?? studyId();
    d.checkpointConnection(id);
    if (link == null) {
      d.connections.add(
        StudyConnection(id, from, to, '', fromEdge: fromEdge, toEdge: toEdge),
      );
    } else {
      d.connections[index] = link.copy(
        from: from,
        to: to,
        fromEdge: fromEdge,
        toEdge: toEdge,
      );
    }
    d.changed();
    // Keep prompt link persistence, after the drop frame and outside the input callback.
    _storage.scheduleSave(
      _saveWhenIdle,
      delay: const Duration(milliseconds: 32),
    );
  }

  Widget _cardLinkPreview(StudyDocument d) => Positioned.fill(
    child: IgnorePointer(
      child: AnimatedBuilder(
        animation: _links.tip,
        builder: (_, _) {
          final drag = _links.press;
          final preview = _links.tip.value;
          if (drag == null || preview == null || drag.document != d) {
            return const SizedBox.shrink();
          }
          Offset screen(Offset p) => p * d.zoom + d.camera;
          final (tip, target) = preview;
          final fixed = screen(
            StudyCardTransform(drag.card!).edgeCenter(drag.edge),
          );
          final moving = target == null
              ? tip
              : screen(StudyCardTransform(target.card).edgeCenter(target.edge));
          final fixedCenter = screen(drag.card!.rect.center);
          final movingCenter = target == null
              ? null
              : screen(target.card.rect.center);
          final reverse = drag.reconnect?.fromEnd == true;
          final path = reverse
              ? _cardLinkPath(moving, fixed, movingCenter, fixedCenter, 1)
              : _cardLinkPath(fixed, moving, fixedCenter, movingCenter, 1);
          final link = drag.reconnect?.link;
          return RepaintBoundary(
            child: CustomPaint(
              key: const ValueKey('study-card-link-preview'),
              painter: _CardLinkPreviewPainter(
                path,
                moving,
                link == null || link.color == 0
                    ? chrome.accent
                    : Color(link.color),
                target != null,
                link?.direction ?? 'none',
              ),
            ),
          );
        },
      ),
    ),
  );

  List<Offset> _rectCorners(Rect r) => [
    r.topLeft,
    r.topRight,
    r.bottomRight,
    r.bottomLeft,
  ];

  Rect _pointsBounds(List<Offset> points) => points.fold(
    Rect.fromPoints(points.first, points.first),
    (bounds, p) => bounds.expandToInclude(Rect.fromPoints(p, p)),
  );

  StudyCard? get _singleFrameCard =>
      (!_selectionReady || !_cropOnly) && _detail.objectId == null &&
      _selection.length == 1 && _detail.strokeIds.isEmpty
      ? document!.cardById(_selection.single)
      : null;

  bool get _regionCanTransform =>
      document!.canRotateSelection(_selection, _detail.strokeIds);

  Widget _transformFrame(Widget? actions) {
    final d = document!;
    if (_drawingPointer != null ||
        _snapshotting ||
        (!_selectionReady && _detail.objectId != null)) {
      return const SizedBox.shrink();
    }
    if (_groupSelected && !_groupTransform) return const SizedBox.shrink();
    final bounds = _selectionReady ? _selectionBounds : _boundsOfSelection();
    if (bounds == null) return const SizedBox.shrink();
    final single = _singleFrameCard;
    final showGrips = _regionCanTransform && !(_selectionReady && _cropOnly);
    if (!_selectionReady && !showGrips && single?.positionLocked != true) {
      return const SizedBox.shrink();
    }
    final session = _transform.transformSession;
    final original = single == null
        ? _rectCorners(bounds)
        : StudyCardTransform(single).corners;
    return Positioned.fill(
      child: AnimatedBuilder(
        animation: Listenable.merge([_camera, session, if (_cropOnly) _cursor]),
        child: actions == null
            ? null
            : Visibility(
                visible: session == null,
                maintainState: true,
                child: actions,
              ),
        builder: (_, bar) {
          final corners = _transform.selectionHandle != null
              ? _rectCorners(_selectionBounds!)
              : session == null
              ? original
              : single == null
              ? original.map(session.project).toList()
              : StudyCardTransform(session.projectedCard(single)).corners;
          return _screenTransformFrame(
            d,
            _pointsBounds(corners),
            corners,
            bar: bar,
            showGrips: showGrips,
            showCorners: single?.collapsed != true,
            card: (_tool == StudyTool.select || _tool == StudyTool.region)
                ? single
                : null,
          );
        },
      ),
    );
  }

  Widget _screenTransformFrame(
    StudyDocument d,
    Rect bounds,
    List<Offset> corners, {
    required Widget? bar,
    required bool showGrips,
    required bool showCorners,
    required StudyCard? card,
  }) {
    final screenBounds = Rect.fromPoints(
      bounds.topLeft * d.zoom + d.camera,
      bounds.bottomRight * d.zoom + d.camera,
    );
    if (!screenBounds.overlaps(Offset.zero & _viewport)) {
      return const SizedBox.shrink();
    }
    final points = corners.map((p) => p * d.zoom + d.camera).toList();
    final top = (points[0] + points[1]) / 2;
    final centre = bounds.center * d.zoom + d.camera;
    final direction = top - centre;
    final hasPorts = card != null && d.editable(card.layer);
    final gripDistance = hasPorts ? 46.0 : 32.0;
    final grip =
        top +
        (direction.distance < 1
            ? Offset(0, -gripDistance)
            : direction / direction.distance * gripDistance);
    const hitRadius = 22.0;
    Widget handle(Offset at, {int? corner}) => Positioned(
      left: at.dx - hitRadius,
      top: at.dy - hitRadius,
      width: hitRadius * 2,
      height: hitRadius * 2,
      child: ClipOval(
        clipBehavior: Clip.none,
        child: Listener(
          key: ValueKey(
            corner == null
                ? 'study-rotation-handle'
                : 'study-resize-handle-$corner',
          ),
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => _beginGrip(e, corner: corner),
          onPointerMove: _moveGrip,
          onPointerUp: _endGrip,
          onPointerCancel: _endGrip,
          child: MouseRegion(
            cursor: corner == null
                ? SystemMouseCursors.grab
                : SystemMouseCursors.resizeUpLeftDownRight,
            child: Center(
              child: Container(
                width: corner == null ? 28 : 12,
                height: corner == null ? 28 : 12,
                decoration: BoxDecoration(
                  color: chrome.paper,
                  border: Border.all(color: chrome.accent, width: 2),
                  borderRadius: BorderRadius.circular(corner == null ? 20 : 3),
                ),
                child: corner == null
                    ? Icon(Icons.rotate_right, size: 18, color: chrome.accent)
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
    Widget port(StudyCard source, StudyCardEdge edge) {
      final i = edge.index;
      final a = points[i], b = points[(i + 1) % 4];
      final midpoint = (a + b) / 2;
      final opposite = (points[(i + 2) % 4] + points[(i + 3) % 4]) / 2;
      final across = midpoint - opposite;
      // Shrink the hit region on small cards to keep corner grips usable.
      final clearance = (a - b).distance / 2;
      final radius = math.min(
        18.0,
        math.min(
          math.max(6.0, clearance - (showGrips && showCorners ? hitRadius : 0)),
          math.max(6.0, across.distance / 3),
        ),
      );
      final at = across.distance < 24 && across.distance > 0
          ? midpoint + across / across.distance * 6
          : midpoint;
      return Positioned(
        left: at.dx - radius,
        top: at.dy - radius,
        width: radius * 2,
        height: radius * 2,
        child: ClipOval(
          clipBehavior: Clip.none,
          child: Listener(
            key: ValueKey('study-card-link-${edge.name}'),
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) => _beginCardLink(e, source, edge),
            onPointerMove: (e) {
              if (_contacts.role != CanvasGesture.connectionDragging) {
                _move(_surfaceEvent(e) as PointerMoveEvent);
              } else if (_links.press?.pointer == e.pointer) {
                _links.move(_surfacePoint(e.position));
              }
            },
            onPointerUp: (e) => _up(_surfaceEvent(e)),
            onPointerCancel: (e) => _up(_surfaceEvent(e)),
            child: MouseRegion(
              cursor: SystemMouseCursors.precise,
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: chrome.accent,
                    border: Border.all(color: chrome.paper, width: 1.5),
                  ),
                  child: const SizedBox.square(dimension: 11),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              key: const ValueKey('study-selection-outline'),
              painter: _TransformOutline(
                points,
                showGrips ? grip : null,
                chrome.accent,
                region: _selectionReady && _cropOnly,
                paper: chrome.paper,
                snapped: _transform.angleSnap.locked != null && _transform.rotatePivot != null,
              ),
            ),
          ),
        ),
        if (showGrips && showCorners)
          for (var i = 0; i < 4; i++) handle(points[i], corner: i),
        if (hasPorts)
          for (final edge in StudyCardEdge.values) port(card, edge),
        if (showGrips) handle(grip),
        if (card != null && bar != null)
          Positioned.fill(
            child: CustomSingleChildLayout(
              delegate: _FloatingLayout(screenBounds, _topBarsBottom, [
                ..._selectionObstacles,
                ?_overviewActionRect(d, card),
                if (showGrips) ...[
                  Rect.fromCircle(center: grip, radius: hitRadius),
                  if (showCorners)
                    for (final corner in points)
                      Rect.fromCircle(center: corner, radius: hitRadius),
                ],
              ], keepAbove: true),
              child: bar,
            ),
          ),
        if (_transform.rotationLabel != null)
          Positioned(
            left: grip.dx + 24,
            top: grip.dy - 16,
            child: IgnorePointer(
              child: Material(
                borderRadius: BorderRadius.circular(8),
                color: chrome.accent,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Text(
                    _transform.rotationLabel!,
                    style: TextStyle(color: chrome.paper),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _CardLinkPreviewPainter extends CustomPainter {
  _CardLinkPreviewPainter(
    this.path,
    this.tip,
    this.color,
    this.snapped,
    this.direction,
  );
  final Path path;
  final Offset tip;
  final Color color;
  final bool snapped;
  final String direction;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color.withValues(alpha: .75),
    );
    canvas.drawCircle(tip, snapped ? 6 : 3, Paint()..color = color);
    final metric = path.computeMetrics().firstOrNull;
    if (metric != null) {
      _drawConnectionArrows(canvas, metric, direction, color, 1);
    }
  }

  @override
  bool shouldRepaint(_CardLinkPreviewPainter old) => true;
}

class _TransformOutline extends CustomPainter {
  _TransformOutline(
    this.points,
    this.grip,
    this.color, {
    required this.region,
    required this.paper,
    this.snapped = false,
  });
  final bool region;
  final Color paper;
  final List<Offset> points;
  final Offset? grip;
  final Color color;
  final bool snapped;
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawPath(Path()..addPolygon(points, true), pen);
    if (region) {
      final fill = Paint()..color = paper;
      for (var i = 0; i < points.length; i++) {
        final mid = (points[i] + points[(i + 1) % points.length]) / 2;
        canvas.drawCircle(mid, 4, fill);
        canvas.drawCircle(mid, 4, pen);
        if (grip == null) {
          canvas.drawCircle(points[i], 4, fill);
          canvas.drawCircle(points[i], 4, pen);
        }
      }
    }
    final handle = grip;
    if (handle != null) {
      canvas.drawLine((points[0] + points[1]) / 2, handle, pen);
    }
    if (snapped && handle != null) {
      final centre = (points[0] + points[2]) / 2;
      canvas.drawLine(
        centre - (handle - centre),
        handle,
        pen..strokeWidth = .7,
      );
    }
  }

  @override
  bool shouldRepaint(_TransformOutline old) => true;
}
