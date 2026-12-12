part of 'study_canvas.dart';

extension _CanvasScene on StudyCanvasState {
  Widget _buildWorkspace(BuildContext context) {
    if (_storage.loadError != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('画布打开失败：${_storage.loadError}'),
            TextButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      );
    }
    final d = document;
    if (d == null) return const Center(child: CircularProgressIndicator());
    _denseAndroidScene =
        defaultTargetPlatform == TargetPlatform.android && studyDenseScene(d);
    for (final card in d.derivedCards) {
      if (card.derivedAsideCard &&
          card.collapsed &&
          card.unfoldedLayoutWidth == null) {
        _fitFoldedAside(card);
      }
    }
    _enabledPlugins = _activePlugins();
    _hasCanvasTools = _canvasToolContributions(context).isNotEmpty;
    return LayoutBuilder(
      builder: (_, size) {
        final previousViewport = _viewport;
        _motion.viewport = Size(size.maxWidth, size.maxHeight);
        _measureSelectionControls();
        _selectionToolbarDocked =
            !_snapshotting &&
            !_selectionDragging &&
            _transform.transformSession == null &&
            _selectionReady &&
            _tool == StudyTool.region &&
            _selectionBounds != null &&
            _selectionMenuRect() == null;
        if (_selectionToolbarDocked) {
          _motion.viewport = Size(
            size.maxWidth,
            math.max(0, size.maxHeight - 56),
          );
        }
        if (_viewport != previousViewport) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_touchExternalDesk());
          });
        }
        final reader = _focusedMaterial;
        final previousReader = _returnToMaterial;
        final canvas = Column(
          children: [
            Expanded(
              child: ValueListenableBuilder<bool>(
                valueListenable: _pinching,
                child: _canvas(d),
                builder: (context, pinching, canvas) => GlassBackdropScope(
                  enabled:
                      defaultTargetPlatform != TargetPlatform.android ||
                      (!_writing && !pinching && !_denseAndroidScene),
                  child: canvas!,
                ),
              ),
            ),
            if (_selectionToolbarDocked)
              SizedBox(height: 56, child: _selectionToolbar(docked: true)),
          ],
        );
        final overlay = widget.fullscreen
            ? widget.video
            : reader != null
            ? _materialReader(reader)
            : null;
        return Stack(
          fit: StackFit.expand,
          children: [
            TickerMode(
              enabled: overlay == null,
              child: ExcludeFocus(
                excluding: overlay != null,
                child: Offstage(
                  offstage: overlay != null,
                  child: PlatformDropTarget(
                    enable:
                        overlay == null &&
                        !_importing &&
                        ModalRoute.isCurrentOf(context) == true,
                    onDragDone: (details) {
                      final files = details.files
                          .whereType<DropItemFile>()
                          .toList();
                      if (files.isNotEmpty) {
                        unawaited(
                          _importDroppedFiles(
                            files,
                            _world(details.localPosition),
                          ),
                        );
                      }
                    },
                    child: canvas,
                  ),
                ),
              ),
            ),
            if (previousReader != null)
              TickerMode(
                enabled: false,
                child: ExcludeFocus(
                  child: Offstage(
                    offstage: true,
                    child: _materialReader(previousReader),
                  ),
                ),
              ),
            if (overlay != null)
              if (Platform.isMacOS && !widget.fullscreen)
                ColoredBox(
                  color: Theme.of(context).colorScheme.surface,
                  child: Column(
                    children: [
                      SizedBox(
                        height: _topBarsInset,
                        child: const _MacWindowDragStrip(),
                      ),
                      Expanded(child: overlay),
                    ],
                  ),
                )
              else
                overlay,
            if (!widget.fullscreen) _CanvasDrawer(key: _drawerKey, owner: this),
          ],
        );
      },
    );
  }

  bool _runningAside(StudyCard card) =>
      card.canvasAside &&
      _conversationKeys[card.id]?.currentState?.busy == true;

  Widget _overviewCard(
    StudyCard card,
    String title,
    double labelSize,
    bool selected,
  ) {
    return Transform.rotate(
      angle: card.rotation,
      child: RotatedBox(
        quarterTurns: card.quarterTurns,
        child: GestureDetector(
          key: ValueKey('study-overview/${card.id}'),
          behavior: HitTestBehavior.opaque,
          onTapUp: _tool != StudyTool.select
              ? null
              : (details) {
                  if (details.kind == PointerDeviceKind.stylus ||
                      details.kind == PointerDeviceKind.invertedStylus) {
                    return;
                  }
                  _update(() {
                    _selection
                      ..clear()
                      ..add(card.id);
                    _detail.clear();
                    _selectionReady = false;
                    _regionSelection = _selectionBounds = null;
                    _selectionPolygon = [];
                  });
                },
          onDoubleTap: _ink || _tool == StudyTool.eraser
              ? null
              : () => _centerCard(card),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: chrome.paper,
              borderRadius: BorderRadius.circular(Corners.lg),
              border: Border.all(color: selected ? chrome.accent : chrome.line),
            ),
            child: Center(
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontSize: labelSize),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _canvasWorld(
    StudyDocument d,
    Widget Function(StudyCard) overviewCard,
    Widget Function(StudyCard) richCard,
  ) {
    final view = _visibleWorld;
    final cardStage = _visibility.layout(view, d.zoom);
    final retained = [
      for (final entry in _conversationKeys.entries)
        if (entry.value.currentState?.busy == true) entry.key,
      if (_textCard != null && !_newText) _textCard!.id,
    ];
    _cardHeaderActions.removeWhere((id, _) => d.cardById(id) == null);
    _pdfBodies.removeWhere((id, _) => d.cardById(id) == null);
    _videoRates.removeWhere((id, _) => d.cardById(id) == null);
    _localVideoKeys.removeWhere((id, _) => d.cardById(id) == null);
    _documentReaders.removeWhere((id, _) => d.cardById(id) == null);
    _localVideoTimes.removeWhere((id, _) => d.cardById(id) == null);
    final denseScene = _denseAndroidScene;
    final cachedStage = _motion.stage;
    final compactStage = denseScene || _visibility.overview;
    final retainStage =
        compactStage &&
        cachedStage != null &&
        cachedStage.contains(view.topLeft) &&
        cachedStage.contains(view.bottomRight) &&
        (_pdfPinching ||
            (d.zoom >= _motion.stageZoom * .72 &&
                d.zoom <= _motion.stageZoom * 1.45));
    final stage = retainStage
        ? cachedStage
        : view.inflate(
            math.max(_viewport.width, _viewport.height) /
                d.zoom *
                (compactStage ? .35 : 1),
          );
    if (!retainStage) _motion.stageZoom = d.zoom;
    _motion.stage = stage;
    // Budget the temporary textures together. Very large or offscreen cards
    // stay live. Video textures stay attached to their own compositor.
    var remainingPixels = 6 * 1024 * 1024.0;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    // A dense, paused scene can be sampled once at display resolution.
    // Keep the original live tree mounted for text focus and scroll state.
    // Hardware video stays on its own texture while playing.
    final cachedInkScene = denseScene && d.inkPointCount >= 200000;
    // Overview cards are already lightweight. Rasterizing their whole stage
    // on every culling boundary costs more than compositing retained layers.
    final freezeWorld =
        denseScene &&
        !_visibility.overview &&
        widget._player?.playing != true &&
        !_localVideoKeys.values.any((k) => k.currentState?.isPlaying == true);
    final worldRatio = math.min(
      pixelRatio * (denseScene ? _motion.stageZoom : d.zoom),
      math.min(
        3072 / stage.longestSide,
        math.sqrt(6 * 1024 * 1024 / (stage.width * stage.height)),
      ),
    );
    // Keep the recorded ink sharp. The temporary gesture texture can be
    // smaller, since the live layers reappear as soon as the gesture ends.
    final previewRatio = math.min(
      worldRatio,
      math.sqrt(1.25 * 1024 * 1024 / (stage.width * stage.height)),
    );
    Widget cardContents(StudyCard c) {
      if (freezeWorld && c.readerCard) return richCard(c);
      final child = _card(c);
      if (freezeWorld ||
          cachedInkScene ||
          defaultTargetPlatform != TargetPlatform.android ||
          !(const {'text', 'pdf', 'pdfdoc', 'conversation'}.contains(c.type))) {
        return child;
      }
      final size = c.contentRect.size / c.contentScale;
      // A zoomed-out card needs only its on-screen resolution. Freeze the
      // raster scale for the gesture so each pointer sample can reuse it.
      final ratio =
          pixelRatio *
          math.min(1.0, (_contacts.pinchZoom ?? d.zoom) * c.contentScale);
      final pixels = size.width * size.height * ratio * ratio;
      final capture =
          c.visualBounds.overlaps(view) &&
          pixels <= remainingPixels &&
          size.longestSide * ratio <= 4096;
      if (capture) remainingPixels -= pixels;
      return ValueListenableBuilder<bool>(
        valueListenable: _pinching,
        child: child,
        builder: (_, pinching, body) => _PinchCardPreview(
          active: capture && pinching,
          pixelRatio: ratio,
          child: body!,
        ),
      );
    }

    final session = _transform.transformSession;
    Widget placed(StudyCard c, Rect frame, Widget child) => Positioned.fromRect(
      key: ValueKey('study-frame/${c.id}'),
      rect: frame.shift(-stage.topLeft),
      child: TransientTransformLayer(
        session: session?.cardIds.contains(c.id) == true ? session : null,
        origin: frame.topLeft,
        card: true,
        child: KeyedSubtree(key: ValueKey('study-card/${c.id}'), child: child),
      ),
    );

    return Positioned(
      left: 0,
      top: 0,
      width: stage.width,
      height: stage.height,
      child: AnimatedBuilder(
        animation: _camera,
        builder: (_, child) => Transform(
          alignment: Alignment.topLeft,
          transform: Matrix4.identity()
            ..translate(
              d.camera.dx + stage.left * d.zoom,
              d.camera.dy + stage.top * d.zoom,
            )
            ..scale(d.zoom),
          child: child,
        ),
        child: _PinchWorldPreview(
          enabled: freezeWorld,
          pinching: _pinching,
          panning: _tool == StudyTool.pan ? _gesturing : null,
          ratio: previewRatio,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: _ConnectionSurface(
                  hoverEnabled:
                      _tool == StudyTool.select &&
                      _draggingConnectionId == null,
                  painter: _ConnectionPainter(
                    d,
                    stage,
                    _scene,
                    chrome,
                    _editingConnectionId,
                    _edgePanel == _EdgePanel.label,
                    _draggingConnectionId,
                    excluded: session,
                  ),
                ),
              ),
              if (session != null && (session.links.isNotEmpty || session.derived.isNotEmpty))
                Positioned.fill(
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _ConnectionPainter(
                          d, stage, session, chrome, _editingConnectionId,
                          _edgePanel == _EdgePanel.label, _draggingConnectionId,
                          moving: session,
                        ),
                      ),
                    ),
                  ),
                ),
              for (final c in [...d.cardsIn(cardStage, include: retained), if (_newText) _textCard!].where(
                (a) =>
                    a.onCanvas &&
                    d.visible(a.layer) &&
                    (_runningAside(a) ||
                        a == _textCard ||
                        a.visualBounds.overlaps(cardStage)),
              ))
                if (!_visibility.showsDetail(c.visualBounds) &&
                    !_runningAside(c) &&
                    c.id != _activeLocalVideo &&
                    c != _textCard)
                  placed(c, c.rect, overviewCard(c))
                else
                  placed(c, c.visualBounds, OverflowBox(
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
                                width: c.contentRect.width / c.contentScale,
                                height: c.contentRect.height / c.contentScale,
                                child: cardContents(c),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              for (final o in d.pluginsIn(stage))
                _pluginObject(o, stage, _enabledPlugins.contains(o.pluginId)),
              for (final preview in [false, true])
                Positioned.fill(
                  child: IgnorePointer(
                    child: ValueListenableBuilder<int>(
                      valueListenable: preview
                          ? _inkGesture.prefixRevision
                          : _scene,
                      builder: (_, __, ___) {
                        final ink = _InkScene.visible(
                          d,
                          preview ? _inkGesture.prefix : d.inkIn(stage),
                          stage,
                          _inlinePDF,
                          _dark,
                        );
                        if (ink.isEmpty) return const SizedBox.shrink();
                        if (!preview && session != null && session.originalInk.isNotEmpty) {
                          return _InkScene.dragging(ink, stage, session);
                        }
                        final tail = ink.length ~/ 64 * 64;
                        final history = ink.take(tail).toList();
                        Rect? historyBounds;
                        for (final (stroke, _) in history) {
                          historyBounds =
                              historyBounds?.expandToInclude(stroke.bounds) ??
                              stroke.bounds;
                        }
                        final area = historyBounds?.inflate(1).intersect(stage);
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            if (area != null && !area.isEmpty)
                              Positioned.fromRect(
                                rect: area.shift(-stage.topLeft),
                                child: _StoredInkLayer(
                                  painter: _InkScene(history, area),
                                  cache:
                                      !_visibility.overview &&
                                      defaultTargetPlatform ==
                                          TargetPlatform.android &&
                                      (preview
                                          ? history.length >= 64
                                          : d.inkPointCount >= 50000),
                                  pixelRatio: worldRatio,
                                ),
                              ),
                            RepaintBoundary(
                              child: CustomPaint(
                                painter: _InkScene(
                                  tail == 0 ? ink : ink.sublist(tail),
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
    );
  }

  Widget _canvas(StudyDocument d) {
    // A pan moves existing overview cards. Keep their faces across camera
    // layouts, and release cards as soon as they leave the mounted stage.
    // A workspace rebuild (including theme or locale changes) starts fresh.
    var faces = <(StudyCard, String, double, bool), Widget>{};
    var readers = <StudyCard, Widget>{};
    Widget buildWorld(BuildContext context, int revision, Widget? child) {
      final previous = faces;
      final previousReaders = readers;
      readers = {};
      faces = {};
      return _canvasWorld(d, (card) {
        final title = _cardHeader(card);
        final size = (14 / d.zoom).clamp(18.0, 100.0);
        final selected = _selection.contains(card.id);
        final key = (card, title, size, selected);
        return faces[key] =
            previous[key] ??
            _overviewCard(card, title, size, selected);
      }, (card) => readers[card] = previousReaders[card] ?? _card(card));
    }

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
                if (_onPdf(e.position)) {
                  _clearPaperCursor();
                  return;
                }
                if (_tool == StudyTool.eraser ||
                    e.kind == PointerDeviceKind.invertedStylus)
                  _updateEraserCursor(e.localPosition);
              },
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _up,
              onPointerSignal: _scroll,
              onPointerPanZoomStart: (e) {
                if (_cardLinkDrag != null ||
                    _drawingPointer != null ||
                    _erasing ||
                    _overControls(e.position, includePdf: false))
                  return;
                _contacts.trackpadReading =
                    _tool != StudyTool.pan && _overReader(e.localPosition);
                _motion.interrupt();
                _contacts.pinchZoom = d.zoom;
                _contacts.pinchWorld = _world(e.localPosition);
                _contacts.panCamera = d.camera;
              },
              onPointerPanZoomUpdate: (e) {
                if (_contacts.pinchWorld == null ||
                    _contacts.pinchZoom == null ||
                    _contacts.panCamera == null)
                  return;
                if (e.scale != 1) _contacts.trackpadReading = false;
                if (_contacts.trackpadReading) return;
                _motion.anchor(
                  d, _contacts.pinchWorld!, e.localPosition + e.pan,
                  _contacts.pinchZoom! * e.scale,
                );
              },
              onPointerPanZoomEnd: (_) {
                _contacts.pinchWorld = null;
                _contacts.panCamera = null;
              },
              child: MouseRegion(
                onExit: (_) {
                  _eraserCursor = null;
                  _cursor.value++;
                },
                child: Stack(
                  fit: StackFit.expand,
                  clipBehavior: Clip.hardEdge,
                  children: [
                    Positioned.fill(
                      child: RepaintBoundary(
                        key: _capture,
                        child: Stack(
                          fit: StackFit.expand,
                          clipBehavior: Clip.none,
                          children: [
                            Positioned.fill(
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  painter: _Paper(
                                    document: d,
                                    repaint: _camera,
                                    style: _paperStyle,
                                    color: _paperColor,
                                    scheme: Theme.of(context).colorScheme,
                                  ),
                                ),
                              ),
                            ),
                            // Camera changes transform an already laid-out world. Media widgets and
                            // recorded ink are retained until the visible area leaves this bounded stage.
                            ValueListenableBuilder<int>(
                              valueListenable: _worldLayout,
                              builder: buildWorld,
                            ),
                            Positioned.fill(
                              child: IgnorePointer(
                                child: RepaintBoundary(
                                  child: CustomPaint(
                                    painter: _InkTail(
                                      document: d,
                                      points: () =>
                                          _shapePreview ??
                                          (_predicted.isEmpty
                                              ? _inkGesture.points
                                              : [
                                                  ..._inkGesture.points.skip(
                                                    _inkGesture.prefixEnd,
                                                  ),
                                                  ..._predicted,
                                                ]),
                                      start: () => _predicted.isEmpty
                                          ? _inkGesture.prefixEnd
                                          : 0,
                                      color: () =>
                                          _dark &&
                                              !studyOnPrintedPage(
                                                d.cardById(_anchor)?.type,
                                              )
                                          ? inkOnDark(
                                              _gestureColor,
                                              _tool == StudyTool.highlighter
                                                  ? 'highlighter'
                                                  : 'pen',
                                            )
                                          : _gestureColor,
                                      width: () => _gestureWidth,
                                      brush: () => _gestureBrush,
                                      darkPaper: () =>
                                          _dark &&
                                          !studyOnPrintedPage(
                                            d.cardById(_anchor)?.type,
                                          ),
                                      tool: () => _tool,
                                      repaint: Listenable.merge([
                                        _live,
                                        _scene,
                                        _camera,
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
                              Listenable.merge([_cursor, _scene, _camera]),
                            ),
                          ),
                        ),
                      ),
                    ),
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
            if (widget.standalone && !_newText && d.cards.isEmpty &&
                d.strokes.isEmpty && d.pluginObjects.isEmpty && d.connections.isEmpty &&
                _activeDeskDraft == null)
              Center(child: IgnorePointer(child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.xxl),
                child: Text(switch (defaultTargetPlatform) {
                  TargetPlatform.android || TargetPlatform.iOS || TargetPlatform.fuchsia => l10n.emptyCanvasMobileHint,
                  _ => l10n.emptyCanvasHint,
                }, textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ))),
            if (Platform.isMacOS)
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 22,
                child: _MacWindowDragStrip(),
              ),
            if (!widget.standalone) _assetDropTarget(),
            _dropOutline(),
            if (_activeDeskDraft case final draft?) _deskOverlay(draft, d),
            if (_deskReading.isNotEmpty) _deskReadingOverlay(d),
            _HoldCue(at: _contacts.holdCue),
            _DockGroup(topInset: _topBarsBottom + 8, children: [_penDock()]),
            if (_tool != StudyTool.pan &&
                (_tool == StudyTool.select ||
                    _tool == StudyTool.region ||
                    (_wholeCardSelected && _drawingPointer == null)))
              _rotationHandle(),
            if (_singleFrameCard case final card? when !_snapshotting)
              _overviewActions(d, card),
            _cardLinkPreview(d),
            if (_editingConnectionId != null && _tool == StudyTool.select)
              _connectionControls(d),
            _fixedTopBars(),
            if (!_selectionToolbarDocked) _selectionToolbar(),
            if (!widget.standalone) _shelf(),
            if (_showZoomControls)
              Positioned(
                right: studyZoomInset,
                bottom: studyZoomInset,
                child: GlassSurface(
                  key: _zoomKey,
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
                        valueListenable: _camera,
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
          ],
        ),
      ),
    );
  }
}
