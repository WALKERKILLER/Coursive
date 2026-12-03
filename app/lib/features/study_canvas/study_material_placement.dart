part of 'study_canvas.dart';

extension _StudyShelf on StudyCanvasState {
  /// The shelf sits beside the canvas on wide windows and above the bottom
  /// edge on phones, where dragging needs a long press.
  bool get _shelfSide => _view.size.width >= 720;

  void _toggleShelf() => _update(_drawer.toggle);

  Widget _shelf() {
    final tab = _drawer.tab;
    // Built once first opened, so it can slide away with its content.
    final shown = _drawer.selected;
    if (shown == null) return const SizedBox.shrink();
    final side = _shelfSide;
    final top = math.max(
      Space.xxxl + Space.xl + studyDockMargin,
      _topBarsBottom + 8,
    );
    return AnimatedPositioned(
      duration: Motion.medium2,
      curve: Motion.emphasized,
      left: side ? (tab == null ? -360 : Space.md) : Space.sm,
      right: side ? null : Space.sm,
      top: side ? top : null,
      bottom: side
          ? Space.xxxl + Space.lg
          : (tab == null ? -_view.size.height : Space.sm),
      height: side ? null : math.min(480, _view.size.height * .62),
      width: side ? 340 : null,
      child: IgnorePointer(
        ignoring: tab == null,
        child: _Shelf(key: _drawer.key, owner: this, tab: shown),
      ),
    );
  }

  /// Takes shelf items anywhere on the canvas and outlines where they land.
  Widget _assetDropTarget() => Positioned.fill(
    child: DragTarget<StudyAsset>(
      onMove: (e) {
        final box =
            _inputSurface.currentContext?.findRenderObject() as RenderBox?;
        if (box == null) return;
        final p = box.globalToLocal(e.offset);
        final s = e.data.size * document!.zoom;
        _drawer.dropHint.value = Rect.fromCenter(
          center: p,
          width: s.width,
          height: s.height,
        );
      },
      onLeave: (_) => _drawer.dropHint.value = null,
      onAcceptWithDetails: (e) {
        _drawer.dropHint.value = null;
        final box =
            _inputSurface.currentContext?.findRenderObject() as RenderBox?;
        if (box == null) return;
        unawaited(_placeAsset(e.data, _world(box.globalToLocal(e.offset))));
      },
      builder: (context, _, _) => const SizedBox.expand(),
    ),
  );

  Widget _dropOutline() => Positioned.fill(
    child: IgnorePointer(
      child: ValueListenableBuilder<Rect?>(
        valueListenable: _drawer.dropHint,
        builder: (context, rect, _) => CustomPaint(
          painter: _DropOutline(rect, Theme.of(context).colorScheme.primary),
        ),
      ),
    ),
  );

  /// Places [a] centred on [at] (world coordinates), or in view when null.
  Future<void> _placeAsset(StudyAsset a, [Offset? at]) async {
    final d = document;
    if (d == null) return;
    final layer = d.activeLayer;
    if (!d.editable(layer)) {
      _toast(l10n.studyPickLayer);
      return;
    }
    at ??= _world(_view.size.center(Offset.zero));
    switch (a.kind) {
      case 'folder-file':
        await _import(folderFile: a.data as String, at: at);
        return;
      case 'file':
        await _import(courseware: a.data as String, at: at);
        return;
    }
    StudyCard? card;
    try {
      card = switch (a.kind) {
        'segments' => _transcriptCard(
          a.data as Iterable<Segment>,
          at,
          widget.ctl.lectureId,
          _primaryRecording(d, widget.ctl.lectureId),
        ),
        'note' => await _noteCard(a.data as String, at, layer),
        _ => null,
      };
    } catch (e) {
      if (mounted && document == d) _toast(l10n.studyShelfLoadFailed('$e'));
      return;
    }
    if (card != null && mounted && document == d) _placeMaterialCard(d, card);
  }

  void _placeMaterialCard(
    StudyDocument d,
    StudyCard card, {
    bool reveal = false,
  }) {
    if (!d.editable(card.layer)) {
      _toast(l10n.studyPickLayer);
      return;
    }
    if (d.cards.length >= 2000) {
      _toast(l10n.studyCardLimit);
      return;
    }
    if (reveal) card.rect = _freeSpot(card.rect.size);
    d.checkpoint();
    d.cards.add(card);
    d.changed();
    if (reveal) {
      _revealCard(card);
    } else {
      _update(
        () => _selected.cardIds
          ..clear()
          ..add(card.id),
      );
    }
  }

  StudyCard _transcriptCard(
    Iterable<Segment> all,
    Offset at,
    String lecture,
    StudyCard? source,
  ) {
    final segments = all.take(256).toList();
    String timestamp(Segment s) {
      final label = fmtClock(s.startMs);
      if (source != null) return label;
      return '[$label](${TimeLink(lecture, s.startMs ~/ 1000).toUri()})';
    }

    final body = [
      for (final segment in segments) '${timestamp(segment)}  ${segment.text}',
      if (segments.length < all.length)
        l10n.studyTranscriptExcerpt(segments.length),
    ].join('  \n');
    final first = segments.first, last = segments.last;
    return StudyCard(
      id: studyId(),
      type: 'markdown',
      layer: document!.activeLayer,
      rect: Rect.fromCenter(center: at, width: 420, height: 320),
      title: l10n.studyTranscriptTitle(
        '${fmtClock(first.startMs)}–${fmtClock(last.endMs)}',
      ),
      text: body,
      sources: [
        if (source != null)
          StudyAnchor(
            id: studyId(),
            objectId: source.id,
            sourceLectureId: lecture,
            originalPath: source.originalPath,
            kind: 'video',
            workspaceId: widget.host.id,
            timeStartMs: first.startMs,
            timeEndMs: math.max(first.startMs, last.endMs),
            quote: String.fromCharCodes(first.text.runes.take(200)),
          ),
      ],
    );
  }

  Future<StudyCard?> _noteCard(String id, Offset at, String layer) async {
    final note = Note(
      ((await widget.api.get('/api/notes/${Uri.encodeComponent(id)}')) as Map)
          .cast<String, dynamic>(),
    );
    if (!mounted) return null;
    final linked = note.lectureId == widget.host.player?.lectureId;
    return StudyCard(
      id: studyId(),
      type: 'markdown',
      layer: layer,
      noteId: linked ? id : '',
      rect: Rect.fromCenter(
        center: at,
        width: linked ? 540 : 480,
        height: linked ? 500 : 420,
      ),
      title: !linked && note.title.isEmpty ? l10n.studyShelfNotes : note.title,
      text: note.body,
    );
  }
}
