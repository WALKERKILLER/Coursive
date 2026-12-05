part of 'study_canvas.dart';

enum _QuickStudyAction { handout, outline }

extension _StudyInteraction on StudyCanvasState {
  void _updateEraserCursor(Offset local) {
    _eraserCursor = local;
    _cursorRadius = _eraserSize;
    _cursor.value++;
  }

  void _eraseAt(Offset a, Offset b) {
    final d = document!;
    if (_eraserMode == 'stroke') {
      d.eraseWhole(a, b, _eraserSize / d.zoom);
    } else {
      d.erase(a, b, _eraserSize / d.zoom);
    }
  }

  void _beginErase(PointerEvent e, Offset p) {
    document!.checkpoint();
    _startErase(e.localPosition, p);
  }

  void _startErase(Offset local, Offset p) {
    _erasing = true;
    if (_selectionReady || _selection.isNotEmpty) {
      _update(() {
        _selectionReady = false;
        _selection.clear();
      });
    }
    _regionSelection = null;
    _detail.clear();
    _contacts.last = p;
    _eraserLasso.clear();
    if (_eraserMode == 'lasso') {
      _eraserLasso.add(p);
    } else {
      _eraseAt(p, p);
    }
    _updateEraserCursor(local);
  }

  // Erase is a press-and-hold at touchdown. Once the pen has travelled,
  // endpoint holds belong to shape recognition, even with heavy pressure.
  void _watchPressure(PointerEvent e) {
    if (_pressureStart != null &&
        (e.localPosition - _pressureStart!).distance > 6) {
      _pressureStart = null;
    }
    if (_pressureStart == null ||
        !_pressureEraser ||
        _shape != null ||
        e.kind != PointerDeviceKind.stylus ||
        e.pressureMax <= e.pressureMin ||
        _pressure(e) < _pressureThreshold) {
      _pressureTimer?.cancel();
      _pressureTimer = null;
      _pressureOrigin = null;
      return;
    }
    if (_pressureOrigin != null &&
        (e.localPosition - _pressureOrigin!).distance <= 6) {
      return;
    }
    _pressureTimer?.cancel();
    _pressureOrigin = e.localPosition;
    _pressureKeep = math.max(0, _inkGesture.points.length - 1);
    final pointer = e.pointer;
    _pressureTimer = Timer(const Duration(milliseconds: 380), () {
      _pressureTimer = null;
      if (!mounted || _drawingPointer != pointer || _pressureOrigin == null) {
        return;
      }
      final local = _contacts.pointers[pointer];
      if (local == null) return;
      final d = document!;
      _contacts.cancelCardHold();
      _resetShape();
      d.checkpoint();
      // Keep writing before the hold; remove only the stationary trigger tail.
      if (_pressureKeep > 1) {
        d.strokes.addAll(
          StudyDocument.chunks(
            StudyStroke(
              id: studyId(),
              layer: d.activeLayer,
              points: _inkGesture.points.take(_pressureKeep).toList(),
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
          ),
        );
        d.changed();
      }
      _inkGesture.points = [];
      _inkGesture.clearPrefix();
      _drawingPointer = null;
      _temporaryEraser = true;
      _startErase(local, _world(local));
      _scene.value++;
      _live.value++;
      unawaited(HapticFeedback.selectionClick());
    });
  }

  void _finishSelection(Offset end) {
    final d = document!, rectangle = Rect.fromPoints(_lasso.first, end);
    final polygon = _lassoRectangle
        ? _rectCorners(rectangle)
        : [..._lasso, if (_lasso.last != end) end];
    if (polygon.length < 3) return;
    final r = _pointsBounds(polygon);
    if (r.width * d.zoom < 5 || r.height * d.zoom < 5) return;
    _groupTransform = false;
    _setRegionSelection(r, polygon);
    _quickAsk = false;
    _quickError = null;
    _quickImages = _hasSelectedImage;
    if (_captureLasso) unawaited(_captureRegionCard());
  }

  void _setRegionSelection(Rect r, List<Offset> polygon, {bool keepCrop = false}) {
    final d = document!;
    _detail.clear();
    if (_selectionKinds.contains(StudySelectionKind.ink)) {
      _detail.strokeIds.addAll(d.strokesInPolygon(polygon));
    }
    _selection.clear();
    final loop = Path()..addPolygon(polygon, true);
    for (final c in d.cards.where(
      (c) =>
          c.onCanvas &&
          d.visible(c.layer) &&
          _selectionKinds.contains(studyCardSelectionKind(c)),
    )) {
      if (c.touchesLasso(polygon, loop, r)) _selection.add(c.id);
    }
    _setSelectionCrop(r, polygon);
    if (keepCrop || _captureLasso) {
      _cropOnly = true;
      return;
    }
    if (_selection.length == 1 && _detail.strokeIds.isEmpty) {
      _detail.clear();
      final card = d.cards.firstWhere((card) => _selection.contains(card.id));
      _selectionPolygon = card.corners;
      _selectionBounds = _regionSelection = card.visualBounds;
      _detail.region = _regionSelection;
      _cropOnly = false;
      return;
    }
    _cropOnly = _selection.isEmpty && _detail.strokeIds.isEmpty;
    if (_cropOnly) _clearSelection();
  }

  // Keep the attachment and its handles on the same area, even if the lasso
  // intersects only part of a stroke or document.
  void _setSelectionCrop(Rect region, List<Offset> polygon) {
    _selectionPolygon = List<Offset>.of(polygon);
    _regionSelection = region;
    _selectionBounds = region;
    _detail.region = region;
    // A resized region is a different picture.
    _quickSnapshot = null;
    _selectionReady = true;
    _cursor.value++;
  }

  Rect? _boundsOfSelection() {
    final d = document!;
    final bounds = [
      if (_detail.strokeIds.isNotEmpty)
        for (final s in d.strokes)
          if (_detail.strokeIds.contains(s.id)) s.bounds,
      if (_selection.isNotEmpty)
        for (final c in d.cards)
          if (_selection.contains(c.id)) c.visualBounds,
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
              _detail.strokeIds.contains(s.id) &&
              !_selection.contains(s.anchor),
        )
        .map((s) => s.id)
        .toSet();
    if (_selection.isNotEmpty && color == null && width == null) {
      d.transformCards(_selection, from, to);
    }
    d.transformInk(
      color != null || width != null ? _detail.strokeIds : ink,
      from,
      to,
      color: color,
      width: width,
    );
    if (color == null && width == null) {
      _selectionBounds = _boundsOfSelection() ?? to;
      _selectionPolygon = [];
      _regionSelection = _selectionBounds;
      _detail.region = _selectionBounds;
      _detail.objectId = null;
    }
    _cursor.value++;
    _update(() {});
  }

  void _duplicateSelection() {
    final d = document!;
    final bounds = _selectionBounds ?? _boundsOfSelection();
    if (bounds == null) return;
    final cards = d.cards
        .where((c) => _selection.contains(c.id) && c.duplicable)
        .toList();
    final cardIds = {for (final c in cards) c.id: studyId()};
    final ink = d.strokes
        .where(
          (s) =>
              _detail.strokeIds.contains(s.id) || cardIds.containsKey(s.anchor),
        )
        .toList();
    if (cards.isEmpty && ink.isEmpty) return;
    if (d.cards.length + cards.length > 2000 ||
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
    final direct = _tool != StudyTool.region;
    final delta = _visibleWorld.contains(bounds.center)
        ? Offset(28 / d.zoom, 28 / d.zoom)
        : _visibleWorld.center - bounds.center;
    final gestureIds = {for (final s in ink) s.gesture: studyId()};
    _detail.clear();
    _selection.clear();
    for (final card in cards) {
      final copy = StudyCard.fromJson({
        ...card.json(),
        'id': cardIds[card.id],
        'pdf_column': cardIds[card.pdfColumn] ?? '',
        'layer': d.activeLayer,
        'position_locked': false,
      })..rect = card.rect.shift(delta);
      d.cards.add(copy);
      _selection.add(copy.id);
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
      if (!direct || !_selection.contains(copy.anchor)) {
        _detail.strokeIds.add(copy.id);
      }
    }
    _tool = direct ? StudyTool.select : StudyTool.region;
    _selectionBounds = _boundsOfSelection();
    _selectionPolygon = [];
    _regionSelection = direct ? null : _selectionBounds;
    _detail.region = _regionSelection;
    _selectionReady = !direct && (_selection.length != 1 || _detail.strokeIds.isNotEmpty);
    _cropOnly = false;
    _groupTransform = false;
    d.changed();
  }

  void _deleteSelection() => _removeCards(_selection, includeSelectedInk: true);

  void _removeCards(Set<String> ids, {bool includeSelectedInk = false}) {
    if (ids.contains(_recordingCard)) unawaited(_finishRecording());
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
    final ink = d.strokes
        .where(
          (s) =>
              d.editable(s.layer) &&
              ((includeSelectedInk && _detail.strokeIds.contains(s.id)) || cards.contains(s.anchor)),
        )
        .map((s) => s.id)
        .toSet();
    if (cards.isEmpty && ink.isEmpty) return;
    d.checkpoint();
    if (cards.contains('lecture')) unawaited(widget.ctl.pause());
    d.cards.removeWhere((c) => cards.contains(c.id));
    d.strokes.removeWhere((s) => ink.contains(s.id));
    d.connections.removeWhere(
      (c) => cards.contains(c.from) || cards.contains(c.to),
    );
    _selection.clear();
    _detail.clear();
    _selectionReady = false;
    _selectionBounds = null;
    _regionSelection = null;
    d.changed();
  }

  void _clearSelection() => _update(() {
    _selectionReady = false;
    _selectionBounds = null;
    _regionSelection = null;
    _quickAsk = false;
    _selection.clear();
    _detail.clear();
    _cursor.value++;
  });

  bool get _hasSelectedImage => document!.cards.any((card) =>
      _selection.contains(card.id) &&
      (card.type == 'image' ||
          (const {'pdf', 'pdfdoc'}.contains(card.type) && card.text.trim().isEmpty)));

  /// What the selection binds, one entry per source, as the composer names it.
  List<_Bound> _boundSources() {
    final d = document!;
    return [
      for (final c in d.cards)
        if (c.onCanvas &&
            d.visible(c.layer) &&
            (_selection.contains(c.id) || _detail.objectId == c.id))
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
              if (_detail.objectId == c.id && _detail.region != null)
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
              _detail.objectId == c.id ? _detail.region : null,
            ),
          ),
      if (_detail.strokeIds.isNotEmpty)
        _Bound(
          id: 'selected-ink',
          label: l10n.studyBoundInk(_detail.strokeIds.length),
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
      _detail.strokeIds.clear();
    } else if (_detail.objectId == id) {
      _detail
        ..objectId = null
        ..start = 0
        ..end = 0
        ..region = _regionSelection;
    }
    _selection.remove(id);
    _quickSnapshot = null;
  });

  void _bindCard(String id) => _update(() {
    _selection.add(id);
    _quickSnapshot = null;
  });

  Future<void> _setQuickVision(bool on) async {
    _update(() {
      _quickImages = on;
      _quickError = null;
    });
    if (on && _quickSnapshot == null) await _previewQuickVision();
  }

  /// Takes the screenshot 「看图」 will send, so the learner sees it first.
  Future<void> _previewQuickVision() async {
    if (_quickCapturing) return;
    _update(() => _quickCapturing = true);
    try {
      final shot = await _prepareSelectionSnapshot();
      if (mounted && _quickImages) _update(() => _quickSnapshot = shot);
    } catch (e) {
      if (mounted && _quickImages) {
        _update(() => _quickError = l10n.studyQuickSendFailed('$e'));
      }
    } finally {
      if (mounted) _update(() => _quickCapturing = false);
    }
  }
}
