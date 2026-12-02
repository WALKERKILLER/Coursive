part of 'study_canvas.dart';

class _StudyReaderPosition {
  final pdfBodies = <String, GlobalKey<_CanvasPdfState>>{};
  final cardHeaderActions = <String, GlobalKey>{};
  final localVideoKeys = <String, GlobalKey<StudyCanvasVideoState>>{};
  final localVideoTimes = <String, int>{};
  bool onPdf(Offset global) => pdfBodies.values.any((key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    return box != null &&
        box.hasSize &&
        box.size.contains(box.globalToLocal(global));
  });
  String? current, previous, aside, localVideo;
  int? playbackTicket;
  ({String id, int ticket})? stillFrame;

  void showFrame(String id) {
    localVideo = id;
    stillFrame = (id: id, ticket: PlaybackFocus.instance.request());
  }

  int? takeFrame(String id) {
    final request = stillFrame;
    if (request == null || request.id != id) return null;
    stillFrame = null;
    return request.ticket;
  }

  bool lectureTools = false, libraryRecording = false;
  bool get isOpen => current != null || libraryRecording;
  Object? frameRequest;
  final recordings =
      <String, Future<({String path, int duration, int position})?>>{};

  void retainCards(StudyDocument d) {
    if (current == null &&
        previous == null &&
        aside == null &&
        localVideo == null) {
      return;
    }
    final visible = {
      for (final card in d.cards)
        if (d.visible(card.layer) && card.onCanvas) card.id,
    };
    if (!visible.contains(previous)) previous = null;
    if (current != null && !visible.contains(current)) {
      current = previous;
      previous = null;
      aside = null;
      PlaybackFocus.instance.cancel(playbackTicket);
      playbackTicket = null;
    }
    if (!visible.contains(aside)) aside = null;
    if (!visible.contains(localVideo)) localVideo = null;
  }
}

extension _StudyMaterialReader on StudyCanvasState {
  Future<({String path, int duration, int position})?> _recordingInfo(
    String id,
  ) => _reader.recordings.putIfAbsent(id, () async {
    try {
      final detail = await widget.api.get(
        '/api/lectures/${Uri.encodeComponent(id)}',
      );
      final videos = (detail['assets'] as List? ?? const [])
          .whereType<Map>()
          .where((a) => a['kind'] == 'video');
      final path = videos.firstOrNull?['path'];
      if (path is! String || path.isEmpty) return null;
      return (
        path: path,
        duration:
            ((detail['lecture']?['duration_s'] as num?)?.toInt() ?? 0) * 1000,
        position: (detail['playback']?['position_ms'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      _reader.recordings.remove(id);
      return null;
    }
  });

  StudyCard? _primaryRecording(StudyDocument d, String lecture) =>
      lecture == widget.host.player?.lectureId
      ? d.cards
            .where(
              (c) => c.type == 'lecture' && c.onCanvas && d.visible(c.layer),
            )
            .firstOrNull
      : null;

  Future<void> _openVideoCard(
    StudyDocument d,
    StudyCard c, {
    required bool expand,
    int? at,
  }) async {
    final focus = PlaybackFocus.instance;
    final ticket = _reader.playbackTicket = focus.request();
    final info = c.sourceLectureId.isEmpty || c.originalPath.isEmpty
        ? null
        : await _recordingInfo(c.sourceLectureId);
    if (!mounted ||
        !focus.current(ticket) ||
        document != d ||
        !d.cards.contains(c) ||
        !d.visible(c.layer) ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    if (info != null && info.path == c.originalPath) {
      final primary = _primaryRecording(d, c.sourceLectureId);
      if (primary != null) {
        await _followRecording(
          d,
          primary,
          at ?? widget.ctl.position.value.inMilliseconds,
          ticket: ticket,
          expand: true,
        );
      } else {
        openRef(
          context,
          at == null
              ? LectureRef(c.sourceLectureId)
              : TimeRef(c.sourceLectureId, at ~/ 1000),
        );
      }
      return;
    }
    _update(() {
      _reader.localVideo = c.id;
      if (expand) _reader.current = c.id;
    });
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && focus.current(ticket) && _reader.localVideo == c.id) {
      await _reader.localVideoKeys[c.id]?.currentState?.play(ticket: ticket, at: at);
    }
  }

  Widget _recordingSurface(StudyDocument d, StudyCard c) {
    if (_reader.localVideo != c.id) {
      return _snapshotVideo(
        c,
        _videoInput(
          FutureBuilder(
            future: c.sourceLectureId.isEmpty || c.originalPath.isEmpty
                ? null
                : _recordingInfo(c.sourceLectureId),
            builder: (_, snapshot) {
              final info = snapshot.data?.path == c.originalPath
                  ? snapshot.data
                  : null;
              return EmbeddedVideoPreview(
                poster: c.source.isEmpty
                    ? null
                    : Image.network(
                        widget.api.fileUrl(c.source),
                        fit: BoxFit.contain,
                        cacheWidth: 448,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                durationMs: info?.duration ?? 0,
                positionMs: _reader.localVideoTimes[c.id] ?? info?.position ?? 0,
                onPlay: () => _openVideoCard(d, c, expand: false),
                onExpand: () => _openVideoCard(d, c, expand: true),
                onSeek: (ms) => _openVideoCard(d, c, expand: false, at: ms),
              );
            },
          ),
        ),
      );
    }
    return _snapshotVideo(
      c,
      _videoInput(
        StudyCanvasVideo(
          api: widget.api,
          title: _cardHeader(c),
          key: _reader.localVideoKeys.putIfAbsent(
            c.id,
            () => GlobalKey<StudyCanvasVideoState>(),
          ),
          resolveMedia: () async {
            if (!await flush() ||
                !mounted ||
                document != d ||
                !d.cards.contains(c)) {
              return null;
            }
            return widget.api.canvasMediaUrl(widget.host.id, c.id);
          },
          posterUrl: c.source.isNotEmpty ? widget.api.fileUrl(c.source) : null,
          preview: true,
          initialMs: _reader.localVideoTimes[c.id] ?? 0,
          takeFrameRequest: () => _reader.takeFrame(c.id),
          onPosition: (ms) => _reader.localVideoTimes[c.id] = ms,
        ),
      ),
    );
  }

  Widget _inlineMaterial(
    StudyDocument d,
    StudyCard c, {
    bool fitPassage = false,
  }) => switch (c.type) {
    'text' when c.fileCard => _fileCardBody(c),
    'widget' => StudyLiveCard(
      card: c,
      canvas: widget.host.id,
      locate: _focusSource,
      stateChanged: (patch) {
        final live = c.widget;
        if (live == null ||
            document != d ||
            !d.cards.contains(c) ||
            !d.editable(c.layer))
          return;
        final state = Map<String, dynamic>.from(live['state'] as Map);
        final next = {...state, ...patch, 'view_id': state['view_id']};
        if (jsonEncode(next).length > 16000) return;
        document!.checkpoint();
        live['state'] = next;
        document!.changed();
      },
    ),
    'pdfdoc' when _inlinePDF && !c.collapsed => _CanvasPdf(
      key: _reader.pdfBodies.putIfAbsent(c.id, () => GlobalKey<_CanvasPdfState>()),
      owner: this,
      card: c,
    ),
    'pdfdoc' when _inlinePDF => const SizedBox.shrink(),
    'pdfdoc' => _PDFBody(owner: this, card: c),
    'conversation' when c.passageAside => _ConversationBody(
      key: _archive.bodies.putIfAbsent(
        c.id,
        () => GlobalKey<_ConversationBodyState>(),
      ),
      owner: this,
      thread: _CanvasThread.fromCard(c),
      initial: _archive.initialData[c.id],
    ),
    'text' when c.passageNote => SingleChildScrollView(
      primary: false,
      child: _PassageMeasure(
        onHeight: (h) => _fitPassage(c, h),
        child: _editingPassage == c.id
            ? _passageEditor(c)
            : Padding(
                padding: const EdgeInsets.all(Space.md),
                child: _selectableCardText(c),
              ),
      ),
    ),
    'lecture' => _snapshotVideo(c, _videoInput(widget.video)),
    'pdf' when _pdfPageCard(c) => _CanvasPdf(
      key: _reader.pdfBodies.putIfAbsent(c.id, () => GlobalKey<_CanvasPdfState>()),
      owner: this,
      card: c,
      root: document!.cards.firstWhere((p) => p.id == c.pdfColumn),
    ),
    'image' || 'pdf' => Image(
      image: ResizeImage(
        NetworkImage(widget.api.fileUrl(c.path)),
        width: 1500,
        height: 1500,
        policy: ResizeImagePolicy.fit,
      ),
      fit: BoxFit.contain,
      errorBuilder: (_, error, stack) =>
          Center(child: Text(l10n.studyImageFailed)),
    ),
    'video' => _recordingSurface(d, c),
    'text' when c.readerCard => SingleChildScrollView(
      key: PageStorageKey('study-reader/${c.id}'),
      primary: false,
      physics: _contacts.pdfPinching ? const NeverScrollableScrollPhysics() : null,
      padding: const EdgeInsets.all(18),
      child: _markdownPassage(c, c.text),
    ),
    'note' || 'explanation' || 'knowledge' || 'practice' => KeyedSubtree(
      key: ValueKey('${c.id}:$_cardTextEpoch'),
      child: _KnowledgeBody(
        card: c,
        markdown: c.handout
            ? (index, body) => _markdownPassage(c, body, block: index)
            : null,
        onSource: _focusSource,
        editable: d.editable(c.layer),
        onBeginAnswer: d.checkpoint,
        onExercise: c.handout
            ? (index, review) => _askAboutHandout(c, index, review: review)
            : null,
        onAnswer: (i, value) {
          if (d.editable(c.layer)) {
            c.responses['$i'] = value;
            d.changed();
          }
        },
      ),
    ),
    _ => SingleChildScrollView(
      key: ValueKey('${c.id}:$_cardTextEpoch'),
      padding: const EdgeInsets.all(20),
      child: Align(alignment: Alignment.topLeft, child: _selectableCardText(c)),
    ),
  };

  bool _readerOwnsBody(StudyCard card) =>
      (_reader.libraryRecording && card.type == 'lecture') ||
      _reader.aside == card.id ||
      ((_reader.current == card.id || _reader.previous == card.id) &&
          !(card.type == 'text' && !card.fileCard && !card.passageNote));

  void _openMaterialReader(StudyCard card) {
    if (!card.onCanvas) return;
    if (card.type == 'video') {
      unawaited(_openVideoCard(document!, card, expand: true));
      return;
    }
    _update(() {
      _reader.current = card.id;
      _reader.lectureTools = false;
      _reader.previous = _reader.aside = null;
    });
  }

  void _closeMaterialReader() {
    if (_reader.libraryRecording) {
      _update(() => _reader.libraryRecording = false);
      return;
    }
    final current = _reader.current;
    if (current == null) return;
    _reader.frameRequest = null;
    PlaybackFocus.instance.cancel(_reader.playbackTicket);
    _reader.playbackTicket = null;
    if (_reader.previous != null) {
      if (document?.cards.where((c) => c.id == current).firstOrNull?.type ==
          'lecture') {
        unawaited(widget.host.player?.pause());
      } else {
        unawaited(_reader.localVideoKeys[current]?.currentState?.pause());
      }
    }
    _update(() {
      _reader.current = _reader.previous;
      _reader.previous = _reader.aside = null;
    });
  }

  Widget _withMaterialReader(StudyDocument d, Widget canvas) {
    StudyCard? resolve(String? id) => id == null
        ? null
        : d.cards.where((c) => c.id == id && d.visible(c.layer)).firstOrNull;
    final focused = resolve(_reader.current);
    final previous = resolve(_reader.previous);
    final aside = resolve(_reader.aside);
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(offstage: _reader.isOpen, child: canvas),
        if (_reader.libraryRecording)
          _MaterialFocusScaffold(
            title: widget.host.player?.lecture?.shortTitle ?? l10n.assetVideo,
            close: _closeMaterialReader,
            aside: null,
            closeAside: () {},
            actions: [_lectureToolsButton()],
            body: _lectureReadingBody(widget.video),
          ),
        for (final card in [?previous, ?focused])
          Offstage(
            key: ValueKey('study-focus/${card.id}'),
            offstage: card.id != focused?.id,
            child: _materialPage(d, card, aside),
          ),
      ],
    );
  }

  Widget _materialPage(StudyDocument d, StudyCard card, StudyCard? aside) {
    final inlineAside =
        aside != null &&
            aside.passageAside &&
            aside.sources.any((s) => s.objectId == card.id)
        ? _ConversationBody(
            key: _archive.bodies.putIfAbsent(
              aside.id,
              () => GlobalKey<_ConversationBodyState>(),
            ),
            owner: this,
            thread: _CanvasThread.fromCard(aside),
            initial: _archive.initialData[aside.id],
          )
        : null;
    void closeAside() => _update(() => _reader.aside = null);
    if (card.groupFrame) return _groupReader(d, card);
    if (card.needsOriginalPreview) {
      return _OriginalPreview(
        key: ObjectKey(card),
        title: _cardHeader(card),
        close: _closeMaterialReader,
        read: () => widget.api.readCanvasOriginal(widget.host.id, card.id),
        install: (data) {
          if (!mounted ||
              document != d ||
              !d.cards.contains(card) ||
              _reader.current != card.id ||
              data['source'] != card.source ||
              data['body'] is! String)
            return false;
          _update(() => card.showOriginalPreview(data['body'] as String));
          return true;
        },
      );
    }
    if (card.type == 'text' && !card.fileCard) {
      return _FocusedMarkdown(
        title: _cardHeader(card),
        body: card.text,
        close: _closeMaterialReader,
        lectureId: card.sourceLectureId.isEmpty
            ? widget.host.player?.lectureId ?? ''
            : card.sourceLectureId,
        baseDir: card.originalPath.isEmpty
            ? ''
            : filePath.posix.dirname(card.originalPath),
        onRef: (ref) => _followMaterialReference(card, ref),
        decorate: (text, offset, child) => _markdownPassage(
          card,
          text,
          rendered: child,
          sectionOffset: offset,
        ),
        actions: [
          if (card.officeOriginal)
            IconButton(
              tooltip: l10n.coursewareOpenOriginal,
              icon: const Icon(Icons.open_in_new),
              onPressed: () => _openOriginal(d, card),
            ),
          if (d.editable(card.layer))
            IconButton(
              tooltip: l10n.studyEditText,
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _text(card),
            ),
        ],
        aside: inlineAside,
        closeAside: closeAside,
      );
    }
    final body = switch (card.family) {
      StudyCardFamily.image => _focusImage(card),
      StudyCardFamily.paper when card.type == 'pdf' && !_pdfPageCard(card) =>
        _focusImage(card),
      StudyCardFamily.paper when card.type == 'pdfdoc' && _inlinePDF =>
        _CanvasPdf(
          key: _reader.pdfBodies.putIfAbsent(
            card.id,
            () => GlobalKey<_CanvasPdfState>(),
          ),
          owner: this,
          card: card,
        ),
      StudyCardFamily.recording when card.type == 'lecture' => widget.video,
      _ => _inlineMaterial(d, card),
    };
    if (card.generated) {
      return _StructuredNoteReader(
        card: card,
        title: _cardHeader(card),
        body: body,
        aside: inlineAside,
        close: _closeMaterialReader,
        closeAside: closeAside,
        editable: d.editable(card.layer),
        save: (base, blocks) {
          final live = document?.cards
              .where((c) => c.id == card.id)
              .firstOrNull;
          if (live == null ||
              !document!.editable(live.layer) ||
              _blockRevision(live) != base) {
            _toast(l10n.studySelectionChanged);
            return false;
          }
          if (jsonEncode(live.blocks.map((b) => b.json()).toList()) !=
              jsonEncode(blocks.map((b) => b.json()).toList())) {
            document!.checkpoint();
            live.blocks = blocks;
            document!.changed();
          }
          return true;
        },
      );
    }
    return _MaterialFocusScaffold(
      title: _cardHeader(card),
      close: _closeMaterialReader,
      aside: inlineAside,
      closeAside: closeAside,
      actions: [
        if (card.family == StudyCardFamily.recording)
          IconButton(
            tooltip: l10n.studySaveRecordingFrame,
            icon: const Icon(Icons.add_photo_alternate_outlined),
            onPressed: _reader.frameRequest == null && d.editable(d.activeLayer)
                ? () => _extractRecordingFrame(d, card)
                : null,
          ),
        if (card.type == 'lecture')
          IconButton(
            tooltip: l10n.studySaveCaption,
            icon: const Icon(Icons.post_add),
            onPressed: d.editable(d.activeLayer)
                ? () => _extractCaption(d, card)
                : null,
          ),
        if (card.type == 'video' || card.type == 'lecture' && widget.ctl.segments.isEmpty)
          IconButton(
            tooltip: l10n.studyTranscribeClip,
            icon: const Icon(Icons.record_voice_over_outlined),
            onPressed: () => _transcribeClip(d, card),
          ),
        if (card.type == 'lecture') _lectureToolsButton(),
      ],
      body: switch (card.type) {
        'lecture' => _lectureReadingBody(body),
        'pdfdoc' || 'pdf' => _paperReader(d, card, body),
        _ => body,
      },
    );
  }

  Widget _lectureToolsButton() => IconButton(
    tooltip: l10n.studyShelfPanel,
    icon: const Icon(Icons.subtitles_outlined),
    isSelected: _reader.lectureTools,
    onPressed: () =>
        _update(() => _reader.lectureTools = !_reader.lectureTools),
  );

  Widget _lectureReadingBody(Widget video) {
    if (!_reader.lectureTools) return video;
    return LayoutBuilder(
      builder: (_, size) {
        final wide = size.maxWidth >= 800;
        return Flex(
          direction: wide ? Axis.horizontal : Axis.vertical,
          children: [
            Expanded(flex: wide ? 2 : 1, child: video),
            Expanded(child: widget.panel),
          ],
        );
      },
    );
  }

  void _extractCaption(StudyDocument d, StudyCard source) {
    final ctl = widget.ctl, ms = widget.ctl.position.value.inMilliseconds;
    final index = ctl.segmentAt(ms);
    if (index < 0 ||
        index >= ctl.segments.length ||
        ctl.segments[index].endMs <= ms) {
      _toast(l10n.studyNoCaptionAtTime);
      return;
    }
    final caption = ctl.segments[index];
    final card = _transcriptCard(
      [caption],
      source.rect.center,
      objectId: source.id,
    );
    _placeRecordingExcerpt(d, card);
  }

  Future<void> _extractRecordingFrame(StudyDocument d, StudyCard source) async {
    final request = Object();
    final ms = source.type == 'lecture'
        ? widget.ctl.position.value.inMilliseconds
        : _reader.localVideoKeys[source.id]?.currentState?.positionMs ??
              _reader.localVideoTimes[source.id] ??
              0;
    final stamp = (source.path, source.originalPath, source.sourceLectureId);
    _update(() => _reader.frameRequest = request);
    void check() {
      if (!mounted ||
          document != d ||
          !d.cards.contains(source) ||
          !d.visible(source.layer) ||
          _reader.current != source.id ||
          _reader.frameRequest != request ||
          (source.path, source.originalPath, source.sourceLectureId) != stamp) {
        throw FormatException(l10n.studySelectionChanged);
      }
      if (!d.editable(d.activeLayer))
        throw FormatException(l10n.studyPickLayer);
      if (d.cards.length >= 2000) throw FormatException(l10n.studyCardLimit);
    }

    try {
      check();
      final bytes = await _recordingFrame(source, ms, check);
      check();
      final result = await widget.api.importCanvasAsset(
        widget.host.id,
        'frame-$ms.png',
        Stream.value(bytes),
        bytes.length,
      );
      check();
      final card = StudyCard.fromJson(
        (result['objects'] as List).single as Map,
      );
      if (card.type != 'image')
        throw FormatException(l10n.studySnapshotVideoFailed);
      card.sources = [
        StudyAnchor(
          id: studyId(),
          objectId: source.id,
          kind: 'video',
          workspaceId: widget.host.workspaceId,
          timeStartMs: ms,
          timeEndMs: ms + 1,
        ),
      ];
      _placeRecordingExcerpt(d, card);
    } catch (e) {
      if (mounted &&
          _reader.frameRequest == request &&
          _reader.current == source.id)
        _toast('$e');
    } finally {
      if (mounted && _reader.frameRequest == request)
        _update(() => _reader.frameRequest = null);
    }
  }

  void _placeRecordingExcerpt(StudyDocument d, StudyCard card) {
    if (!d.editable(d.activeLayer)) {
      _toast(l10n.studyPickLayer);
      return;
    }
    if (d.cards.length >= 2000) {
      _toast(l10n.studyCardLimit);
      return;
    }
    card.layer = d.activeLayer;
    card.rect = _freeSpot(card.rect.size);
    d.checkpoint();
    d.cards.add(card);
    d.changed();
    _revealCard(card);
  }

  Widget _focusImage(StudyCard card) => StudyImageReader(
    key: ValueKey('study-image-reader/${card.id}'),
    image: NetworkImage(widget.api.fileUrl(card.path)),
    document: document!, card: card,
    border: _selected.cardIds.contains(card.id) ? 2 : 1,
    color: _palette.color, width: _palette.penWidth, brush: _palette.brush, pressure: _pressure,
    onLimit: () => _toast(l10n.studyInkLimit),
  );

  Future<void> _followMaterialReference(
    StudyCard source,
    CoursiveRef ref,
  ) async {
    final lecture = source.sourceLectureId.isNotEmpty
        ? source.sourceLectureId
        : widget.host.player?.lectureId ?? '';
    final id = switch (ref) {
      TimeRef() => ref.lectureId.isEmpty ? lecture : ref.lectureId,
      LectureRef() => ref.lectureId,
      _ => '',
    };
    final d = document;
    if (d != null && id.isNotEmpty) {
      final visible = d.cards.where(
        (card) => d.visible(card.layer) && card.onCanvas,
      );
      final ticket = _reader.playbackTicket = PlaybackFocus.instance.request();
      var recording = _primaryRecording(d, id);
      if (recording == null) {
        final matches = visible.where(
          (c) =>
              c.type == 'video' &&
              c.sourceLectureId == id &&
              c.originalPath.isNotEmpty,
        );
        if (matches.isNotEmpty) {
          final info = await _recordingInfo(id);
          if (!mounted ||
              document != d ||
              !PlaybackFocus.instance.current(ticket) ||
              ModalRoute.isCurrentOf(context) == false) {
            return;
          }
          recording = matches
              .where((c) => c.originalPath == info?.path)
              .firstOrNull;
        }
      }
      if (recording != null) {
        unawaited(
          _followRecording(
            d,
            recording,
            ref is TimeRef ? ref.seconds * 1000 : null,
            ticket: ticket,
          ),
        );
        return;
      }
    }
    openRef(context, ref, lectureId: lecture);
  }

  Future<void> _followHistoricalRecording(
    StudyDocument d,
    StudyRecordingCitation citation,
  ) async {
    final id = citation.lecture,
        ticket = _reader.playbackTicket = PlaybackFocus.instance.request();
    bool current() =>
        mounted &&
        identical(document, d) &&
        PlaybackFocus.instance.current(ticket) &&
        ModalRoute.isCurrentOf(context) != false;
    final base = '/api/lectures/${Uri.encodeComponent(id)}';
    try {
      var recording = _primaryRecording(d, id);
      if (recording == null) {
        final details = await widget.api.get(base) as Map;
        if (!current()) return;
        final path = (details['assets'] as List? ?? [])
            .whereType<Map>()
            .where((a) => a['kind'] == 'video')
            .firstOrNull?['path'];
        recording = d.cards
            .where(
              (c) =>
                  c.type == 'video' &&
                  d.visible(c.layer) &&
                  c.sourceLectureId == id &&
                  c.originalPath.isNotEmpty &&
                  c.originalPath == path,
            )
            .firstOrNull;
        final course = widget.host.player?.lecture?.courseId;
        if (recording == null &&
            (course == null ||
                course.isEmpty ||
                details['lecture']?['course_id'] != course)) {
          _toast(l10n.studyEvidenceMissing);
          return;
        }
      }
      final lines = await widget.api.get('$base/transcript', {
        'from_ms': '${citation.from}',
        'to_ms': '${citation.to}',
      }) as List;
      if (!current()) return;
      if (!citation.matchesTranscript(lines)) {
        _toast(l10n.studyEvidenceStale);
        return;
      }
      if (recording != null &&
          d.cards.contains(recording) &&
          d.visible(recording.layer)) {
        await _followRecording(d, recording, citation.from, ticket: ticket);
      } else if (mounted && recording == null) {
        openRef(
          context,
          TimeRef(id, citation.from ~/ 1000),
          lectureId: widget.host.player?.lectureId ?? '',
        );
      }
    } catch (_) {
      if (current()) _toast(l10n.studyEvidenceMissing);
    }
  }

  Future<void> _followRecording(
    StudyDocument d,
    StudyCard card,
    int? at, {
    required int ticket,
    bool expand = false,
  }) async {
    final focus = PlaybackFocus.instance;
    final reader = _reader.current;
    if (reader == null && !expand) {
      final ms = at ?? 0;
      await _focusSource(
        StudyAnchor(
          id: 'recording-${card.id}',
          objectId: card.id,
          kind: 'video',
          workspaceId: widget.host.id,
          timeStartMs: ms,
          timeEndMs: ms,
        ),
      );
      return;
    } else {
      _update(() {
        _reader.previous = reader == card.id ? _reader.previous : reader;
        if (card.type == 'video') _reader.localVideo = card.id;
        _reader.current = card.id;
        _reader.aside = null;
      });
    }
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted ||
        document != d ||
        !d.cards.contains(card) ||
        !focus.current(ticket) ||
        _reader.current != card.id) {
      return;
    }
    try {
      if (card.type == 'lecture') {
        final player = widget.host.player!;
        if (at == null) {
          await player.play(ticket: ticket);
        } else {
          await player.playFrom(at, ticket: ticket);
        }
      } else {
        await _reader.localVideoKeys[card.id]?.currentState?.play(
          ticket: ticket,
          at: at,
        );
      }
    } catch (_) {
      if (mounted && focus.current(ticket)) _toast(l10n.studyVideoUnavailable);
    }
  }
}

class _FocusedMarkdown extends StatefulWidget {
  const _FocusedMarkdown({
    required this.title,
    required this.body,
    required this.lectureId,
    required this.baseDir,
    required this.onRef,
    required this.decorate,
    required this.close,
    required this.closeAside,
    this.aside,
    this.actions = const [],
    this.footer,
  });
  final String title, body, lectureId, baseDir;
  final ValueChanged<CoursiveRef> onRef;
  final Widget Function(String, int, Widget) decorate;
  final VoidCallback close, closeAside;
  final Widget? aside, footer;
  final List<Widget> actions;

  @override
  State<_FocusedMarkdown> createState() => _FocusedMarkdownState();
}

class _FocusedMarkdownState extends State<_FocusedMarkdown> {
  final _controller = MdReaderController();
  late MdDoc _doc = MdDoc(widget.body);
  bool _searching = false;

  @override
  void didUpdateWidget(_FocusedMarkdown old) {
    super.didUpdateWidget(old);
    if (old.body != widget.body) _doc = MdDoc(widget.body);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 800;
    return _MaterialFocusScaffold(
      title: widget.title,
      close: widget.close,
      aside: widget.aside,
      closeAside: widget.closeAside,
      actions: [
        ...widget.actions,
        if (!wide && _doc.headings.isNotEmpty)
          IconButton(
            icon: const Icon(Icons.toc),
            tooltip: l10n.commonContents,
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (sheet) => ReaderToc(
                doc: _doc,
                controller: _controller,
                onPicked: () => Navigator.pop(sheet),
              ),
            ),
          ),
        IconButton(
          icon: const Icon(Icons.search_rounded),
          tooltip: l10n.readerFindHint,
          onPressed: () => setState(() => _searching = !_searching),
        ),
      ],
      footer: widget.footer,
      body: Column(
        children: [
          if (_searching)
            ReaderSearchBar(
              doc: _doc,
              controller: _controller,
              onClose: () => setState(() => _searching = false),
            ),
          Expanded(
            child: Row(
              children: [
                if (wide && _doc.headings.isNotEmpty)
                  SizedBox(
                    width: 212,
                    child: ReaderToc(doc: _doc, controller: _controller),
                  ),
                Expanded(
                  child: MarkdownReader(
                    doc: _doc,
                    controller: _controller,
                    lectureId: widget.lectureId,
                    baseDir: widget.baseDir,
                    onRef: widget.onRef,
                    decorateSection: widget.decorate,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MaterialFocusScaffold extends StatelessWidget {
  const _MaterialFocusScaffold({
    required this.title,
    required this.close,
    required this.body,
    required this.aside,
    required this.closeAside,
    this.actions = const [],
    this.footer,
  });

  final String title;
  final VoidCallback close, closeAside;
  final Widget body;
  final Widget? aside, footer;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: BackButton(onPressed: close),
      title: Text(title),
      actions: actions,
    ),
    bottomNavigationBar: footer,
    body: Column(
      children: [
        Expanded(child: SizedBox.expand(child: body)),
        if (aside case final content?)
          Flexible(
            child: Column(
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: CloseButton(onPressed: closeAside),
                ),
                Expanded(child: content),
              ],
            ),
          ),
      ],
    ),
  );
}
