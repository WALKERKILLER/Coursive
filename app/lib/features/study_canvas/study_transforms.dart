part of 'study_canvas.dart';

extension _StudyTransforms on StudyCanvasState {
  PointerEvent _surfaceEvent(PointerEvent e) {
    final box = _inputSurface.currentContext!.findRenderObject() as RenderBox;
    return e.transformed(Matrix4.inverted(box.getTransformTo(null)));
  }

  Offset _surfacePoint(Offset global) =>
      (_inputSurface.currentContext!.findRenderObject() as RenderBox)
          .globalToLocal(global);

  void _finishTransform({bool cancel = false}) {
    final session = _grip.finish(cancel: cancel);
    if (session == null) return;
    final crop = _selected.region;
    if (_selected.ready && crop != null) {
      if (!cancel && session.allowed && session.changed) {
        final single = _singleFrameCard;
        final polygon = single?.corners ??
            (_selected.polygon.isEmpty ? _rectCorners(crop) : _selected.polygon)
                .map(session.project)
                .toList();
        _setSelectionCrop(_pointsBounds(polygon), polygon);
        if (_selected.groupTransform && _selected.groupSelected) _selected.bounds = _boundsOfSelection();
      }
    } else {
      _selected.bounds = _boundsOfSelection();
    }
    _scene.value++;
    _cursor.value++;
    if (mounted) _update(() => _grip.rotationLabel = null);
    if (!cancel) unawaited(flush());
  }

  void _beginGrip(PointerDownEvent e, {int? corner}) {
    if (_grip.session != null ||
        _stroke.drawingPointer != null ||
        _edges.drag != null) {
      return;
    }
    final d = document!,
        bounds = _selected.ready ? _selected.bounds : _boundsOfSelection();
    if (bounds == null || !d.canRotateSelection(_selected.cardIds, _selected.detail.strokeIds)) {
      return;
    }
    final single = _singleFrameCard;
    final corners = single == null
        ? _rectCorners(bounds)
        : StudyCardTransform(single).corners;
    final local = _surfacePoint(e.position), world = _world(local);
    final pivot = corner == null ? bounds.center : corners[(corner + 2) % 4];
    _grip.session = StudyTransformSession(
      d,
      Set.of(_selected.cardIds),
      Set.of(_selected.detail.strokeIds),
      pivot: pivot,
    );
    _grip.pointer = e.pointer;
    _grip.corner = corner;
    _grip.start = world;
    _grip.vector = corner == null ? world - pivot : corners[corner] - pivot;
    _grip.rotateLast = (world - pivot).direction;
    _grip.rotationRaw = 0;
    _grip.rotationBase = single == null ? 0 : StudyCardTransform(single).angle;
    _grip.angleSnap = StudyAngleSnap();
    _grip.rotatePivot = corner == null ? pivot : null;
    _contacts.pointers[e.pointer] = local;
    if (e.kind == PointerDeviceKind.touch) _contacts.touchPointers.add(e.pointer);
    _persistence.cancelScheduledSave();
    _update(() {});
  }

  void _moveGrip(PointerMoveEvent e) {
    if (_grip.pointer != e.pointer || _grip.session == null) {
      _move(_surfaceEvent(e) as PointerMoveEvent);
      return;
    }
    final d = document!, session = _grip.session!;
    final p = _world(_surfacePoint(e.position));
    _contacts.pointers[e.pointer] = _surfacePoint(e.position);
    if (_grip.corner != null &&
        _singleFrameCard != null &&
        session.resizesSingleCard) {
      session.previewCorner(_grip.corner!, p - _grip.start);
    } else if (_grip.corner != null) {
      final v = p - session.pivot;
      final scale =
          (v.dx * _grip.vector.dx + v.dy * _grip.vector.dy) /
          math.max(1e-9, _grip.vector.distanceSquared);
      session.preview(scale: scale);
    } else {
      final v = p - session.pivot;
      if (v.distance * d.zoom < 4) return;
      final angle = v.direction;
      _grip.rotationRaw += studyAngle(angle - _grip.rotateLast);
      _grip.rotateLast = angle;
      final before = _grip.angleSnap.locked;
      final snapped = _grip.angleSnap.update(
        _grip.rotationBase + _grip.rotationRaw,
        enabled: !HardwareKeyboard.instance.isAltPressed,
      );
      session.preview(angle: snapped - _grip.rotationBase);
      if (_grip.angleSnap.locked != null &&
          before != _grip.angleSnap.locked &&
          e.kind != PointerDeviceKind.mouse) {
        unawaited(HapticFeedback.selectionClick());
      }
      final degrees = studyAngle(snapped) * 180 / math.pi;
      _grip.rotationLabel =
          '${(degrees.abs() == 180 ? 180 : degrees).toStringAsFixed(1)}°';
    }
    _scene.value++;
    _cursor.value++;
    _update(() {});
  }

  void _endGrip(PointerEvent e) {
    if (_grip.pointer == e.pointer) {
      _finishTransform(cancel: e is PointerCancelEvent);
    }
    _up(_surfaceEvent(e));
  }

  void _beginCardLink(PointerDownEvent e, StudyCard card, StudyCardEdge edge) {
    final d = document!;
    if (e.buttons != kPrimaryButton ||
        _edges.drag != null ||
        _stroke.drawingPointer != null ||
        _grip.session != null ||
        _contacts.pointers.isNotEmpty ||
        !d.editable(card.layer)) {
      return;
    }
    _view.fly.stop();
    _edges.drag = (
      pointer: e.pointer,
      document: d,
      card: card,
      edge: edge,
      down: e.position,
      reconnect: null,
    );
    _edges.tip.value = _surfacePoint(e.position);
  }

  ({StudyCard card, StudyCardEdge edge})? _cardLinkTarget(
    StudyDocument d,
    StudyCard source,
    StudyCardEdge from,
    Offset point,
  ) {
    if (source.containsWorld(point)) return null;
    final sourcePoint = StudyCardTransform(source).edgeCenter(from);
    final radius = 22 / d.zoom;
    for (final card in d.cards.reversed) {
      if (card.id == source.id ||
          !card.onCanvas ||
          !d.editable(card.layer) ||
          !card.visualBounds.inflate(radius).contains(point)) {
        continue;
      }
      final transform = StudyCardTransform(card);
      final precise = _nearestCardEdge(transform, point);
      if ((transform.edgeCenter(precise) - point).distance <= radius) {
        return (card: card, edge: precise);
      }
      if (card.containsWorld(point)) {
        return (card: card, edge: _nearestCardEdge(transform, sourcePoint));
      }
    }
    return null;
  }

  void _clearCardLink() {
    if (_edges.clearDrag()) _update(() {});
  }

  void _endCardLink(PointerEvent e) {
    final drag = _edges.drag;
    if (drag == null || drag.pointer != e.pointer) return;
    _clearCardLink();
    final d = drag.document;
    if (e is! PointerUpEvent ||
        (e.position - drag.down).distance < 6 ||
        document != d ||
        !d.cards.contains(drag.card) ||
        !d.editable(drag.card.layer)) {
      return;
    }
    final reconnect = drag.reconnect;
    final link = reconnect?.link;
    final index = link == null ? -1 : d.connections.indexOf(link);
    if (link == null && d.connections.length >= 4000) return;
    if (link != null &&
        (index < 0 ||
            _editableConnectionCard(d, link.from) == null ||
            _editableConnectionCard(d, link.to) == null)) {
      return;
    }
    final drop = _surfacePoint(e.position);
    if (!(Offset.zero & _view.size).contains(drop)) return;
    final target = _cardLinkTarget(d, drag.card, drag.edge, _world(drop));
    if (target == null) return;
    final moveFrom = reconnect?.fromEnd == true;
    final from = moveFrom ? target.card.id : drag.card.id;
    final to = moveFrom ? drag.card.id : target.card.id;
    final fromEdge = moveFrom ? target.edge : drag.edge;
    final toEdge = moveFrom ? drag.edge : target.edge;
    bool matches(StudyConnection c) =>
        c.from == from &&
        c.to == to &&
        c.fromEdge == fromEdge &&
        c.toEdge == toEdge;
    if (d.connections.any(matches)) return;
    d.checkpoint();
    if (link == null) {
      d.connections.add(
        StudyConnection(studyId(), from, to, '', fromEdge: fromEdge, toEdge: toEdge),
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
    _scene.value++;
    unawaited(flush());
  }

  Widget _cardLinkPreview(StudyDocument d) => Positioned.fill(
    child: IgnorePointer(
      child: AnimatedBuilder(
        animation: _edges.tip,
        builder: (_, _) {
          final drag = _edges.drag;
          final tip = _edges.tip.value;
          if (drag == null || tip == null || drag.document != d) {
            return const SizedBox.shrink();
          }
          Offset screen(Offset p) => p * d.zoom + d.camera;
          final target = _cardLinkTarget(d, drag.card, drag.edge, _world(tip));
          final fixed = screen(
            StudyCardTransform(drag.card).edgeCenter(drag.edge),
          );
          final moving = target == null
              ? tip
              : screen(StudyCardTransform(target.card).edgeCenter(target.edge));
          final fixedCenter = screen(drag.card.rect.center);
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
      (!_selected.ready || !_selected.cropOnly) && _selected.detail.objectId == null &&
      _selected.cardIds.length == 1 && _selected.detail.strokeIds.isEmpty
      ? document!.cards.where((c) => _selected.cardIds.contains(c.id)).firstOrNull
      : null;

  bool get _regionCanTransform =>
      !_composer.open && document!.canRotateSelection(_selected.cardIds, _selected.detail.strokeIds);

  Widget _transformFrame() {
    final d = document!;
    if (_stroke.drawingPointer != null ||
        _captureSession.rendering ||
        (!_selected.ready && (_composer.open || _selected.detail.objectId != null))) {
      return const SizedBox.shrink();
    }
    if (_selected.groupSelected && (!_selected.groupTransform || _composer.open)) return const SizedBox.shrink();
    final bounds = _selected.ready ? _selected.bounds : _boundsOfSelection();
    if (bounds == null) return const SizedBox.shrink();
    final single = _singleFrameCard;
    final showGrips = _regionCanTransform && !(_selected.ready && _selected.cropOnly);
    if (!_selected.ready && !showGrips && single?.positionLocked != true) {
      return const SizedBox.shrink();
    }
    final session = _grip.session;
    var corners = single == null
        ? _rectCorners(bounds)
        : StudyCardTransform(single).corners;
    if (_selected.ready && session != null && single == null) {
      corners = corners.map(session.project).toList();
    }
    // Keep the frame in screen space so its grips stay the same size.
    // Project it from the same camera update that moves the cards.
    return Positioned.fill(
      child: AnimatedBuilder(
        animation: _view.revision,
        builder: (_, _) => _screenTransformFrame(
          d,
          _pointsBounds(corners),
          corners,
          showGrips: showGrips,
          showCorners: single?.collapsed != true,
          card: !_composer.open && (_palette.tool == StudyTool.select || _palette.tool == StudyTool.region) ? single : null,
        ),
      ),
    );
  }

  Widget _screenTransformFrame(
    StudyDocument d,
    Rect bounds,
    List<Offset> corners, {
    required bool showGrips,
    required bool showCorners,
    required StudyCard? card,
  }) {
    final screenBounds = Rect.fromPoints(
      bounds.topLeft * d.zoom + d.camera,
      bounds.bottomRight * d.zoom + d.camera,
    );
    if (!screenBounds.overlaps(Offset.zero & _view.size)) {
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
              if (_edges.drag?.pointer == e.pointer) {
                _edges.tip.value = _surfacePoint(e.position);
              }
            },
            onPointerUp: _endCardLink,
            onPointerCancel: _endCardLink,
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
                region: _selected.ready && _selected.cropOnly,
                paper: chrome.paper,
                snapped: _grip.angleSnap.locked != null && _grip.rotatePivot != null,
              ),
            ),
          ),
        ),
        if (showGrips && showCorners)
          for (var i = 0; i < 4; i++) handle(points[i], corner: i),
        if (hasPorts)
          for (final edge in StudyCardEdge.values) port(card, edge),
        if (showGrips) handle(grip),
        if (_grip.rotationLabel == null &&
            _grip.draggedCard == null &&
            _grip.session == null &&
            card != null && !_selected.ready)
          Positioned.fill(
            child: CustomSingleChildLayout(
              delegate: _FloatingLayout(screenBounds, _topBarsBottom, [
                ..._chromeLayout.selectionObstacles,
                if (showGrips) ...[
                  Rect.fromCircle(center: grip, radius: hitRadius),
                  if (showCorners)
                    for (final corner in points)
                      Rect.fromCircle(center: corner, radius: hitRadius),
                ],
              ], keepAbove: true),
              child: _cardSelectionBar(card),
            ),
          ),
        if (_grip.rotationLabel != null)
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
                    _grip.rotationLabel!,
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

StudyCardEdge _nearestCardEdge(StudyCardTransform transform, Offset point) =>
    StudyCardEdge.values.reduce(
      (a, b) =>
          (transform.edgeCenter(a) - point).distanceSquared <=
              (transform.edgeCenter(b) - point).distanceSquared
          ? a
          : b,
    );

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
