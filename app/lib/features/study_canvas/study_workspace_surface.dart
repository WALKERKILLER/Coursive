part of 'study_canvas.dart';

extension _StudyWorkspaceSurface on StudyCanvasState {
  void _movePenDock(StudyDockPlacement next) {
    _update(() {
      _chromeLayout.penPlacement = next;
      _chromeLayout.dockSmall = false;
    });
    unawaited(_saveLayout());
  }

  Rect get _visibleWorld => Rect.fromLTWH(
    -document!.camera.dx / document!.zoom,
    -document!.camera.dy / document!.zoom,
    _view.size.width / document!.zoom,
    _view.size.height / document!.zoom,
  );

  Widget _canvas(StudyDocument d) {
    _reader.retainCards(d);
    final cardIds = d.cards.map((c) => c.id).toSet();
    _reader.cardHeaderActions.removeWhere((id, _) => !cardIds.contains(id));
    _reader.pdfBodies.removeWhere((id, _) => !cardIds.contains(id));
    _reader.localVideoKeys.removeWhere((id, _) => !cardIds.contains(id));
    _reader.localVideoTimes.removeWhere((id, _) => !cardIds.contains(id));
    final stage = _view.visibility.layout(_visibleWorld, d.zoom);
    return RepaintBoundary(
      key: _inputSurface,
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Only the paper's hit-test path can start a drawing gesture.
            Listener(
              key: const ValueKey('study-input'),
              behavior: HitTestBehavior.translucent,
              onPointerHover: (e) {
                _trackStylusPresence(e);
                if (_reader.onPdf(e.position)) {
                  _clearPaperCursor();
                  return;
                }
                if (_palette.tool == StudyTool.eraser ||
                    e.kind == PointerDeviceKind.invertedStylus) {
                  _updateEraserCursor(e.localPosition);
                }
              },
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _up,
              onPointerSignal: _scroll,
              onPointerPanZoomStart: (e) {
                if (_edges.drag != null ||
                    _stroke.drawingPointer != null ||
                    _eraser.active ||
                    _overControls(e.position, includePdf: false)) {
                  return;
                }
                _contacts.trackpadReading =
                    _palette.tool != StudyTool.pan && _overReader(e.localPosition);
                _view.fly.stop();
                _contacts.pinchZoom = d.zoom;
                _contacts.pinchWorld = _world(e.localPosition);
                _contacts.panCamera = d.camera;
              },
              onPointerPanZoomUpdate: (e) {
                if (_contacts.pinchWorld == null ||
                    _contacts.pinchZoom == null ||
                    _contacts.panCamera == null) {
                  return;
                }
                if (e.scale != 1) _contacts.trackpadReading = false;
                if (_contacts.trackpadReading) return;
                d.zoom = (_contacts.pinchZoom! * e.scale).clamp(.05, 8);
                d.camera = e.localPosition + e.pan - _contacts.pinchWorld! * d.zoom;
                _cameraChanged();
              },
              onPointerPanZoomEnd: (_) {
                _contacts.pinchWorld = null;
                _contacts.panCamera = null;
              },
              child: MouseRegion(
                onExit: (_) {
                  _eraser.cursor = null;
                  _cursor.value++;
                },
                child: Stack(
                  fit: StackFit.expand,
                  clipBehavior: Clip.hardEdge,
                  children: [
                    Positioned.fill(
                      child: RepaintBoundary(
                        key: _captureSession.boundary,
                        child: Stack(
                          fit: StackFit.expand,
                          clipBehavior: Clip.none,
                          children: [
                            Positioned.fill(
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  painter: _Paper(
                                    document: d,
                                    repaint: _view.revision,
                                    style: _paperStyle,
                                    color: _paperColor,
                                    scheme: Theme.of(context).colorScheme,
                                  ),
                                ),
                              ),
                            ),
                            // Camera changes transform an already laid-out world. Media widgets and
                            // recorded ink are retained until the visible area leaves this bounded stage.
                            Positioned(
                              left: 0,
                              top: 0,
                              width: stage.width,
                              height: stage.height,
                              child: AnimatedBuilder(
                                animation: _view.revision,
                                builder: (_, child) => Transform(
                                  alignment: Alignment.topLeft,
                                  transform: Matrix4.identity()
                                    ..translateByDouble(
                                      d.camera.dx + stage.left * d.zoom,
                                      d.camera.dy + stage.top * d.zoom,
                                      0, 1,
                                    )
                                    ..scaleByDouble(d.zoom, d.zoom, d.zoom, 1),
                                  child: child,
                                ),
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    Positioned.fill(
                                      child: _ConnectionSurface(
                                        hoverEnabled: _palette.tool == StudyTool.select &&
                                            _edges.draggingConnectionId == null,
                                        painter: _ConnectionPainter(
                                          d, stage, _scene, chrome,
                                          _edges.editing,
                                          _edges.panel == _EdgePanel.label,
                                          _edges.draggingConnectionId,
                                        ),
                                      ),
                                    ),
                                    for (final c in d.cardPaintOrder.where(
                                      (a) =>
                                          a.onCanvas &&
                                          d.visible(a.layer) &&
                                          (a.visualBounds.overlaps(stage) || _runningAside(a)),
                                    ))
                                      Positioned.fromRect(
                                        key: ValueKey('study-card/${c.id}'),
                                        rect: c.visualBounds.shift(
                                          -stage.topLeft,
                                        ),
                                        child: OverflowBox(
                                          minWidth: c.rect.width,
                                          maxWidth: c.rect.width,
                                          minHeight: c.rect.height,
                                          maxHeight: c.rect.height,
                                          child: Transform.rotate(
                                            angle: c.rotation,
                                            child: RepaintBoundary(
                                              child: RotatedBox(
                                                quarterTurns: c.quarterTurns,
                                                child: FittedBox(
                                                  fit: BoxFit.fill,
                                                  child: SizedBox(
                                                    width:
                                                        c.contentRect.width /
                                                        c.contentScale,
                                                    height:
                                                        c.contentRect.height /
                                                        c.contentScale,
                                                    child: c.groupFrame ? _groupFrame(c) : _keepCardBody(c)
                                                        ? _card(c)
                                                        : _overviewCard(c),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    for (final o in d.pluginObjects.where(
                                      (o) => o.rect.overlaps(stage),
                                    ))
                                      _pluginObject(
                                        o,
                                        stage,
                                        _enabledPlugins.contains(o.pluginId),
                                      ),
                                    for (final preview in [false, true])
                                      Positioned.fill(
                                        child: IgnorePointer(
                                          child: ValueListenableBuilder<int>(
                                            valueListenable: preview
                                                ? _stroke.prefixRevision
                                                : _scene,
                                            builder: (_, _, _) {
                                              final ink = _InkScene.visible(
                                                d,
                                                preview ? _stroke.prefix : d.inkIn(stage),
                                                stage,
                                                _inlinePDF,
                                                _dark,
                                              );
                                              final tail = preview
                                                  ? 0
                                                  : ink.length ~/ 64 * 64;
                                              final history = ink
                                                  .take(tail)
                                                  .toList();
                                              Rect? historyBounds;
                                              for (final (stroke, _)
                                                  in history) {
                                                historyBounds =
                                                    historyBounds
                                                        ?.expandToInclude(
                                                          stroke.bounds,
                                                        ) ??
                                                    stroke.bounds;
                                              }
                                              final area = historyBounds
                                                  ?.inflate(1)
                                                  .intersect(stage);
                                              return Stack(
                                                fit: StackFit.expand,
                                                children: [
                                                  if (area != null &&
                                                      !area.isEmpty)
                                                    Positioned.fromRect(
                                                      rect: area.shift(
                                                        -stage.topLeft,
                                                      ),
                                                      child: RepaintBoundary(
                                                        child: CustomPaint(
                                                          isComplex: true,
                                                          painter: _InkScene(
                                                            history,
                                                            area,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  RepaintBoundary(
                                                    child: CustomPaint(
                                                      painter: _InkScene(
                                                        tail == 0
                                                            ? ink
                                                            : ink.sublist(tail),
                                                        stage,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              );
                                            },
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            Positioned.fill(
                              child: IgnorePointer(
                                child: RepaintBoundary(
                                  child: CustomPaint(
                                    painter: _InkTail(
                                      document: d,
                                      points: () =>
                                          _stroke.shapePreview ??
                                          (_stroke.predicted.isEmpty
                                              ? _stroke.points
                                              : [
                                                  ..._stroke.points.skip(_stroke.prefixEnd),
                                                  ..._stroke.predicted,
                                                ]),
                                      start: () =>
                                          _stroke.predicted.isEmpty ? _stroke.prefixEnd : 0,
                                      color: () =>
                                          _dark &&
                                              !studyOnPrintedPage(
                                                d.cards
                                                    .where(
                                                      (c) => c.id == _stroke.anchor,
                                                    )
                                                    .firstOrNull
                                                    ?.type,
                                              )
                                          ? inkOnDark(
                                              _stroke.gestureColor,
                                              _palette.tool == StudyTool.highlighter
                                                  ? 'highlighter'
                                                  : 'pen',
                                            )
                                          : _stroke.gestureColor,
                                      width: () => _stroke.gestureWidth,
                                      brush: () => _stroke.gestureBrush,
                                      darkPaper: () =>
                                          _dark &&
                                          !studyOnPrintedPage(
                                            d.cards
                                                .where((c) => c.id == _stroke.anchor)
                                                .firstOrNull
                                                ?.type,
                                          ),
                                      tool: () => _palette.tool,
                                      repaint: Listenable.merge([
                                        _stroke.live,
                                        _scene,
                                        _view.revision,
                                      ]),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            key: const ValueKey('study-feedback'),
                            painter: _InteractionFeedback(
                              this,
                              Listenable.merge([_cursor, _scene, _view.revision]),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned.fill(child: CanvasTraceOverlay(traces: _canvasTraces, document: d, camera: _view.revision)),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            key: const ValueKey('study-evidence'),
                            painter: _EvidencePainter(this),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (Platform.isMacOS)
              const Positioned(
                top: 0,
                left: 80,
                right: 0,
                height: 22,
                child: DragToMoveArea(child: SizedBox.expand()),
              ),
            _assetDropTarget(),
            _dropOutline(),
            if (_draftReview.busy) const Positioned.fill(child: AbsorbPointer(child: SizedBox.expand())),
            Positioned.fill(child: _ghosts(d)),
            _HoldCue(at: _contacts.holdCue),
            _DockGroup(
              topInset: _topBarsBottom + 8,
              children: [
                _penDock(),
              ],
            ),
            if (_palette.tool != StudyTool.pan &&
                (_palette.tool == StudyTool.select ||
                    _palette.tool == StudyTool.region ||
                    (_selected.wholeCardSelected && _stroke.drawingPointer == null)))
              _rotationHandle(),
            _cardLinkPreview(d),
            if (_edges.editing != null && _palette.tool == StudyTool.select)
              _connectionControls(d),
            StudyCanvasTopBar(
              width: _view.size.width,
              barKey: _chromeLayout.topBarKey,
              toolsKey: _chromeLayout.toolbarKey,
              navigationKey: _chromeLayout.moduleKey,
              navigationActions: _navigationActions(),
              toolbarActions: [
                if (_view.size.width >= 1080 && widget.onSelectTab != null)
                  CanvasPageTabs(api: widget.api, id: widget.host.id, select: widget.onSelectTab!, expanded: true),
                ..._toolbarActions(),
              ],
              menu: _canvasMenu(),
              assistant: _assistantCapsule(),
            ),
            if (_captureSession.drag != null && !_captureSession.rendering) _newAsideDropTarget(),
            if (!_chromeLayout.selectionToolbarDocked) _selectionToolbar(),
            _shelf(),
            if (_showZoomControls)
              Positioned(
                right: studyZoomInset,
                bottom: studyZoomInset,
                child: GlassSurface(
                  key: _chromeLayout.zoomKey,
                  radius: Corners.full,
                  padding: const EdgeInsets.symmetric(horizontal: Space.xxs),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: l10n.studyZoomOut,
                        style: _canvasToolFeedback(context),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _zoomBy(1 / 1.2),
                        icon: const Icon(Icons.remove_rounded, size: 18),
                      ),
                      ValueListenableBuilder<int>(
                        valueListenable: _view.revision,
                        builder: (_, value, child) => SizedBox(
                          width: 44,
                          child: Text(
                            '${(d.zoom * 100).round()}%',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.studyZoomIn,
                        style: _canvasToolFeedback(context),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _zoomBy(1.2),
                        icon: const Icon(Icons.add_rounded, size: 18),
                      ),
                      IconButton(
                        tooltip: l10n.studyFit,
                        style: _canvasToolFeedback(context),
                        visualDensity: VisualDensity.compact,
                        onPressed: _fit,
                        icon: const Icon(Icons.fit_screen_outlined, size: 18),
                      ),
                    ],
                  ),
                ),
              ),
            _conversationArchive(),
          ],
        ),
      ),
    );
  }
}
