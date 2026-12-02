part of 'study_canvas.dart';

extension _StudySnapshotCapture on StudyCanvasState {
  Future<StudySnapshot> _prepareSelectionSnapshot() async {
    // An IME can shrink the canvas after the selection was made. Restore the
    // reading viewport before measuring/rasterising it; do not move the camera.
    if (View.of(context).viewInsets.bottom > 0) {
      FocusManager.instance.primaryFocus?.unfocus();
      await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      for (
        var i = 0;
        i < 30 && mounted && View.of(context).viewInsets.bottom > 0;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) throw FormatException(l10n.studySelectionChanged);
    }
    final single = _singleFrameCard;
    Rect? currentRegion() => single == null ? _regionSelection : _singleFrameCard?.visualBounds;
    final d = document!, region = currentRegion();
    if (region == null) throw FormatException(l10n.studySelectionEmpty);
    final polygon = List<Offset>.of(single?.corners ?? _selectionPolygon);
    final zoom = d.zoom, camera = d.camera, edit = d.edit;
    final query = _selectedQuery();
    if (studySourceCount(query) > maxStudySources) throw FormatException(l10n.studySelectionSourceLimit);
    final selectedIds = (query['objects'] as List).toSet();
    final selectedInk = Set.of(_detail.strokeIds);
    final cards = d.cards.where((card) => selectedIds.contains(card.id));
    void check() {
      if (!mounted ||
          document != d ||
          d.edit != edit ||
          d.zoom != zoom ||
          d.camera != camera ||
          currentRegion() != region ||
          !setEquals(selectedInk, _detail.strokeIds) ||
          !setEquals(selectedIds, (_selectedQuery()['objects'] as List).toSet())) {
        throw FormatException(l10n.studySelectionChanged);
      }
    }

    final sources = await _selectionSources(query);
    check();
    try {
      // RepaintBoundary cannot reliably include native video textures. Replace
      // just the displayed video area during capture, below the ink layer.
      for (final c in cards.where(
        (c) => !c.collapsed && (c.type == 'video' || c.type == 'lecture'),
      )) {
        final ms = c.type == 'lecture'
            ? query['video_ms'] as int
            : (query['object_video_ms'] as Map)[c.id] as int;
        final task = await widget.api.prepareCanvasMedia(widget.host.id, {
          'object_id': c.id,
          'from_ms': ms,
          'to_ms': ms + 1,
          'frame': true,
          'transcribe': false,
        });
        final deadline = DateTime.now().add(const Duration(seconds: 150));
        try {
          while (true) {
            check();
            final current = await widget.api.canvasMediaTask(
              widget.host.id,
              '${task['id']}',
            );
            if (current['state'] == 'done') {
              final file = '${current['result']?['image_path'] ?? ''}';
              if (file.isEmpty) {
                throw FormatException(l10n.studySnapshotVideoFailed);
              }
              final bytes = await widget.api.studyImageBytes(file);
              check();
              final provider = MemoryImage(bytes);
              await precacheImage(provider, context);
              _snapshotFrames[c.id] = bytes;
              break;
            }
            if (current['state'] != 'running' ||
                DateTime.now().isAfter(deadline)) {
              throw FormatException(l10n.studySnapshotVideoFailed);
            }
            await Future<void>.delayed(const Duration(milliseconds: 250));
          }
        } finally {
          await widget.api.cancelCanvasMedia(
            widget.host.id,
            '${task['id']}',
          );
        }
      }
      check();
      _update(() => _snapshotting = true);
      final bytes = await _regionImage(region, polygon: polygon);
      check();
      if (bytes.length > 3 * 1024 * 1024) {
        throw FormatException(l10n.studySnapshotTooLarge);
      }
      return StudySnapshot(bytes, {
        'bounds': [region.left, region.top, region.width, region.height],
        'polygon': polygon.map((p) => [p.dx, p.dy]).toList(),
        'sources': sources.map((a) => a.json()).toList(),
      }, query: query);
    } finally {
      _snapshotFrames.clear();
      if (mounted) _update(() => _snapshotting = false);
    }
  }

  Widget _snapshotVideo(StudyCard card, Widget child) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      if (_snapshotting && _snapshotFrames[card.id] != null)
        Positioned.fill(
          child: ColoredBox(
            color: Colors.black,
            child: Image.memory(_snapshotFrames[card.id]!, fit: BoxFit.contain),
          ),
        ),
    ],
  );

  Widget _newAsideDropTarget() => PositionedDirectional(
    end: Space.md,
    top: _topBarsBottom + Space.sm,
    child: DragTarget<StudySelectionDrop>(
      key: const ValueKey('study-new-aside-drop'),
      onWillAcceptWithDetails: (details) => identical(details.data, _snapshotDrag),
      onAcceptWithDetails: (details) => unawaited(_acceptSnapshot(details.data)),
      builder: (_, candidates, _) => Chip(
        avatar: const Icon(Icons.add_comment_outlined),
        label: Text(l10n.studySnapshotNewAside),
        backgroundColor: candidates.isEmpty ? null : Theme.of(context).colorScheme.secondaryContainer,
      ),
    ),
  );

  Widget _snapshotDragHandle() {
    final drop = StudySelectionDrop();
    return Draggable<StudySelectionDrop>(
      data: drop,
      maxSimultaneousDrags: _selectionBusy || _snapshotPreparing ? 0 : 1,
      onDragStarted: () {
        _update(() {
          _snapshotPreparing = true;
          _snapshotDrag = drop;
        });
        drop.snapshot = _prepareSelectionSnapshot();
        // Catch immediately even when the user drops outside the composer.
        drop.snapshot!.then(
          (_) {
            if (mounted) {
              _update(() => _snapshotPreparing = false);
            }
          },
          onError: (Object e) {
            if (mounted) {
              _update(() => _snapshotPreparing = false);
              _toast('$e');
            }
          },
        );
      },
      onDragEnd: (_) {
        if (mounted) _update(() => _snapshotDrag = null);
      },
      feedback: GlassSurface(
        radius: Corners.full,
        depth: GlassDepth.float,
        padding: const EdgeInsets.symmetric(
          horizontal: Space.md,
          vertical: Space.sm,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.add_photo_alternate_outlined, size: 18),
            const SizedBox(width: Space.sm),
            Text(l10n.studySnapshotDrag),
          ],
        ),
      ),
      // A tap attaches it too, for those who do not drag.
      child: IconButton(
        key: const ValueKey('study-snapshot-attach'),
        tooltip: l10n.studySnapshotDrag,
        style: _canvasToolFeedback(context),
        onPressed: _selectionBusy || _snapshotPreparing
            ? null
            : () => _selectionJob(() async {
                _update(() => _snapshotPreparing = true);
                try {
                  await _acceptSnapshot(
                    StudySelectionDrop()
                      ..snapshot = _prepareSelectionSnapshot(),
                  );
                } finally {
                  if (mounted) _update(() => _snapshotPreparing = false);
                }
              }),
        icon: _snapshotPreparing
            ? const ReadingOrb()
            : const Icon(Icons.add_photo_alternate_outlined, size: 16),
      ),
    );
  }

  Future<void> _acceptSnapshot(StudySelectionDrop drop, {_ConversationBodyState? recipient}) async {
    try {
      final pending = drop.snapshot;
      if (pending == null) return;
      final snapshot = await pending;
      if (!mounted) return;
      if (recipient != null) {
        if (recipient.mounted && !recipient.busy) await recipient.attachSnapshot(snapshot);
        return;
      }
      final bounds = switch (snapshot.selection['bounds']) {
        [num x, num y, num w, num h] => Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble()),
        _ => null,
      };
      if (bounds == null || bounds != _selectionBounds || document?.revision != snapshot.query?['revision']) {
        throw FormatException(l10n.studySelectionChanged);
      }
      await _startConversation(snapshot: snapshot, selectionBounds: bounds);
      if (mounted) _update(() {
        _selectionReady = false;
        _tool = StudyTool.select;
      });
    } catch (e) {
      if (mounted) _toast('$e');
    }
  }
}
