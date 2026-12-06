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
            : ((query['object_video_ms'] as Map)[c.id] as int? ?? 0);
        final bytes = await _recordingFrame(c, ms, check);
        check();
        if (!mounted) throw FormatException(l10n.studySelectionChanged);
        await precacheImage(MemoryImage(bytes), context);
        _snapshotFrames[c.id] = bytes;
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

  Future<Uint8List> _recordingFrame(StudyCard c, int ms, VoidCallback check) async {
    final task = await widget.api.prepareStudyMedia(widget.apiWorkspace, {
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
        final current = await widget.api.studyMediaTask(
          widget.apiWorkspace,
          '${task['id']}',
        );
        if (current['state'] == 'done') {
          final file = '${current['result']?['image_path'] ?? ''}';
          if (file.isEmpty) {
            throw FormatException(l10n.studySnapshotVideoFailed);
          }
          final bytes = await widget.api.studyImageBytes(file);
          check();
          return bytes;
        }
        if (current['state'] != 'running' ||
            DateTime.now().isAfter(deadline)) {
          throw FormatException(l10n.studySnapshotVideoFailed);
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    } finally {
      await widget.api.cancelStudyMedia(
        widget.apiWorkspace,
        '${task['id']}',
      );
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

  Widget _snapshotDragHandle() {
    final drop = StudySelectionDrop();
    return Draggable<StudySelectionDrop>(
      data: drop,
      maxSimultaneousDrags: _selectionBusy || _snapshotPreparing ? 0 : 1,
      onDragEnd: (_) { if (mounted) _update(() => _draggingSnapshot = false); },
      onDragStarted: () {
        _update(() {
          _draggingSnapshot = true;
          _snapshotPreparing = true;
        });
        drop.snapshot = _prepareSelectionSnapshot();
        // Catch immediately even when the user drops outside the composer.
        drop.snapshot!.then(
          (_) {
            if (mounted) {
              _update(() {
                _snapshotPreparing = false;
              });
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
        style: _canvasToolFeedback(context),
        tooltip: l10n.studySnapshotDrag,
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

  Future<void> _acceptSnapshot(StudySelectionDrop drop, {String? threadId}) async {
    try {
      final pending = drop.snapshot;
      if (pending == null) return;
      final snapshot = await pending;
      if (!mounted) return;
      final state = _conversationKeys[threadId ?? _activeConversation]?.currentState;
      if (state == null) {
        final originals = (snapshot.selection['sources'] as List).whereType<Map>();
        await _startConversation(
          bind: false,
          snapshot: snapshot,
          allowImages: originals.any((a) =>
              const {'pdf', 'pdfdoc', 'image'}.contains(a['kind']) &&
              (a['region'] as List? ?? []).isEmpty),
        );
      } else {
        if (state.data == null || state.busy || state.loading) {
          _toast(l10n.studySelectionChanged);
          return;
        }
        if (snapshot.query != null) await state.bind(snapshot.query!, []);
        if (mounted) await state.attachSnapshot(snapshot);
        if (mounted) _update(() => _tool = StudyTool.select);
      }
    } catch (e) {
      if (mounted) _toast('$e');
    }
  }
}
