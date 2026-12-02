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
        (e.localPosition - _eraser.pressureOrigin!).distance <= 6)
      return;
    _eraser.pressureTimer?.cancel();
    _eraser.pressureOrigin = e.localPosition;
    _eraser.pressureKeep = math.max(0, _stroke.points.length - 1);
    final pointer = e.pointer;
    _eraser.pressureTimer = Timer(const Duration(milliseconds: 380), () {
      _eraser.pressureTimer = null;
      if (!mounted || _stroke.drawingPointer != pointer || _eraser.pressureOrigin == null)
        return;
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
    if (_selected.kinds.contains(StudySelectionKind.ink))
      _selected.detail.strokeIds.addAll(d.strokesInPolygon(polygon));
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
    if (_selected.cardIds.isNotEmpty && color == null && width == null)
      d.transformCards(_selected.cardIds, from, to);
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
        (_selected.dragging || _grip.session != null))
      return const SizedBox.shrink();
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
  Widget _quickComposer(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final bound = _boundSources();
    final unreadable =
        bound.isNotEmpty && bound.every((b) => b.readable == false);
    final d = document!;
    final more =
        d.cards
            .where(
              (c) =>
                  c.onCanvas &&
                  d.visible(c.layer) &&
                  !_selected.cardIds.contains(c.id) &&
                  _selected.detail.objectId != c.id,
            )
            .toList()
          // Nearby material first.
          ..sort(
            (a, b) => (a.rect.center - _selected.bounds!.center).distance
                .compareTo((b.rect.center - _selected.bounds!.center).distance),
          );
    return SizedBox(
      key: const ValueKey('study-quick-composer'),
      width: math.min(380.0, _view.size.width - 24),
      child: GlassSurface(
        radius: Corners.lg,
        depth: GlassDepth.float,
        padding: const EdgeInsets.fromLTRB(
          Space.md,
          Space.sm,
          Space.sm,
          Space.sm,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: math.min(160, _view.size.height / 4)),
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: Space.xs,
                  runSpacing: Space.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final b in bound)
                      _BoundChip(
                        bound: b,
                        onRemove: _composer.sending ? null : () => _unbind(b.id),
                      ),
                    if (more.isNotEmpty)
                      MenuAnchor(
                        menuChildren: [
                          for (final c in more.take(12))
                            MenuItemButton(
                              onPressed: () => _bindCard(c.id),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 240),
                                child: Text(
                                  c.title.isNotEmpty
                                      ? c.title
                                      : l10n.studyBoundCard,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                        ],
                        builder: (context, menu, _) => IconButton(
                          tooltip: l10n.studyBindMore,
                          style: _canvasToolFeedback(context),
                          visualDensity: VisualDensity.compact,
                          onPressed: _composer.sending
                              ? null
                              : () => menu.isOpen ? menu.close() : menu.open(),
                          icon: const Icon(Icons.add_rounded, size: 18),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Focus(
                    canRequestFocus: false,
                    onKeyEvent: (_, e) {
                      if (e is KeyDownEvent &&
                          e.logicalKey == LogicalKeyboardKey.escape) {
                        // The draft stays for the next 「问 AI」.
                        _update(() => _composer.open = false);
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: TextField(
                      key: const ValueKey('study-quick-question'),
                      controller: _composer.input,
                      autofocus: true,
                      maxLength: 4000,
                      style: tt.bodyLarge,
                      decoration: InputDecoration(
                        hintText: l10n.studyQuickHint,
                        counterText: '',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: Space.md,
                        ),
                      ),
                      onSubmitted: (_) => _sendQuickQuestion(),
                    ),
                  ),
                ),
                IconButton.filled(
                  tooltip: '发送问题',
                  onPressed: _composer.sending ? null : _sendQuickQuestion,
                  icon: _composer.sending
                      ? SizedBox.square(
                          dimension: 18,
                          child: Icon(
                            Icons.more_horiz_rounded,
                            color: cs.onSurfaceVariant,
                          ),
                        )
                      : const Icon(Icons.arrow_upward_rounded),
                ),
              ],
            ),
            Row(
              children: [
                FilterChip(
                  avatar: Icon(
                    _composer.allowImages
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 16,
                  ),
                  label: Text(l10n.studyAllowImages),
                  tooltip: l10n.studyAllowImagesHint,
                  selected: _composer.allowImages,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  onSelected: _composer.sending
                      ? null
                      : (v) => unawaited(_setQuickVision(v)),
                ),
                const SizedBox(width: Space.sm),
                if (_composer.allowImages && (_composer.capturing || _composer.snapshot != null))
                  // The exact pixels that will be sent, lit while taken.
                  ReadingGlow(
                    active: _composer.capturing,
                    radius: Corners.xs,
                    child: _composer.snapshot == null
                        ? SizedBox(
                            width: 48,
                            height: 36,
                            child: Icon(
                              Icons.crop_rounded,
                              size: 18,
                              color: cs.outline,
                            ),
                          )
                        : ClipRRect(
                            borderRadius: BorderRadius.circular(Corners.xs),
                            child: DecoratedBox(
                              position: DecorationPosition.foreground,
                              decoration: BoxDecoration(
                                border: Border.all(color: cs.outlineVariant),
                                borderRadius: BorderRadius.circular(Corners.xs),
                              ),
                              child: Image.memory(
                                _composer.snapshot!.bytes,
                                key: const ValueKey('study-quick-shot'),
                                height: 36,
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                              ),
                            ),
                          ),
                  ),
                const Spacer(),
                Flexible(
                  child: Text(
                    l10n.studyQuickKeys,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.labelSmall?.copyWith(color: cs.outline),
                  ),
                ),
                PopupMenuButton<_QuickStudyAction>(
                  key: const ValueKey('study-quick-create'),
                  style: _actionBarButtonStyle(context),
                  enabled: !_composer.sending,
                  onSelected: (action) => _sendQuickQuestion(action: action),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: _QuickStudyAction.handout,
                      child: Text(l10n.studyQuickHandout),
                    ),
                    PopupMenuItem(
                      value: _QuickStudyAction.outline,
                      child: Text(l10n.outlineQuick),
                    ),
                  ],
                  icon: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(l10n.studyQuickCreate, style: tt.labelLarge),
                        const Icon(Icons.arrow_drop_down_rounded, size: 18),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (unreadable && !_composer.allowImages)
              Padding(
                padding: const EdgeInsets.only(top: Space.xs),
                child: Text(
                  l10n.studyQuickNeedsVision,
                  key: const ValueKey('study-quick-needs-vision'),
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            if (_composer.error != null)
              Padding(
                padding: const EdgeInsets.only(top: Space.xs),
                child: Text(
                  _composer.error!,
                  key: const ValueKey('study-quick-error'),
                  style: tt.bodySmall?.copyWith(color: cs.error),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A source the quick composer will send.
class _Bound {
  const _Bound({
    required this.id,
    required this.label,
    required this.icon,
    this.detail = '',
    this.readable,
  });
  final String id, label, detail;
  final IconData icon;

  /// Readable text is present; false needs 「看图」; null is unknown.
  final bool? readable;
}

class _BoundChip extends StatelessWidget {
  const _BoundChip({required this.bound, this.onRemove});
  final _Bound bound;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final readable = bound.readable;
    return Container(
      key: ValueKey('study-bound-${bound.id}'),
      height: 30,
      padding: const EdgeInsetsDirectional.only(start: Space.sm),
      decoration: BoxDecoration(
        color: cs.onSurface.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(Corners.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(bound.icon, size: 14, color: cs.onSurfaceVariant),
          const SizedBox(width: Space.xs),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(
              bound.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.labelMedium,
            ),
          ),
          if (bound.detail.isNotEmpty) ...[
            const SizedBox(width: Space.xs),
            Text(
              bound.detail,
              style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
          if (readable != null) ...[
            const SizedBox(width: Space.xs),
            Tooltip(
              message: readable
                  ? l10n.studyBoundReadable
                  : l10n.studyBoundNeedsVision,
              child: Icon(
                readable
                    ? Icons.short_text_rounded
                    : Icons.image_search_rounded,
                size: 14,
                color: readable ? cs.primary : cs.tertiary,
              ),
            ),
          ],
          SizedBox.square(
            dimension: 30,
            child: IconButton(
              tooltip: l10n.studyBoundRemove,
              style: _canvasToolFeedback(context),
              padding: EdgeInsets.zero,
              iconSize: 14,
              onPressed: onRemove,
              icon: const Icon(Icons.close_rounded),
            ),
          ),
        ],
      ),
    );
  }
}

ButtonStyle _actionBarButtonStyle(BuildContext context, {Color? color}) =>
    _canvasToolFeedback(context, color: color, alert: color != null).copyWith(
      minimumSize: const WidgetStatePropertyAll(Size.zero),
      padding: const WidgetStatePropertyAll(EdgeInsets.zero),
    );

/// One action in the floating selection bar.
class _BarAction extends StatelessWidget {
  const _BarAction({
    this.label,
    this.color,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });
  final String? label;
  final Color? color;
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: TextButton(
      onPressed: onPressed,
      style: _actionBarButtonStyle(context, color: color).copyWith(
        textStyle: WidgetStatePropertyAll(Theme.of(context).textTheme.labelSmall),
      ),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16),
              if (label != null) ...[
                const SizedBox(width: 3),
                Text(label!),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

/// Keeps selection controls next to the visible selection and clear of other docks.
/// Based on tldraw's contextual toolbar (https://tldraw.dev/examples/contextual-toolbar)
/// and Material 3's floating toolbar (https://m3.material.io/components/toolbars/guidelines).
class _FloatingLayout extends SingleChildLayoutDelegate {
  _FloatingLayout(
    this.anchor,
    this.topInset,
    this.obstacles, {
    this.keepAbove = false,
  });
  final Rect anchor;
  final double topInset;
  final bool keepAbove;

  /// Docks, the sidebar and other fixed controls it must not cover.
  final List<Rect> obstacles;
  static const gap = 8.0, edge = 12.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) =>
      BoxConstraints.loose(
        Size(
          math.max(0, c.maxWidth - 2 * edge),
          math.max(0, c.maxHeight - 2 * edge),
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size child) {
    final viewport = Rect.fromLTRB(
      edge,
      topInset + edge,
      size.width - edge,
      size.height - edge,
    );
    final free = studyFloatingPosition(
      anchor,
      keepAbove
          ? Rect.fromLTRB(
              viewport.left,
              viewport.top,
              viewport.right,
              math.min(viewport.bottom, anchor.top - gap),
            )
          : viewport,
      obstacles,
      child,
      gap: gap,
    );
    if (free != null) return free;
    final x = (anchor.center.dx - child.width / 2).clamp(
      edge,
      math.max(edge, size.width - child.width - edge),
    );
    final top = viewport.top, bottom = viewport.bottom;
    if (keepAbove) {
      // Near the window edge, keep the actions next to the top controls.
      final row = Rect.fromLTRB(
        viewport.left,
        top,
        viewport.right,
        math.min(bottom, top + child.height),
      );
      return studyFloatingPosition(anchor, row, obstacles, child, gap: gap) ??
          Offset(x.toDouble(), math.min(top, math.max(0.0, size.height - child.height)));
    }
    var y = anchor.top - gap - child.height;
    if (y < top) y = anchor.bottom + gap;
    // Neither side has room: stay inside the window over the selection.
    if (y + child.height > bottom) {
      y = (anchor.top - gap - child.height).clamp(
        top,
        math.max(top, bottom - child.height),
      );
    }
    return Offset(x.toDouble(), y);
  }

  @override
  bool shouldRelayout(_FloatingLayout old) =>
      old.anchor != anchor ||
      old.topInset != topInset ||
      old.keepAbove != keepAbove ||
      !listEquals(old.obstacles, obstacles);
}

/// A short scale-and-fade as a floating control appears or changes mode.
class _Appear extends StatelessWidget {
  const _Appear({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    key: ValueKey(child.key),
    tween: Tween(begin: 0, end: 1),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : Motion.short4,
    curve: Motion.emphasizedDecelerate,
    builder: (_, t, child) => Opacity(
      opacity: t,
      child: Transform.scale(
        scale: .96 + .04 * t,
        alignment: Alignment.bottomRight,
        child: child,
      ),
    ),
    child: child,
  );
}

class _InteractionFeedback extends CustomPainter {
  _InteractionFeedback(this.state, Listenable repaint)
    : super(repaint: repaint);
  final StudyCanvasState state;
  @override
  void paint(Canvas canvas, Size size) {
    final s = state, d = s.document!;
    Offset screen(Offset p) => p * d.zoom + d.camera;
    final accent = state.chrome.accent;
    final line = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    void dash(Path path) {
      for (final metric in path.computeMetrics()) {
        for (var start = 0.0; start < metric.length; start += 10) {
          canvas.drawPath(
            metric.extractPath(start, math.min(start + 6, metric.length)),
            line,
          );
        }
      }
    }

    final loop = s._eraser.active ? s._eraser.lasso : s._selected.lasso;
    if (loop.length > 1 && !(s._selected.lassoRectangle && !s._eraser.active)) {
      final path = Path()..addPolygon(loop.map(screen).toList(), s._eraser.active);
      if (s._eraser.active)
        canvas.drawPath(path, Paint()..color = state.chrome.accentWash);
      dash(path);
    } else {
      final r = s._selected.marquee ?? (s._selected.ready ? null : s._citations.highlight);
      if (r != null) dash(Path()..addRect(Rect.fromPoints(screen(r.topLeft), screen(r.bottomRight))));
    }
    if (s._selected.groupSelected && !s._selected.groupTransform && !s._composer.open && !s._captureSession.rendering) {
      final points = s._selected.polygon.isEmpty
          ? s._rectCorners(s._selected.bounds!) : s._selected.polygon;
      final session = s._grip.session;
      dash(Path()..addPolygon([
        for (final point in points) screen(session?.project(point) ?? point),
      ], true));
    }
    final cursor = s._eraser.cursor;
    if (cursor != null &&
        (s._palette.tool == StudyTool.eraser || s._eraser.temporary) &&
        s._palette.eraserMode != 'lasso') {
      canvas.drawCircle(
        cursor,
        s._eraser.cursorRadius,
        Paint()..color = state.chrome.paper.withValues(alpha: .24),
      );
      canvas.drawCircle(
        cursor,
        s._eraser.cursorRadius,
        Paint()
          ..color = state.chrome.paper
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
      canvas.drawCircle(
        cursor,
        s._eraser.cursorRadius,
        Paint()
          ..color = state.chrome.inkSoft
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3,
      );
      if (s._eraser.temporary)
        canvas.drawCircle(cursor, 2, Paint()..color = accent);
    }
  }

  @override
  bool shouldRepaint(_InteractionFeedback old) => old.state != state;
}

/// A ring that fills under a finger resting on a card, so the hold that
/// lifts the card reads as deliberate rather than as a stall. It stays
/// hidden through the first moments, when most contacts become pans.
class _HoldCue extends StatelessWidget {
  const _HoldCue({required this.at});
  final ValueListenable<Offset?> at;

  static const double _size = 44;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Offset?>(
    valueListenable: at,
    builder: (context, p, _) => p == null
        ? const SizedBox.shrink()
        : Positioned(
            left: p.dx - _size / 2,
            top: p.dy - _size / 2,
            width: _size,
            height: _size,
            child: IgnorePointer(
              // A new hold starts a new fill.
              child: _HoldRing(key: ValueKey(p)),
            ),
          ),
  );
}

class _HoldRing extends StatefulWidget {
  const _HoldRing({super.key});
  @override
  State<_HoldRing> createState() => _HoldRingState();
}

class _HoldRingState extends State<_HoldRing>
    with SingleTickerProviderStateMixin {
  // Silent for the first quarter of the hold.
  static const _quiet = .25;
  late final _fill = AnimationController(
    vsync: this,
    duration: canvasCardHoldDelay,
  )..forward();

  @override
  void dispose() {
    _fill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return const SizedBox();
    final cs = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _fill,
      builder: (context, _) {
        final t = ((_fill.value - _quiet) / (1 - _quiet)).clamp(0.0, 1.0);
        return Opacity(
          opacity: Motion.emphasizedDecelerate.transform(
            (t * 4).clamp(0.0, 1.0),
          ),
          child: CustomPaint(
            painter: _RingPainter(
              Motion.emphasized.transform(t),
              cs.primary,
              cs.surface,
            ),
          ),
        );
      },
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.t, this.ink, this.halo);
  final double t;
  final Color ink, halo;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2 - 3;
    final c = size.center(Offset.zero);
    // A soft disc keeps the ring legible over any material.
    canvas.drawCircle(c, r + 2, Paint()..color = halo.withValues(alpha: .55));
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = ink.withValues(alpha: .18),
    );
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi / 2,
      2 * math.pi * t,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = ink,
    );
  }

  @override
  bool shouldRepaint(_RingPainter o) =>
      o.t != t || o.ink != ink || o.halo != halo;
}
