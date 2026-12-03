part of 'study_canvas.dart';

/// The zoom capsule's offset from the corner and its approximate width.
const studyZoomInset = Space.md;
const studyZoomWidth = 172.0;

/// General chats live in conversation files. Older documents can use a distinct
/// object ID for their history entry. Only a passage aside has canvas geometry.
class _CanvasThread {
  const _CanvasThread(this.id, this.conversationId, this.title, [this.aside]);

  factory _CanvasThread.fromCard(StudyCard card) => _CanvasThread(
    card.id,
    card.conversationId,
    card.title,
    card.passageAside ? card : null,
  );

  final String id, conversationId, title;
  final StudyCard? aside;
  // Markdown text selections carry an md- locator and literal UTF-16 offsets.
  // Lasso anchors use the daemon's source IDs and retain their own region query.
  StudyAnchor? get passage =>
      aside?.sources.where((a) => a.id.startsWith('md-')).firstOrNull;
}

extension _CanvasThreads on StudyCanvasState {
  List<_CanvasThread> get _threads {
    final legacy =
        document?.cards
            .where((card) => card.type == 'conversation' && !card.passageAside)
            .map(_CanvasThread.fromCard) ??
        const <_CanvasThread>[];
    final known = legacy.map((thread) => thread.conversationId).toSet();
    return [
      ...legacy,
      ..._archive.threads.values.where((t) => !known.contains(t.conversationId)),
    ];
  }

  _CanvasThread _sidebarThread(String id) =>
      _CanvasThread(id, id, l10n.studyThreadTitle(_threads.length + 1));

  Future<void> _loadSidebarThreads() async {
    try {
      final ids = await widget.api.canvasSidebarThreads(widget.host.id) as List;
      if (!mounted || ids.isEmpty) return;
      _update(() {
        for (final id in ids.whereType<String>()) {
          _archive.threads.putIfAbsent(id, () => _sidebarThread(id));
        }
      });
    } on Exception {
      // The threads embedded in older canvas documents are still available.
    }
  }

  Widget _conversationArchive() {
    if (_archive.current == null) return const SizedBox.shrink();
    final thread = _threads.where((t) => t.id == _archive.current).firstOrNull;
    if (thread == null) return const SizedBox.shrink();
    return Positioned.fill(
      child: Offstage(
        offstage: !_archive.open,
        child: TickerMode(
          enabled: _archive.open,
          child: _ConversationBody(
            key: _archive.bodies.putIfAbsent(
              thread.id,
              () => GlobalKey<_ConversationBodyState>(),
            ),
            owner: this,
            thread: thread,
          ),
        ),
      ),
    );
  }

  void _closeArchive() => _update(_archive.close);

  /// Reuse the sidecar (including unsent text and image attachments). Opening
  /// history never creates a card. Only this explicit action places the aside.
  void _resumeArchivedThread(_CanvasThread thread, Map query) {
    final d = document;
    if (d == null) return;
    final existing = d.cards
        .where(
          (c) => c.passageAside && c.conversationId == thread.conversationId,
        )
        .firstOrNull;
    if (existing != null) {
      if (!d.visible(existing.layer)) {
        _toast(l10n.studyLayerUnavailable);
        return;
      }
      if (existing.collapsed) _foldPassage(existing, false);
      _closeArchive();
      _revealCard(existing);
      return;
    }
    if (!d.editable(d.activeLayer) || d.cards.length >= 2000) {
      _toast(
        d.editable(d.activeLayer) ? l10n.studyCardLimit : l10n.studyLocked,
      );
      return;
    }
    final bound = (query['objects'] as List? ?? const [])
        .whereType<String>()
        .toSet();
    final source = d.cards
        .where(
          (c) =>
              c.onCanvas &&
              bound.contains(c.id) &&
              d.visible(c.layer) &&
              c.visualBounds.overlaps(_visibleWorld),
        )
        .firstOrNull;
    final aside = StudyCard(
      id: studyId(),
      type: 'conversation',
      generation: 'markdown-aside',
      conversationId: thread.conversationId,
      title: thread.title,
      layer: d.activeLayer,
      rect: _placeNear(source?.visualBounds, const Size(440, 440)),
    );
    d.checkpoint();
    d.cards.add(aside);
    d.changed();
    _closeArchive();
    _revealCard(aside);
  }

  Future<void> _startAside({
    String? send,
    bool allowImages = false,
    bool captureRegion = true,
    String? task,
    StudySnapshot? snapshot,
    Map<String, dynamic>? sourceQuery,
    StudyCard? beside,
    StudyAnchor? passageAnchor,
    Rect? selectionBounds,
  }) async {
    final d = document;
    if (d == null) return;
    if (beside == null && selectionBounds == null) return;
    final layer = beside?.layer ?? d.activeLayer;
    final edit = d.edit;
    if (!d.editable(layer) || d.cards.length >= 2000) {
      final reason = d.editable(layer) ? l10n.studyCardLimit : l10n.studyLocked;
      if (selectionBounds != null) throw FormatException(reason);
      _toast(reason);
      return;
    }
    var query = sourceQuery ?? _selectedQuery();
    if (studySourceCount(query) > maxStudySources) {
      if (selectionBounds != null) {
        throw FormatException(l10n.studySelectionSourceLimit);
      }
      _toast(l10n.studySelectionSourceLimit);
      return;
    }
    // With 「看图」 off no screenshot is taken at all; with it on the region
    // is one immutable attachment, exactly as shown.
    snapshot ??= allowImages && captureRegion && _selected.region != null
        ? await _prepareSelectionSnapshot()
        : null;
    if (snapshot?.query != null) {
      query = Map<String, dynamic>.from(snapshot!.query!);
    }
    final List<StudyAnchor> anchors;
    if (passageAnchor != null) {
      anchors = [passageAnchor];
    } else {
      final sources = snapshot == null
          ? await _selectionSources(query)
          : (snapshot.selection['sources'] as List).whereType<Map>().map(
              StudyAnchor.fromJson,
            );
      // Plugin and grouping objects need not supply a persistable source anchor.
      const supported = {
        'pdf',
        'text',
        'image',
        'video',
        'ink',
        'note',
        'explanation',
        'knowledge',
        'practice',
      };
      anchors = sources
          .where((source) => supported.contains(source.kind))
          .toList();
      if (!mounted ||
          !identical(document, d) ||
          d.edit != edit ||
          (selectionBounds != null && _selected.bounds != selectionBounds) ||
          (beside != null && !d.cards.contains(beside))) {
        throw FormatException(l10n.studySelectionChanged);
      }
      if (anchors.isEmpty) {
        throw FormatException(l10n.studySelectionNeedsSource);
      }
      final ink = anchors.where((anchor) => anchor.kind == 'ink').firstOrNull;
      if (ink != null && selectionBounds != null) {
        final bounds = d.linkedInkBounds(ink.strokeIds);
        final crop = bounds?.intersect(selectionBounds);
        anchors.remove(ink);
        anchors.insert(
          0,
          bounds != null && crop != null && !crop.isEmpty && crop != bounds
              ? StudyAnchor.fromJson(
                  ink.json(),
                  inkRegion: _normalizeRegion(crop, bounds),
                )
              : ink,
        );
      }
    }
    if (!mounted || !identical(d, document)) return;
    final topic = (passageAnchor?.quote ?? beside?.title ?? send ?? '').trim();
    final card = StudyCard(
      id: studyId(),
      type: 'conversation',
      layer: layer,
      generation: 'markdown-aside',
      sources: anchors,
      rect: _placeNear(
        beside?.visualBounds ?? selectionBounds,
        const Size(440, 440),
      ),
      title: topic.isEmpty
          ? l10n.studyHandoutAside
          : '${l10n.studyHandoutAside} · ${topic.characters.take(40)}',
      conversationId: studyId(),
    );
    d.checkpoint();
    d.cards.add(card);
    d.changed();
    final thread = _CanvasThread.fromCard(card);
    _archive.initialData[thread.id] = {
      'query': query,
      'visuals': <Map<String, dynamic>>[],
      'snapshot': snapshot,
      'allow_images': allowImages,
      if (send != null && send.trim().isNotEmpty) 'send': send.trim(),
      'task': ?task,
    };
    _revealCard(card);
  }

  /// A place for a new node at the right of what is in view, clear of cards.
  Rect _freeSpot(Size size) {
    final view = _visibleWorld;
    var rect = Rect.fromLTWH(
      view.right - size.width - 48 / document!.zoom,
      view.top + 96 / document!.zoom,
      size.width,
      size.height,
    );
    for (
      var i = 0;
      i < 60 &&
          document!.cards.any(
            (c) => c.onCanvas && c.visualBounds.inflate(16).overlaps(rect),
          );
      i++
    ) {
      rect = rect.shift(Offset(0, size.height + 24));
    }
    return rect;
  }

  String? _handoutBrief(String question) {
    final prompt = l10n.studyHandoutPrompt;
    return question.startsWith(prompt)
        ? question.substring(prompt.length).trim()
        : null;
  }

  /// Keeps an answer, or a reviewed outline's [text], as an editable card
  /// linked to its turn and its sources.
  void _pinAnswer(
    Map turn,
    String conversation, {
    String? text,
    String? title,
  }) {
    final d = document;
    final answer = (text ?? studyPlainAnswer('${turn['answer'] ?? ''}')).trim();
    if (d == null || answer.isEmpty || !d.editable(d.activeLayer)) return;
    final pinned = _pinnedCard(turn, conversation, const []);
    if (pinned != null) {
      _revealCard(pinned);
      return;
    }
    if (d.cards.length >= 2000) {
      _toast(l10n.studyCardLimit);
      return;
    }
    final question = '${turn['question'] ?? l10n.studyAnswerTitle}';
    var cardTitle = title ?? question;
    var cardText = answer;
    var blocks = <StudyBlock>[];
    if (title == null && _handoutBrief(question) != null) {
      cardTitle = l10n.studyQuickHandout;
      final heading = RegExp(r'^# +([^\n]+)\n').firstMatch(answer);
      if (heading != null && answer.substring(heading.end).trim().isNotEmpty) {
        cardTitle = heading.group(1)!.trim();
        cardText = answer.substring(heading.end).trimLeft();
      }
      blocks = _handoutBlocks(cardText);
    }
    // Course passages have no card here until followed; the pin keeps the
    // canvas sources it can lead back to.
    final evidence = studyTurnEvidence(turn)
        ?.where((e) => e['course_source'] == null);
    final seen = <String>{};
    final anchors = [
      for (final a
          in evidence?.map((e) => e['anchor']) ??
              ((turn['result'] as Map?)?['sources'] as List? ?? []))
        if (a is Map && seen.add(jsonEncode(a))) StudyAnchor.fromJson(a),
    ].take(24).toList();
    final source = d.cards
        .where((c) => anchors.any((a) => a.objectId == c.id))
        .firstOrNull;
    final rect = _placeNear(source?.rect, const Size(400, 300));
    d.checkpoint();
    d.cards.add(
      StudyCard(
        id: studyId(),
        type: blocks.isEmpty ? 'markdown' : 'practice',
        layer: d.activeLayer,
        rect: rect,
        title: cardTitle.characters.take(60).toString(),
        text: blocks.isEmpty ? cardText : '',
        blocks: blocks,
        generation: studyPinGeneration(conversation, '${turn['id']}'),
        sources: anchors,
      ),
    );
    d.changed();
    // Pinning is an explicit placement action; carry the view to the card.
    _reveal(rect);
    _update(() => _archive.open = false);
    FocusManager.instance.primaryFocus?.unfocus();
    _toast(l10n.studyAnswerPinned);
  }

  List<StudyBlock> _handoutBlocks(String text) {
    final sections = <RegExpMatch>[];
    String? fence;
    final lines = RegExp(r'^ {0,3}(`{3,}|~{3,}|## )[^\n]*', multiLine: true);
    for (final line in lines.allMatches(text)) {
      final prefix = line.group(1)!;
      if (fence == null && prefix == '## ') {
        sections.add(line);
      } else if (prefix != '## ') {
        if (fence == null) {
          fence = prefix;
        } else if (prefix.startsWith(fence) &&
            line.group(0)!.trim() == prefix) {
          fence = null;
        }
      }
    }
    final blocks = <StudyBlock>[];
    var offset = 0;
    var questions = 0;
    for (var i = 0; i < sections.length && questions < 2; i++) {
      final section = sections[i];
      if (section.group(0)!.trim() != '## 自测') continue;
      final end = i + 1 < sections.length ? sections[i + 1].start : text.length;
      final question = text.substring(section.end, end).trim();
      if (question.isEmpty || question.length > 1000) continue;
      final prose = text.substring(offset, section.start).trim();
      if (prose.isNotEmpty) {
        blocks.add(StudyBlock(type: 'paragraph', text: prose));
      }
      blocks.add(StudyBlock(type: 'exercise', text: question));
      questions++;
      offset = end;
    }
    if (blocks.isEmpty) return blocks;
    final rest = text.substring(offset).trim();
    if (rest.isNotEmpty) blocks.add(StudyBlock(type: 'paragraph', text: rest));
    // An unusually long answer still fits a text card if it exceeds the
    // existing per-block budget on practice cards.
    if (blocks.any((b) => utf8.encode(b.text).length > 48000)) return [];
    return blocks;
  }

  Future<void> _askAboutHandout(
    StudyCard card,
    int index, {
    required bool review,
  }) {
    final question = card.blocks[index].text;
    final answer = card.responses['$index']?.trim() ?? '';
    final d = document!;
    final excerpts = card.sources
        .where((a) {
          if (a.quote.isEmpty || a.end <= a.start) return false;
          final view = _evidenceView({
            'kind': 'exact_text',
            'anchor': a.json(),
          });
          return view.problem == null && view.page == 0;
        })
        .take(3)
        .map((a) => a.quote.characters.take(300).toString());
    final quoted = excerpts.isEmpty
        ? ''
        : '\n\n${l10n.studyHandoutExcerpts}\n${excerpts.join('\n\n')}';
    return _selectionJob(
      () => _startAside(
        beside: card,
        sourceQuery: {
          'revision': d.revision,
          'objects': [card.id],
          'selection': <String, dynamic>{},
        },
        send: review
            ? '${l10n.studyHandoutReviewPrompt}\n\n${l10n.studyHandoutQuestion}\n$question\n\n${l10n.studyHandoutMyAnswer}\n$answer$quoted'
            : null,
      ),
    );
  }

  /// A free place beside [source] (right, below, then left), clear of cards
  /// and ink; otherwise the next free spot in view.
  Rect _placeNear(Rect? source, Size size) {
    final d = document!;
    if (source == null) return _freeSpot(size);
    bool free(Rect r) =>
        !d.cards.any(
          (c) =>
              c.onCanvas &&
              d.visible(c.layer) &&
              c.visualBounds.inflate(16).overlaps(r),
        ) &&
        !d.strokes.any((s) => d.visible(s.layer) && s.bounds.overlaps(r));
    const gap = 24.0;
    for (final start in [
      Rect.fromLTWH(source.right + gap, source.top, size.width, size.height),
      Rect.fromLTWH(source.left, source.bottom + gap, size.width, size.height),
      Rect.fromLTWH(
        source.left - gap - size.width,
        source.top,
        size.width,
        size.height,
      ),
    ]) {
      var r = start;
      for (
        var i = 0;
        i < 8;
        i++, r = r.shift(Offset(0, size.height / 2 + gap))
      ) {
        if (free(r)) return r;
      }
    }
    return _freeSpot(size);
  }

  /// Brings [rect] into view at the current zoom when it is not already.
  void _reveal(Rect rect) {
    final d = document!;
    final view = _visibleWorld.deflate(64 / d.zoom);
    if (view.contains(rect.topLeft) && view.contains(rect.bottomRight)) return;
    _flyTo(_view.size.center(Offset.zero) - rect.center * d.zoom, d.zoom);
  }

  /// The card a turn was pinned as, found by its generation; edits keep the
  /// link. Cards pinned before generations match by text only when that
  /// answer occurs once in [turns].
  StudyCard? _pinnedCard(Map turn, String conversation, List turns) {
    final d = document;
    if (d == null) return null;
    final generation = studyPinGeneration(conversation, '${turn['id']}');
    final linked = d.cards
        .where((c) => c.pinnedAnswer && c.generation == generation)
        .lastOrNull;
    if (linked != null || turns.isEmpty) return linked;
    final answer = '${turn['answer'] ?? ''}'.trim();
    final same = turns.where(
      (t) => '${(t as Map)['answer'] ?? ''}'.trim() == answer,
    );
    if (answer.isEmpty || same.length != 1) return null;
    final plain = studyPlainAnswer(answer).trim();
    return d.cards
        .where(
          (c) =>
              c.type == 'markdown' &&
              c.generation.isEmpty &&
              (c.text == answer || c.text == plain),
        )
        .lastOrNull;
  }

  /// Selects a pinned card and carries the view to it.
  void _revealCard(StudyCard card) {
    if (_reader.current != null &&
        card.passageAside &&
        card.sources.any((source) => source.objectId == _reader.current)) {
      _update(() => _reader.aside = card.id);
      return;
    }
    _reader.current = _reader.previous = _reader.aside = null;
    _update(() {
      _selected.cardIds
        ..clear()
        ..add(card.id);
      _archive.open = false;
    });
    _scene.value++;
    _reveal(card.rect);
  }

  void _openArchive(_CanvasThread thread) => _update(() {
    _drawer.tab = null;
    _archive.current = thread.id;
    _archive.open = true;
  });
}

extension _StudyAsideSubmission on StudyCanvasState {
  Future<void> _ask() async {
    final single = _singleFrameCard;
    if (single != null && !_selected.ready) {
      _selected.bounds = _selected.region = single.visualBounds;
      _selected.polygon = single.corners;
      _selected.cropOnly = false;
      _selected.ready = true;
      _palette.tool = StudyTool.region;
    }

    if (_selected.ready &&
        _selected.bounds != null &&
        _palette.tool == StudyTool.region) {
      _update(() => _composer.open = true);
      if (_composer.allowImages && (!_hasSelectedImage || _selected.detail.strokeIds.isNotEmpty)) {
        await _previewQuickVision();
      }
    } else {
      await _openAssistantCapsule();
    }
  }

  Future<void> _sendQuickQuestion({_QuickStudyAction? action}) async {
    final text = _composer.input.text.trim();
    if ((text.isEmpty && action == null) || _composer.sending) return;
    _update(() {
      _composer.sending = true;
      _composer.error = null;
    });
    try {
      if (_selected.cardIds.isEmpty &&
          _selected.detail.objectId == null &&
          _selected.detail.strokeIds.isEmpty) {
        throw FormatException(l10n.studySelectionNeedsSource);
      }
      await _startAside(
        send: switch (action) {
          null => text,
          _QuickStudyAction.outline =>
            text.isEmpty ? l10n.outlineAsk : '${l10n.outlineAsk}：$text',
          _QuickStudyAction.handout =>
            text.isEmpty
                ? l10n.studyHandoutPrompt
                : '${l10n.studyHandoutPrompt}\n\n$text',
        },
        selectionBounds: _selected.bounds,
        task: action == null ? null : 'propose_draft',
        allowImages: _composer.allowImages,
        captureRegion: !_hasSelectedImage || _selected.detail.strokeIds.isNotEmpty,
        snapshot: _composer.allowImages ? _composer.snapshot : null,
      );
      if (!mounted) return;
      _update(() {
        _composer.sent();
        _palette.tool = StudyTool.select;
      });
    } catch (e) {
      if (mounted) _update(() => _composer.error = l10n.studyQuickSendFailed('$e'));
    } finally {
      if (mounted) _update(() => _composer.sending = false);
    }
  }
}
