part of 'study_canvas.dart';

extension _StudySelectionOverlay on StudyCanvasState {
  bool get _showSelectionControls =>
      _transform.transformSession == null &&
      !_selectionDragging &&
      (_selectionReady ||
          ((_tool == StudyTool.select || _tool == StudyTool.region) &&
              _wholeCardSelected));

  void _measureSelectionControls() {
    if (_selectionMeasurePending || !_showSelectionControls) return;
    _selectionMeasurePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _selectionMeasurePending = false;
      if (!mounted || !_showSelectionControls) return;
      final surface =
          _inputSurface.currentContext?.findRenderObject() as RenderBox?;
      if (surface == null || !surface.hasSize) return;
      final obstacles = <Rect>[];
      for (final key in [
        _dockKey,
        _zoomKey,
        _shelfKey,
      ]) {
        final box = key.currentContext?.findRenderObject() as RenderBox?;
        if (box != null && box.hasSize && box.attached) {
          obstacles.add(
            surface.globalToLocal(box.localToGlobal(Offset.zero)) & box.size,
          );
        }
      }
      if (!listEquals(obstacles, _selectionObstacles)) {
        _selectionObstacles = obstacles;
        if (_selectionReady) {
          _update(() {});
        } else {
          _transform.controls.value++;
        }
      }
    });
  }

  Rect? get _selectionMenuAnchor {
    final crop = _selectionBounds;
    if (crop == null) return null;
    final ink = document!.linkedInkBounds(_detail.strokeIds);
    var anchor = crop;
    if (_regionCanTransform && (_groupTransform || _singleFrameCard != null)) {
      anchor = Rect.fromLTRB(
        crop.left,
        crop.top - 54 / document!.zoom,
        crop.right,
        crop.bottom,
      );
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
      math.max(12, _viewport.width - 12),
      math.max(_topBarsBottom + 12, _viewport.height - 12),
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
      _selectionObstacles,
      size,
    );
    return position == null ? null : position & size;
  }

  Widget _selectionToolbar({bool docked = false}) {
    if (_tool != StudyTool.region ||
        !_selectionReady ||
        _selectionBounds == null ||
        (_selectionDragging || _transform.transformSession != null)) {
      return const SizedBox.shrink();
    }
    final r = _selectionMenuAnchor!;
    return AnimatedBuilder(
      animation: _camera,
      builder: (context, _) {
        final d = document!;
        final anchor = Rect.fromPoints(
          r.topLeft * d.zoom + d.camera,
          r.bottomRight * d.zoom + d.camera,
        );
        final child = _Appear(
          key: _selectionMenuKey,
          child: _selectionBar(),
        );
        // No room beside the selection: the bar waits below the canvas.
        if (docked) return Center(child: child);
        return Positioned.fill(
          child: CustomSingleChildLayout(
            delegate: _FloatingLayout(
              anchor,
              _topBarsBottom,
              _selectionObstacles,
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
    final ink = _detail.strokeIds.isNotEmpty;
    final duplicate = _canDuplicateSelection;
    return [
      _BarAction(
        label: l10n.studyAskAI,
        icon: Icons.auto_awesome_outlined,
        tooltip: l10n.studyAskHint,
        onPressed: () => unawaited(_ask()),
      ),
      if (region && !widget.standalone && !ink)
        _BarAction(
          icon: Icons.crop_rounded,
          tooltip: l10n.studyExcerptHint,
          onPressed: _selectionBusy
              ? null
              : () => unawaited(_captureRegionCard()),
        ),
      if ((region && !duplicate && !ink) ||
          (_selectionReady && _linkStart != null))
        _BarAction(
          icon: _linkStart == null
              ? Icons.link_rounded
              : Icons.add_link_rounded,
          tooltip: _linkStart == null
              ? l10n.studyRelateHint
              : l10n.studyRelateHereHint,
          onPressed: _selectionBusy
              ? null
              : () => _selectionJob(_linkSelection),
        ),
      if (region && _groupSelected && _regionCanTransform)
        _BarAction(
          icon: _groupTransform ? Icons.check : Icons.aspect_ratio,
          tooltip: _groupTransform
              ? l10n.commonFinished
              : l10n.studyTransformSelection,
          onPressed: () => _update(() {
            _groupTransform = !_groupTransform;
            _selectionBounds = _groupTransform
                ? _boundsOfSelection()
                : _regionSelection;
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
                    Text(
                      '#${(c & 0xffffff).toRadixString(16).padLeft(6, '0')}',
                    ),
                  ],
                ),
              ),
          ],
          onSelected: (c) {
            final r = _selectionBounds;
            if (r == null) return;
            _styleInk(r, color: c);
          },
        ),
      if (ink && !widget.standalone)
        _BarAction(
          icon: Icons.text_fields,
          tooltip: l10n.studyRecognizeInk,
          onPressed: _selectionBusy
              ? null
              : () => _selectionJob(_recognizeSelectedInk),
        ),
      if (duplicate && !_importing && document!.editable(document!.activeLayer))
        _BarAction(
          icon: Icons.copy_all_outlined,
          tooltip: l10n.studyDuplicateCard,
          onPressed: _selectionBusy ? null : _duplicateSelection,
        ),
      if (card != null) ..._cardSelectionActions(card),
      if (!widget.standalone) _snapshotDragHandle(),
      _selectionActions(directCard: card),
    ];
  }

  Widget _selectionBar({StudyCard? directCard}) => _floatingActionBar(
    key: ValueKey(
      directCard == null ? 'study-selection-bar' : 'study-card-selection-bar',
    ),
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
        math.max(0, _viewport.width - 24),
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
}
