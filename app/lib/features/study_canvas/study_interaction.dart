part of 'study_canvas.dart';

enum _QuickStudyAction { handout, outline }

extension _StudyInteraction on StudyCanvasState {
  void _updateEraserCursor(Offset local) {
    _eraser.cursor = local;
    _eraser.cursorRadius = _palette.eraserSize;
    _cursor.value++;
  }

  void _eraseAt(Offset a, Offset b) {
    final d = document!;
    if (_palette.eraserMode == 'stroke') {
      d.eraseWhole(a, b, _palette.eraserSize / d.zoom);
    } else {
      d.erase(a, b, _palette.eraserSize / d.zoom);
    }
  }

  void _beginErase(PointerEvent e, Offset p) {
    document!.checkpoint();
    _startErase(e.localPosition, p);
  }

  void _startErase(Offset local, Offset p) {
    _eraser.active = true;
    if (_selected.ready || _selected.cardIds.isNotEmpty) {
      _update(() {
        _selected.ready = false;
        _selected.cardIds.clear();
      });
    }
    _selected.region = null;
    _selected.detail.clear();
    _contacts.last = p;
    _eraser.lasso.clear();
    if (_palette.eraserMode == 'lasso') {
      _eraser.lasso.add(p);
    } else {
      _eraseAt(p, p);
    }
    _updateEraserCursor(local);
  }

  // Erase is a press-and-hold at touchdown. Once the pen has travelled,
  // endpoint holds belong to shape recognition, even with heavy pressure.
  void _watchPressure(PointerEvent e) {
    if (_eraser.pressureStart != null &&
        (e.localPosition - _eraser.pressureStart!).distance > 6) {
      _eraser.pressureStart = null;
    }
    if (_eraser.pressureStart == null ||
        !_palette.pressureEraser ||
        _stroke.shape != null ||
        e.kind != PointerDeviceKind.stylus ||
        e.pressureMax <= e.pressureMin ||
        _pressure(e) < _palette.pressureThreshold) {
      _eraser.cancelPressureHold();
      _eraser.pressureOrigin = null;
      return;
    }
    if (_eraser.pressureOrigin != null &&
        (e.localPosition - _eraser.pressureOrigin!).distance <= 6) {
      return;
    }
    _eraser.pressureTimer?.cancel();
    _eraser.pressureOrigin = e.localPosition;
    _eraser.pressureKeep = math.max(0, _stroke.points.length - 1);
    final pointer = e.pointer;
    _eraser.pressureTimer = Timer(const Duration(milliseconds: 380), () {
      _eraser.pressureTimer = null;
      if (!mounted || _stroke.drawingPointer != pointer || _eraser.pressureOrigin == null) {
        return;
      }
      final local = _contacts.pointers[pointer];
      if (local == null) return;
      final d = document!;
      _contacts.cancelCardHold();
      _stroke.resetShape();
      d.checkpoint();
      // Keep writing before the hold; remove only the stationary trigger tail.
      if (_eraser.pressureKeep > 1) {
        d.strokes.addAll(
          StudyDocument.chunks(
            StudyStroke(
              id: studyId(),
              layer: d.activeLayer,
              points: _stroke.points.take(_eraser.pressureKeep).toList(),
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
          ),
        );
        d.changed();
      }
      _stroke.points = [];
      _stroke.clearPrefix();
      _stroke.drawingPointer = null;
      _eraser.temporary = true;
      _startErase(local, _world(local));
      _scene.value++;
      _stroke.live.value++;
      unawaited(HapticFeedback.selectionClick());
    });
  }

  void _finishSelection(Offset end) {
    final d = document!, rectangle = Rect.fromPoints(_selected.lasso.first, end);
    final polygon = _selected.lassoRectangle
        ? _rectCorners(rectangle)
        : [..._selected.lasso, if (_selected.lasso.last != end) end];
    if (polygon.length < 3) return;
    final r = _pointsBounds(polygon);
    if (r.width * d.zoom < 5 || r.height * d.zoom < 5) return;
    _selected.groupTransform = false;
    _setRegionSelection(r, polygon);
    _composer.open = false;
    _composer.error = null;
    _composer.allowImages = _hasSelectedImage;
    if (_selected.captureLasso) unawaited(_captureRegionCard());
  }

  void _setRegionSelection(Rect r, List<Offset> polygon, {bool keepCrop = false}) {
    final d = document!;
    _selected.detail.clear();
    if (_selected.kinds.contains(StudySelectionKind.ink)) {
      _selected.detail.strokeIds.addAll(d.strokesInPolygon(polygon));
    }
    _selected.cardIds.clear();
    final loop = Path()..addPolygon(polygon, true);
    for (final c in d.cards.where(
      (c) =>
          c.onCanvas &&
          d.visible(c.layer) &&
          _selected.kinds.contains(studyCardSelectionKind(c)),
    )) {
      if (c.touchesLasso(polygon, loop, r)) _selected.cardIds.add(c.id);
    }
    _setSelectionCrop(r, polygon);
    if (keepCrop || _selected.captureLasso) {
      _selected.cropOnly = true;
      return;
    }
    if (_selected.cardIds.length == 1 && _selected.detail.strokeIds.isEmpty) {
      _selected.detail.clear();
      final card = d.cards.firstWhere((card) => _selected.cardIds.contains(card.id));
      _selected.polygon = card.corners;
      _selected.bounds = _selected.region = card.visualBounds;
      _selected.detail.region = _selected.region;
      _selected.cropOnly = false;
      return;
    }
    _selected.cropOnly = _selected.cardIds.isEmpty && _selected.detail.strokeIds.isEmpty;
    if (_selected.cropOnly) _clearSelection();
  }

  // Keep the attachment and its handles on the same area, even if the lasso
  // intersects only part of a stroke or document.
  void _setSelectionCrop(Rect region, List<Offset> polygon) {
    _selected.setCrop(region, polygon);
    _composer.snapshot = null;
    _cursor.value++;
  }

  Rect? _boundsOfSelection() {
    final d = document!;
    final bounds = [
      if (_selected.detail.strokeIds.isNotEmpty)
        for (final s in d.strokes)
          if (_selected.detail.strokeIds.contains(s.id)) s.bounds,
      if (_selected.cardIds.isNotEmpty)
        for (final c in d.cards)
          if (_selected.cardIds.contains(c.id)) c.visualBounds,
    ];
    return bounds.isEmpty
        ? null
        : bounds.reduce((a, b) => a.expandToInclude(b));
  }

  void _transformSelection(Rect from, Rect to, {int? color, double? width}) {
    final d = document!;
    // Anchored ink is transformed by its selected parent exactly once.
    final ink = d.strokes
        .where(
          (s) =>
              _selected.detail.strokeIds.contains(s.id) &&
              !_selected.cardIds.contains(s.anchor),
        )
        .map((s) => s.id)
        .toSet();
    if (_selected.cardIds.isNotEmpty && color == null && width == null) {
      d.transformCards(_selected.cardIds, from, to);
    }
    d.transformInk(
      color != null || width != null ? _selected.detail.strokeIds : ink,
      from,
      to,
      color: color,
      width: width,
    );
    if (color == null && width == null) {
      _selected.bounds = _boundsOfSelection() ?? to;
      _selected.polygon = [];
      _selected.region = _selected.bounds;
      _selected.detail.region = _selected.bounds;
      _selected.detail.objectId = null;
    }
    _cursor.value++;
    _update(() {});
  }

  void _duplicateSelection() {
    final d = document!;
    final bounds = _selected.bounds ?? _boundsOfSelection();
    if (bounds == null) return;
    final group = d.cards.any((c) => c.groupFrame && _selected.cardIds.contains(c.id));
    final members = d.groupSelection(_selected.cardIds, _selected.detail.strokeIds);
    if (group && d.cards.any((c) => members.cards.contains(c.id) && !c.duplicable)) {
      _toast(l10n.studyGroupNoDuplicate);
      return;
    }
    final cards = d.cards
        .where((c) => members.cards.contains(c.id) && c.duplicable)
        .toList();
    final cardIds = {for (final c in cards) c.id: studyId()};
    final ink = d.strokes
        .where(
          (s) =>
              members.ink.contains(s.id) || cardIds.containsKey(s.anchor),
        )
        .toList();
    if (cards.isEmpty && ink.isEmpty) return;
    final links = group ? d.connections.where((link) =>
        cardIds.containsKey(link.from) && cardIds.containsKey(link.to)).toList() : <StudyConnection>[];
    if (d.cards.length + cards.length > 2000 || d.connections.length + links.length > 4000 ||
        d.strokes.length + ink.length > 29000 ||
        d.inkPointCount + ink.fold<int>(0, (n, s) => n + s.points.length) >
            490000) {
      _toast(l10n.studyCardLimit);
      return;
    }
    if (!d.editable(d.activeLayer)) {
      _toast(l10n.studyLayerUnavailable);
      return;
    }
    d.checkpoint();
    final direct = _palette.tool != StudyTool.region;
    final delta = group ? _placeNear(bounds, bounds.size).topLeft - bounds.topLeft :
        _visibleWorld.contains(bounds.center)
        ? Offset(28 / d.zoom, 28 / d.zoom)
        : _visibleWorld.center - bounds.center;
    final gestureIds = {for (final s in ink) s.gesture: studyId()};
    _selected.detail.clear();
    _selected.cardIds.clear();
    for (final card in cards) {
      final copy = StudyCard.fromJson({
        ...card.json(),
        'commit_id': '',
        'origin': null,
        'id': cardIds[card.id],
        'pdf_column': cardIds[card.pdfColumn] ?? '',
        'layer': d.activeLayer,
        'position_locked': false,
      })..rect = card.rect.shift(delta);
      d.cards.add(copy);
      _selected.cardIds.add(copy.id);
    }
    for (final s in ink) {
      final copy = StudyStroke(
        id: studyId(),
        layer: d.activeLayer,
        gesture: gestureIds[s.gesture],
        anchor: cardIds[s.anchor] ?? s.anchor,
        page: s.page,
        points: [for (final p in s.points) InkPoint(p.p + delta, p.pressure)],
        color: s.color,
        width: s.width,
        tool: s.tool,
        brush: s.brush,
      );
      d.strokes.add(copy);
      if (!direct || !_selected.cardIds.contains(copy.anchor)) {
        _selected.detail.strokeIds.add(copy.id);
      }
    }
    for (final link in links) {
      d.connections.add(StudyConnection.fromJson({
        ...link.json(), 'id': studyId(), 'commit_id': null,
        'from': cardIds[link.from], 'to': cardIds[link.to],
      }));
    }
    _palette.tool = direct ? StudyTool.select : StudyTool.region;
    _selected.bounds = _boundsOfSelection();
    _selected.polygon = [];
    _selected.region = direct ? null : _selected.bounds;
    _selected.detail.region = _selected.region;
    _selected.ready = !direct && (_selected.cardIds.length != 1 || _selected.detail.strokeIds.isNotEmpty);
    _selected.cropOnly = false;
    _selected.groupTransform = false;
    d.changed();
  }

  void _deleteSelection() => _removeCards(_selected.cardIds, includeSelectedInk: true);

  void _removeCards(Set<String> ids, {bool includeSelectedInk = false}) {
    final d = document!;
    final cards = d.cards
        .where(
          (c) =>
              ids.contains(c.id) && d.canRemoveCard(c),
        )
        .map((c) => c.id)
        .toSet();
    final selected = Set<String>.of(cards);
    cards.addAll(d.cards.where((c) => selected.contains(c.pdfColumn)).map((c) => c.id));
    final frames = d.cards.where((c) => c.groupFrame && cards.contains(c.id)).map((c) => c.id).toSet();
    final ink = d.strokes
        .where(
          (s) =>
              d.editable(s.layer) &&
              ((includeSelectedInk && _selected.detail.strokeIds.contains(s.id)) || cards.contains(s.anchor)),
        )
        .map((s) => s.id)
        .toSet();
    if (cards.isEmpty && ink.isEmpty) return;
    d.checkpoint();
    if (frames.isNotEmpty) {
      for (var i = 0; i < d.strokes.length; i++) {
        final stroke = d.strokes[i];
        if (frames.contains(stroke.anchor)) {
          d.strokes[i] = StudyStroke.fromJson({...stroke.json(), 'anchor':'', 'page':0});
          ink.remove(stroke.id);
        }
      }
    }
    if (cards.contains('lecture') && !widget.standalone) unawaited(widget.ctl.pause());
    d.cards.removeWhere((c) => cards.contains(c.id));
    d.strokes.removeWhere((s) => ink.contains(s.id));
    d.connections.removeWhere(
      (c) => cards.contains(c.from) || cards.contains(c.to),
    );
    _selected.cardIds.clear();
    _selected.detail.clear();
    _selected.ready = false;
    _selected.bounds = null;
    _selected.region = null;
    d.changed();
  }

  void _clearSelection() => _update(() {
    _selected.clear();
    _composer.open = false;
    _cursor.value++;
  });

  bool get _hasSelectedImage => document!.cards.any((card) =>
      _selected.cardIds.contains(card.id) &&
      (card.type == 'image' ||
          (const {'pdf', 'pdfdoc'}.contains(card.type) && card.text.trim().isEmpty)));

  /// What the selection binds, one entry per source, as the composer names it.
  List<_Bound> _boundSources() {
    final d = document!;
    return [
      for (final c in d.cards)
        if (c.onCanvas &&
            d.visible(c.layer) &&
            (_selected.cardIds.contains(c.id) || _selected.detail.objectId == c.id))
          _Bound(
            id: c.id,
            label: _cardHeader(c).isNotEmpty
                ? _cardHeader(c)
                : c.type == 'lecture'
                ? l10n.studyBoundLecture
                : l10n.studyBoundCard,
            detail: [
              if (c.type == 'pdfdoc' && c.page > 0)
                l10n.studySourcePage(c.page),
              if (_selected.detail.objectId == c.id && _selected.detail.region != null)
                l10n.studyBoundRegion,
            ].join(' · '),
            icon: switch (c.type) {
              'lecture' || 'video' => Icons.smart_display_outlined,
              'image' => Icons.image_outlined,
              'pdf' || 'pdfdoc' => Icons.description_outlined,
              _ => Icons.notes_rounded,
            },
            readable: _readable(
              c,
              _selected.detail.objectId == c.id ? _selected.detail.region : null,
            ),
          ),
      if (_selected.detail.strokeIds.isNotEmpty)
        _Bound(
          id: 'selected-ink',
          label: l10n.studyBoundInk(_selected.detail.strokeIds.length),
          icon: Icons.gesture_rounded,
          readable: false,
        ),
    ];
  }

  /// Whether the daemon will find words to read: a page region reads the
  /// words at least half inside it, as `studyRegionSpan` does. Null when
  /// only a run can tell (a transcript).
  bool? _readable(StudyCard c, Rect? region) {
    if (c.type == 'lecture' || c.type == 'video' || c.type == 'conversation') return null;
    if (region == null) {
      return const {'image', 'pdf'}.contains(c.type)
          ? false
          : c.contentText.trim().isNotEmpty;
    }
    if (c.type != 'pdfdoc' || c.quarterTurns % 4 != 0) return false;
    double n(Object? v) => v is num && v.isFinite ? v.toDouble() : 0;
    return c.textBoxes.any((b) {
      final box = Rect.fromLTWH(n(b['x']), n(b['y']), n(b['w']), n(b['h']));
      if (box.isEmpty || n(b['end']) <= n(b['start'])) return false;
      final hit = box.intersect(region);
      return hit.width > 0 &&
          hit.height > 0 &&
          hit.width * hit.height >= box.width * box.height / 2;
    });
  }

  void _unbind(String id) => _update(() {
    if (id == 'selected-ink') {
      _selected.detail.strokeIds.clear();
    } else if (_selected.detail.objectId == id) {
      _selected.detail
        ..objectId = null
        ..start = 0
        ..end = 0
        ..region = _selected.region;
    }
    _selected.cardIds.remove(id);
    _composer.snapshot = null;
  });

  void _bindCard(String id) => _update(() {
    _selected.cardIds.add(id);
    _composer.snapshot = null;
  });

  Future<void> _setQuickVision(bool on) async {
    _update(() {
      _composer.allowImages = on;
      _composer.error = null;
    });
    if (on && _composer.snapshot == null) await _previewQuickVision();
  }

  /// Takes the screenshot 「看图」 will send, so the learner sees it first.
  Future<void> _previewQuickVision() async {
    if (_composer.capturing) return;
    _update(() => _composer.capturing = true);
    try {
      final shot = await _prepareSelectionSnapshot();
      if (mounted && _composer.allowImages) _update(() => _composer.snapshot = shot);
    } catch (e) {
      if (mounted && _composer.allowImages) {
        _update(() => _composer.error = l10n.studyQuickSendFailed('$e'));
      }
    } finally {
      if (mounted) _update(() => _composer.capturing = false);
    }
  }

  bool get _showSelectionControls =>
      _selected.ready || ((_palette.tool == StudyTool.select || _palette.tool == StudyTool.region) && _selected.wholeCardSelected);

  void _measureSelectionControls() {
    if (_chromeLayout.selectionMeasurePending || !_showSelectionControls) return;
    _chromeLayout.selectionMeasurePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _chromeLayout.selectionMeasurePending = false;
      if (!mounted || !_showSelectionControls) return;
      final surface =
          _inputSurface.currentContext?.findRenderObject() as RenderBox?;
      if (surface == null || !surface.hasSize) return;
      final obstacles = <Rect>[];
      for (final key in [
        _chromeLayout.dockKey,
        _chromeLayout.zoomKey,
        _drawer.key,
      ]) {
        final box = key.currentContext?.findRenderObject() as RenderBox?;
        if (box != null && box.hasSize && box.attached) {
          obstacles.add(
            surface.globalToLocal(box.localToGlobal(Offset.zero)) & box.size,
          );
        }
      }
      if (!listEquals(obstacles, _chromeLayout.selectionObstacles)) {
        _update(() => _chromeLayout.selectionObstacles = obstacles);
      }
    });
  }

  Rect? get _selectionMenuAnchor {
    final crop = _selected.bounds;
    if (crop == null) return null;
    final ink = document!.linkedInkBounds(_selected.detail.strokeIds);
    var anchor = crop;
    if (_regionCanTransform && (_selected.groupTransform || _singleFrameCard != null)) {
      anchor = Rect.fromLTRB(crop.left, crop.top - 54 / document!.zoom, crop.right, crop.bottom);
    }
    return ink == null ? anchor : anchor.expandToInclude(ink);
  }

  Rect? _selectionMenuRect() {
    final r = _selectionMenuAnchor;
    if (r == null) return null;
    final d = document!;
    final viewport = Rect.fromLTRB(
      12,
      _topBarsBottom + 12,
      math.max(12, _view.size.width - 12),
      math.max(_topBarsBottom + 12, _view.size.height - 12),
    );
    final size = Size(
      math.min(
        _actionBarWidth(_selectionButtons().length, _regionFirstActionWidth),
        viewport.width,
      ),
      _actionSize,
    );
    final position = studyFloatingPosition(
      Rect.fromPoints(
        r.topLeft * d.zoom + d.camera,
        r.bottomRight * d.zoom + d.camera,
      ),
      viewport,
      _chromeLayout.selectionObstacles,
      size,
    );
    return position == null ? null : position & size;
  }

  Widget _selectionToolbar({bool docked = false}) {
    if (_palette.tool != StudyTool.region ||
        !_selected.ready ||
        _selected.bounds == null ||
        (_selected.dragging || _grip.session != null)) {
      return const SizedBox.shrink();
    }
    final r = _selectionMenuAnchor!;
    return AnimatedBuilder(
      animation: _view.revision,
      builder: (context, _) {
        final d = document!;
        final anchor = Rect.fromPoints(
          r.topLeft * d.zoom + d.camera,
          r.bottomRight * d.zoom + d.camera,
        );
        final child = _Appear(
          key: _chromeLayout.selectionMenuKey,
          child: _composer.open ? _quickComposer(context) : _selectionBar(),
        );
        // No room beside the selection: the bar waits below the canvas.
        if (docked) return Center(child: child);
        return Positioned.fill(
          child: CustomSingleChildLayout(
            delegate: _FloatingLayout(
              anchor,
              _topBarsBottom,
              _chromeLayout.selectionObstacles,
            ),
            child: child,
          ),
        );
      },
    );
  }

  static const _actionSize = 44.0;
  double get _regionFirstActionWidth => 58;
  double _actionBarWidth(int count, double firstActionWidth) =>
      (count - 1) * _actionSize + firstActionWidth;

  List<Widget> _selectionButtons({StudyCard? directCard}) {
    final card = directCard ?? _singleFrameCard;
    final region = card == null;
    final ink = _selected.detail.strokeIds.isNotEmpty;
    final duplicate = _canDuplicateSelection;
    return [
      _BarAction(
          label: l10n.studyAskAI,
          icon: Icons.auto_awesome_outlined,
          tooltip: l10n.studyAskHint,
          onPressed: () => unawaited(_ask()),
        ),
      if (region && !ink)
        _BarAction(
          icon: Icons.crop_rounded,
          tooltip: l10n.studyExcerptHint,
          onPressed: _selected.busy
              ? null
              : () => unawaited(_captureRegionCard()),
        ),
      if ((region && !duplicate && !ink) || (_selected.ready && _edges.linkStart != null))
        _BarAction(
          icon: _edges.linkStart == null
              ? Icons.link_rounded
              : Icons.add_link_rounded,
          tooltip: _edges.linkStart == null
              ? l10n.studyRelateHint
              : l10n.studyRelateHereHint,
          onPressed: _selected.busy
              ? null
              : () => _selectionJob(_linkSelection),
        ),
      if (region && _selected.groupSelected && _regionCanTransform)
        _BarAction(
          icon: _selected.groupTransform ? Icons.check : Icons.aspect_ratio,
          tooltip: _selected.groupTransform ? l10n.commonFinished : l10n.studyTransformSelection,
          onPressed: () => _update(() {
            _selected.groupTransform = !_selected.groupTransform;
            _selected.bounds = _selected.groupTransform ? _boundsOfSelection() : _selected.region;
            _cursor.value++;
          }),
        ),
      if (ink)
        PopupMenuButton<int>(
          tooltip: l10n.studySelectionColor,
          style: _actionBarButtonStyle(context),
          icon: const Icon(Icons.palette_outlined, size: 16),
          itemBuilder: (_) => [
            for (final c in _penPalette.take(20))
              PopupMenuItem(
                value: c,
                child: Row(
                  children: [
                    Icon(Icons.circle, color: Color(c)),
                    const SizedBox(width: 12),
                    Text('#${(c & 0xffffff).toRadixString(16).padLeft(6, '0')}'),
                  ],
                ),
              ),
          ],
          onSelected: (c) {
            final r = _selected.bounds;
            if (r == null) return;
            document!.checkpoint();
            _transformSelection(r, r, color: c);
          },
        ),
      if (ink)
        _BarAction(
          icon: Icons.text_fields,
          tooltip: l10n.studyRecognizeInk,
          onPressed: _selected.busy
              ? null
              : () => _selectionJob(_recognizeSelectedInk),
        ),
      if (duplicate && !_importing && document!.editable(document!.activeLayer))
        _BarAction(
          icon: Icons.copy_all_outlined,
          tooltip: l10n.studyDuplicateCard,
          onPressed: _selected.busy ? null : _duplicateSelection,
        ),
      if (card != null) ..._cardSelectionActions(card),
      _snapshotDragHandle(),
      _selectionActions(directCard: card),
    ];
  }

  Widget _selectionBar({StudyCard? directCard}) => _floatingActionBar(
    key: ValueKey(directCard == null ? 'study-selection-bar' : 'study-card-selection-bar'),
    actions: _selectionButtons(directCard: directCard),
    firstActionWidth: _regionFirstActionWidth,
  );

  Widget _floatingActionBar({
    required Key key,
    required List<Widget> actions,
    double firstActionWidth = _actionSize,
  }) {
    final chrome = StudyChrome.of(context);
    return SizedBox(
      key: key,
      height: _actionSize,
      width: math.min(
        _actionBarWidth(actions.length, firstActionWidth),
        math.max(0, _view.size.width - 24),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox(
            height: 32,
            width: double.infinity,
            child: Material(
              elevation: _dark ? 0 : 1,
              shadowColor: chrome.shadow,
              surfaceTintColor: Colors.transparent,
              color: chrome.surface,
              shape: StadiumBorder(side: BorderSide(color: chrome.line)),
            ),
          ),
          Material(
            type: MaterialType.transparency,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, action) in actions.indexed)
                    SizedBox(
                      width: i == 0 ? firstActionWidth : _actionSize,
                      height: _actionSize,
                      child: action,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 「问 AI」 in place: what is bound, the question, and whether pixels go too.
}
