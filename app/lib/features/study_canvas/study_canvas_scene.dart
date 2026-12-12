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
    final dense = studyDenseScene(d);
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
                child: _canvas(d, dense),
                builder: (context, pinching, canvas) => GlassBackdropScope(
                  enabled:
                      defaultTargetPlatform != TargetPlatform.android ||
                      (!_writing && !pinching && !dense),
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
    bool dense,
  ) {
    final view = _visibleWorld;
    final cardStage = _visibility.layout(view, d.zoom);
    final budget = CanvasRasterBudget(
      defaultTargetPlatform,
      MediaQuery.devicePixelRatioOf(context),
    );
    final denseScene = budget.enabled && dense;
    final stage = _visibility.stageFor(view, d.zoom, dense: denseScene, pinching: _pdfPinching);

    // Hardware video stays on its own texture while playing.
    final cachedInkScene = denseScene && d.inkPointCount >= 200000;
    // Overview thumbnails are already lighter than an additional stage bitmap.
    final freezeWorld =
        denseScene &&
        !_visibility.overview &&
        widget._player?.playing != true &&
        !_localVideoKeys.values.any((k) => k.currentState?.isPlaying == true);
    final previewRatio = budget.previewRatio(stage.size, _visibility.stageZoom);
    return _cameraTransform(
      d,
      stage,
      _PinchWorldPreview(
        enabled: freezeWorld,
        pinching: _pinching,
        panning: _tool == StudyTool.pan ? _contacts.panning : null,
        ratio: previewRatio,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            ..._worldLinks(d, stage),
            for (final c in _mountedCards(d, cardStage))
              if (!_visibility.showCard(c) &&
                  !_runningAside(c) &&
                  c.id != _activeLocalVideo &&
                  c != _textCard)
                _placedCard(c, stage, overviewCard(c), overview: true)
              else
                _placedCard(
                  c,
                  stage,
                  freezeWorld || cachedInkScene
                      ? richCard(c)
                      : _cardPreview(c, richCard(c), budget),
                  overview: false,
                ),
            for (final o in d.pluginsIn(stage))
              _pluginObject(o, stage, _enabledPlugins.contains(o.pluginId)),
            for (final preview in [false, true]) _worldInk(d, stage, budget, preview: preview),
          ],
        ),
      ),
    );
  }

  Widget _cameraTransform(StudyDocument d, Rect stage, Widget world) {
    return Positioned.fromRect(
      rect: Offset.zero & stage.size,
      child: AnimatedBuilder(
        animation: _camera,
        builder: (_, child) => Transform(
          alignment: Alignment.topLeft,
          transform: Matrix4.identity()
            ..translateByDouble(
              d.camera.dx + stage.left * d.zoom,
              d.camera.dy + stage.top * d.zoom,
              0,
              1,
            )
            ..scaleByDouble(d.zoom, d.zoom, 1, 1),
          child: child,
        ),
        child: world,
      ),
    );
  }

  Iterable<StudyCard> _mountedCards(StudyDocument d, Rect area) {
    // The original bounds stay fixed during the preview. Keep the whole
    // selection mounted so a drag can bring a group member back into view.
    final retained = [
      ...?_transformSession?.cardIds,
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
    return [
      for (final c in d.cardsIn(area, include: retained))
        if (c.onCanvas && d.visible(c.layer)) c,
      if (_newText) _textCard!,
    ];
  }

  Widget _cardPreview(StudyCard c, Widget child, CanvasRasterBudget budget) {
    if (!budget.enabled || !(const {'text', 'pdf', 'pdfdoc', 'conversation'}.contains(c.type))) {
      return child;
    }
    final size = c.contentRect.size / c.contentScale;
    // A zoomed-out card needs only its on-screen resolution. Freeze the
    // raster scale for the gesture so each pointer sample can reuse it.
    final ratio =
        budget.pixelRatio * math.min(1.0, (_contacts.pinchZoom ?? document!.zoom) * c.contentScale);
    final capture = c.visualBounds.overlaps(_visibleWorld) && budget.reserveCard(size, ratio);
    return ValueListenableBuilder<bool>(
      valueListenable: _pinching,
      child: child,
      builder: (_, pinching, body) =>
          _PinchCardPreview(active: capture && pinching, pixelRatio: ratio, child: body!),
    );
  }

  Widget _placedCard(StudyCard c, Rect stage, Widget child, {required bool overview}) {
    final session = _transformSession;
    final frame = overview ? c.rect : c.visualBounds;
    return Positioned.fromRect(
      key: ValueKey('study-frame/${c.id}'),
      rect: frame.shift(-stage.topLeft),
      child: TransientTransformLayer(
        session: session?.cardIds.contains(c.id) == true ? session : null,
        origin: frame.topLeft,
        card: true,
        child: KeyedSubtree(
          key: ValueKey('study-card/${c.id}'),
          child: overview ? child : _rotatedCard(c, child),
        ),
      ),
    );
  }

  Widget _rotatedCard(StudyCard c, Widget child) => OverflowBox(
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
              child: child,
            ),
          ),
        ),
      ),
    ),
  );

  List<Widget> _worldLinks(StudyDocument d, Rect stage) {
    final edges = _transform.drag?.operation == DragOperation.copy ? null : _transformSession;
    return [
      Positioned.fill(
        child: AnimatedBuilder(
          animation: _links,
          builder: (_, _) => _ConnectionSurface(
            hoverEnabled: _tool == StudyTool.select && _links.draggingId == null,
            painter: _ConnectionPainter(
              d,
              stage,
              d.derivedCards.isEmpty ? null : _scene,
              chrome,
              _editingConnectionId,
              _edgePanel == _EdgePanel.label,
              _links.draggingId,
              excluded: edges,
            ),
          ),
        ),
      ),
      if (edges != null && (edges.links.isNotEmpty || edges.derived.isNotEmpty))
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _ConnectionPainter(
                  d,
                  stage,
                  edges,
                  chrome,
                  _editingConnectionId,
                  _edgePanel == _EdgePanel.label,
                  _links.draggingId,
                  moving: edges,
                ),
              ),
            ),
          ),
        ),
    ];
  }

  Widget _worldInk(
    StudyDocument d,
    Rect stage,
    CanvasRasterBudget budget, {
    required bool preview,
  }) => Positioned.fill(
    child: IgnorePointer(
      child: ValueListenableBuilder<int>(
        valueListenable: preview ? _inkGesture.prefixRevision : _scene,
        builder: (_, _, _) {
          final session = _transformSession;
          final ink = _InkScene.visible(
            d,
            preview
                ? _inkGesture.prefix.where((s) => s.bounds.overlaps(stage))
                : d.inkIn(stage, include: session?.strokeIds ?? const []),
            _inlinePDF,
            _dark,
          );
          if (ink.isEmpty) return const SizedBox.shrink();
          if (!preview && session != null && session.originalInk.isNotEmpty) {
            return _InkScene.dragging(ink, stage, session, _visibility.pictures);
          }
          return _inkLayers(d, stage, ink, budget, preview: preview);
        },
      ),
    ),
  );

  Widget _inkLayers(
    StudyDocument d,
    Rect stage,
    List<(StudyStroke, bool)> ink,
    CanvasRasterBudget budget, {
    required bool preview,
  }) {
    final tail = ink.length ~/ 64 * 64;
    final history = ink.take(tail).toList();
    Rect? historyBounds;
    for (final (stroke, _) in history) {
      historyBounds = historyBounds?.expandToInclude(stroke.bounds) ?? stroke.bounds;
    }
    final area = historyBounds?.inflate(1).intersect(stage);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (area != null && !area.isEmpty)
          Positioned.fromRect(
            rect: area.shift(-stage.topLeft),
            child: _StoredInkLayer(
              painter: _InkScene(history, area, _visibility.pictures),
              cache:
                  !_visibility.overview &&
                  budget.fullResolutionInk(area.size, d.zoom, preview: preview) &&
                  (preview ? history.length >= 64 : d.inkPointCount >= 50000),
              pixelRatio: budget.pixelRatio * d.zoom,
            ),
          ),
        RepaintBoundary(
          child: CustomPaint(
            painter: _InkScene(tail == 0 ? ink : ink.sublist(tail), stage, _visibility.pictures),
          ),
        ),
      ],
    );
  }

  Widget _canvas(StudyDocument d, bool dense) => RepaintBoundary(
    key: _inputSurface,
    child: ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          _paperInput(d, _paperLayers(d, dense)),
          if (widget.standalone)
            ValueListenableBuilder(
              valueListenable: _transform.controls,
              builder: (_, _, _) =>
                  !_newText &&
                      d.cards.isEmpty &&
                      d.strokes.isEmpty &&
                      d.pluginObjects.isEmpty &&
                      d.connections.isEmpty &&
                      _activeDeskDraft == null
                  ? Center(
                      child: IgnorePointer(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: Space.xxl),
                          child: Text(
                            switch (defaultTargetPlatform) {
                              TargetPlatform.android ||
                              TargetPlatform.iOS ||
                              TargetPlatform.fuchsia => l10n.emptyCanvasMobileHint,
                              _ => l10n.emptyCanvasHint,
                            },
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          if (Platform.isMacOS)
            const Positioned(top: 0, left: 0, right: 0, height: 22, child: _MacWindowDragStrip()),
          if (!widget.standalone) _assetDropTarget(),
          _dropOutline(),
          if (_activeDeskDraft case final draft?) _deskOverlay(draft, d),
          if (_deskReading.isNotEmpty) _deskReadingOverlay(d),
          _HoldCue(at: _contacts.holdCue),
          _editingControls(d),
          if (!_selectionToolbarDocked) _selectionToolbar(),
          if (!widget.standalone) _shelf(),
          if (_showZoomControls) _zoomControls(d),
        ],
      ),
    ),
  );

  // Keep chrome in this build only. The workspace is rebuilt on theme, document
  // or settings changes. Moving the selection alone never alters tool buttons.
  Widget _editingControls(StudyDocument d) {
    StudyTool? tool;
    late Widget palette, bars;
    StudyCard? selected;
    Widget? actions;
    return ValueListenableBuilder(
      valueListenable: _transform.controls,
      builder: (_, _, _) {
        if (tool != _tool) {
          palette = _DockGroup(topInset: _topBarsBottom + 8, children: [_penDock()]);
          bars = _fixedTopBars();
          tool = _tool;
        }
        // Retain the existing menu through a translation, but do not
        // create one on first contact. Editing content rebuilds this scope.
        final direct = _tool == StudyTool.select || _tool == StudyTool.region;
        final card = direct && !_selectionReady ? _singleFrameCard : null;
        if (card != selected) {
          selected = card;
          actions = null;
        }
        if (card != null && _transformSession == null) {
          actions ??= _cardSelectionBar(card);
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            palette,
            if (_tool != StudyTool.pan &&
                (direct || (_wholeCardSelected && _drawingPointer == null)))
              _transformFrame(actions),
            if (_singleFrameCard case final target? when !_snapshotting)
              _overviewActions(d, target),
            _cardLinkPreview(d),
            if (_editingConnectionId != null && _tool == StudyTool.select) _connectionControls(d),
            bars,
          ],
        );
      },
    );
  }

  // Only the paper's hit-test path can start a drawing gesture.
  Widget _paperInput(StudyDocument d, Widget child) =>
      NotificationListener<ScrollStartNotification>(
        onNotification: _contacts.observeScroll,
        child: Listener(
          key: const ValueKey('study-input'),
          behavior: HitTestBehavior.translucent,
          onPointerHover: (e) {
            _contacts.hover(e);
            if (_onPdf(e.position)) {
              _clearPaperCursor();
              return;
            }
            if (_tool == StudyTool.eraser || e.kind == PointerDeviceKind.invertedStylus) {
              _updateEraserCursor(e.localPosition);
            }
          },
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: _up,
          onPointerSignal: _scroll,
          onPointerPanZoomStart: (e) {
            if (_contacts.active || _overControls(e.position, includePdf: false)) return;
            _motion.interrupt();
            _contacts.beginTrackpad(
              e,
              d.camera,
              d.zoom,
              reading: _tool != StudyTool.pan && _overReader(e.localPosition),
            );
          },
          onPointerPanZoomUpdate: (e) {
            final target = _contacts.trackpad;
            if (target == null) return;
            if (e.scale != 1) _contacts.claim(CanvasGesture.cameraPinch);
            if (_contacts.role == CanvasGesture.contentReading) return;
            _motion.anchor(d, target.$1, e.localPosition + e.pan, target.$2 * e.scale);
          },
          onPointerPanZoomEnd: (_) {
            if (_contacts.trackpad != null) _contacts.reset();
          },
          child: MouseRegion(
            onExit: (_) {
              _eraserCursor = null;
              _cursor.value++;
            },
            child: child,
          ),
        ),
      );

  Widget _retainedWorld(StudyDocument d, bool dense) {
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
      return _canvasWorld(
        d,
        (card) {
          final title = _cardHeader(card);
          final size = (14 / d.zoom).clamp(18.0, 100.0);
          final selected = _selection.contains(card.id);
          final key = (card, title, size, selected);
          return faces[key] = previous[key] ?? _overviewCard(card, title, size, selected);
        },
        (card) => readers[card] = previousReaders[card] ?? _card(card),
        dense,
      );
    }

    return ValueListenableBuilder<int>(valueListenable: _visibility.revision, builder: buildWorld);
  }

  Widget _paperLayers(StudyDocument d, bool dense) {
    Widget overlay(CustomPainter painter, [String? key]) => IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(key: key == null ? null : ValueKey(key), painter: painter),
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          key: _capture,
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              RepaintBoundary(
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
              _retainedWorld(d, dense),
              overlay(
                _InkTail(
                  document: d,
                  gesture: _inkGesture,
                  prediction: () => _predicted,
                  shape: () => _shapePreview,
                  dark: _dark,
                  repaint: Listenable.merge([_live, _camera]),
                ),
              ),
            ],
          ),
        ),
        overlay(
          _InteractionFeedback(this, Listenable.merge([_cursor, _scene, _camera])),
          'study-feedback',
        ),
        overlay(_EvidencePainter(this), 'study-evidence'),
      ],
    );
  }

  Widget _zoomControls(StudyDocument d) => Positioned(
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
                    ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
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
  );
}
