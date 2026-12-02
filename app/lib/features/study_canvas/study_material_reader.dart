part of 'study_canvas.dart';

class _StudyReaderPosition {
  String? current, previous, aside, localVideo;
  int? playbackTicket;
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
      await _localVideoKeys[c.id]?.currentState?.play(ticket: ticket, at: at);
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
                positionMs: _localVideoTimes[c.id] ?? info?.position ?? 0,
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
          key: _localVideoKeys.putIfAbsent(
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
          initialMs: _localVideoTimes[c.id] ?? 0,
          onPosition: (ms) => _localVideoTimes[c.id] = ms,
        ),
      ),
    );
  }

  bool _canOpenMaterial(StudyCard card) =>
      card.markdownReader ||
      const {'image', 'pdf', 'pdfdoc', 'lecture', 'video'}.contains(card.type);

  bool _readerOwnsBody(StudyCard card) =>
      _reader.aside == card.id ||
      (_reader.current == card.id && !card.markdownReader);

  void _openMaterialReader(StudyCard card) {
    if (!_canOpenMaterial(card)) return;
    if (card.type == 'video') {
      unawaited(_openVideoCard(document!, card, expand: true));
      return;
    }
    _update(() {
      _reader.current = card.id;
      _reader.previous = _reader.aside = null;
    });
  }

  void _closeMaterialReader() {
    final current = _reader.current;
    if (current == null) return;
    PlaybackFocus.instance.cancel(_reader.playbackTicket);
    _reader.playbackTicket = null;
    if (_reader.previous != null) {
      if (document?.cards.where((c) => c.id == current).firstOrNull?.type ==
          'lecture') {
        unawaited(widget.host.player?.pause());
      } else {
        unawaited(_localVideoKeys[current]?.currentState?.pause());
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
        Offstage(offstage: focused != null, child: canvas),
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
    if (card.markdownReader) {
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
        aside:
            aside == null ||
                !aside.passageAside ||
                !aside.sources.any((s) => s.objectId == card.id)
            ? null
            : _ConversationBody(
                key: _conversationKeys.putIfAbsent(
                  aside.id,
                  () => GlobalKey<_ConversationBodyState>(),
                ),
                owner: this,
                thread: _CanvasThread.fromCard(aside),
                active: true,
                initial: _initialConversations[aside.id],
              ),
        closeAside: () => _update(() => _reader.aside = null),
      );
    }
    final body = switch (card.type) {
      'lecture' => widget.video,
      'video' => _recordingSurface(d, card),
      'pdfdoc' when _inlinePDF => _CanvasPdf(
        key: _pdfBodies.putIfAbsent(
          card.id,
          () => GlobalKey<_CanvasPdfState>(),
        ),
        owner: this,
        card: card,
      ),
      'pdfdoc' => _PDFBody(owner: this, card: card),
      'pdf' when _pdfPageCard(card) => _CanvasPdf(
        key: _pdfBodies.putIfAbsent(
          card.id,
          () => GlobalKey<_CanvasPdfState>(),
        ),
        owner: this,
        card: card,
        root: d.cards.firstWhere((c) => c.id == card.pdfColumn),
      ),
      _ => InteractiveViewer(
        child: Center(
          child: Image.network(
            widget.api.fileUrl(card.path),
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => Text(l10n.studyEvidenceMissing),
          ),
        ),
      ),
    };
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: _closeMaterialReader),
        title: Text(_cardHeader(card)),
      ),
      body: SizedBox.expand(child: body),
    );
  }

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

  Future<void> _followHistoricalRecording(StudyDocument d, StudyRecordingCitation citation) async {
    final id = citation.lecture, ticket = _reader.playbackTicket = PlaybackFocus.instance.request();
    bool current() => mounted && identical(document, d) && PlaybackFocus.instance.current(ticket) &&
        ModalRoute.isCurrentOf(context) != false;
    final base = '/api/lectures/${Uri.encodeComponent(id)}';
    try {
      var recording = _primaryRecording(d, id);
      if (recording == null) {
        final details = await widget.api.get(base) as Map;
        if (!current()) return;
        final path = (details['assets'] as List? ?? []).whereType<Map>()
            .where((a) => a['kind'] == 'video').firstOrNull?['path'];
        recording = d.cards.where((c) => c.type == 'video' && d.visible(c.layer) &&
            c.sourceLectureId == id && c.originalPath.isNotEmpty && c.originalPath == path).firstOrNull;
        final course = widget.host.player?.lecture?.courseId;
        if (recording == null && (course == null || course.isEmpty || details['lecture']?['course_id'] != course)) {
          _toast(l10n.studyEvidenceMissing);
          return;
        }
      }
      final lines = await widget.api.get('$base/transcript', {
        'from_ms': '${citation.from}', 'to_ms': '${citation.to}',
      }) as List;
      if (!current()) return;
      if (!citation.matchesTranscript(lines)) {
        _toast(l10n.studyEvidenceStale);
        return;
      }
      if (recording != null && d.cards.contains(recording) && d.visible(recording.layer)) {
        await _followRecording(d, recording, citation.from, ticket: ticket);
      } else if (mounted && recording == null) {
        openRef(context, TimeRef(id, citation.from ~/ 1000), lectureId: widget.host.player?.lectureId ?? '');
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
        await _localVideoKeys[card.id]?.currentState?.play(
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
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: widget.close),
        title: Text(widget.title),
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
      ),
      bottomNavigationBar: widget.footer,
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
          if (widget.aside case final aside?)
            Flexible(
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: CloseButton(onPressed: widget.closeAside),
                  ),
                  Expanded(child: aside),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
