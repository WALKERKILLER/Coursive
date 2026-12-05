part of 'study_canvas.dart';

extension _CanvasConversations on StudyCanvasState {
  List<StudyCard> get _threads =>
      document?.cards
          .where((c) => c.type == 'conversation')
          .toList() ??
      [];

  /// Retain conversation identities and histories without moving saved objects.
  void _adoptThreads(StudyDocument d) {
    if (!d.cards.any((c) => c.id == _activeConversation)) {
      _activeConversation = d.cards
          .where((c) => c.type == 'conversation' && (!c.canvasAside || c.sources.isEmpty))
          .lastOrNull
          ?.id;
    }
  }

  /// Attach this selection to the drawer without changing the paper or its camera.
  Future<void> _startConversation({
    String? send,
    bool bind = true,
    bool allowImages = false,
    bool captureRegion = true,
    Offset? at,
    String? task,
    StudySnapshot? snapshot,
    Map<String, dynamic>? sourceQuery,
    StudyCard? beside,
    StudyAnchor? passageAnchor,
    Rect? selectionBounds,
  }) async {
    final drawer = _drawerKey.currentState;
    if (drawer == null || document == null) return;
    drawer.open();
    drawer.beginFocus();
    try {
      final query =
          sourceQuery ?? (bind ? _selectedQuery() : <String, dynamic>{});
      if (snapshot == null && captureRegion && allowImages) {
        snapshot = await _prepareSelectionSnapshot();
      }
      if (!mounted || !drawer.mounted) return;
      final sources = snapshot?.selection['sources'] as List? ?? const [];
      final focus = <Map<String, dynamic>>[];
      if (snapshot != null) {
        var ink = sources
            .whereType<Map>()
            .where((a) => a['kind'] == 'ink')
            .firstOrNull;
        final bounds = snapshot.selection['bounds'];
        if (ink != null && bounds is List && bounds.length == 4) {
          final region = Rect.fromLTWH(
            (bounds[0] as num).toDouble(),
            (bounds[1] as num).toDouble(),
            (bounds[2] as num).toDouble(),
            (bounds[3] as num).toDouble(),
          );
          final full = document!.linkedInkBounds(
            (ink['stroke_ids'] as List? ?? []).cast<String>(),
          );
          if (full != null && full.overlaps(region)) {
            ink = StudyAnchor.fromJson(
              ink,
              inkRegion: _normalizeRegion(full.intersect(region), full),
            ).json();
          }
        }
        focus.add({
          'id': studyId(),
          'kind': 'region',
          'label': l10n.drawerRegion,
          'anchor':
              ink ??
              {
                'id': studyId(),
                'kind': 'ink',
                'region': bounds,
                'object_id': '',
              },
        });
      }
      final effective = snapshot?.query ?? query;
      final ids = <String>{
        ...(effective['objects'] as List? ?? []).whereType<String>(),
        if (beside != null) beside.id,
      };
      for (final card in document!.cards.where((c) => ids.contains(c.id))) {
        final selection =
            (query['selections'] as Map?)?[card.id] ??
            ((query['selection'] as Map?)?['object_id'] == card.id
                ? query['selection']
                : null);
        StudyAnchor? a = passageAnchor?.objectId == card.id
            ? passageAnchor
            : null;
        if (a == null &&
            selection is Map &&
            selection['start'] is int &&
            selection['end'] is int) {
          final start = selection['start'] as int,
              end = selection['end'] as int;
          if (start >= 0 && end > start && end <= card.contentText.length) {
            a = StudyAnchor(
              id: 'object-${card.id}',
              objectId: card.id,
              kind: 'text',
              start: start,
              end: end,
              quote: card.contentText
                  .substring(start, end)
                  .characters
                  .take(1800)
                  .toString(),
            );
          }
        }
        if (a == null && (card.type == 'video' || card.type == 'lecture')) {
          final ms = card.type == 'lecture'
              ? query['video_ms']
              : (query['object_video_ms'] as Map?)?[card.id];
          if (ms is int) {
            a = StudyAnchor(
              id: 'object-${card.id}',
              objectId: card.id,
              kind: 'video',
              timeStartMs: ms,
              timeEndMs: ms + 1,
            );
          }
        }
        final selected = sources
            .whereType<Map>()
            .where((a) => a['object_id'] == card.id)
            .firstOrNull;
        final page = a?.page ?? (card.type == 'pdfdoc' ? card.page : 0);
        final label = _cardHeader(card);
        focus.add({
          'id': studyId(),
          'kind': a == null ? 'card' : 'passage',
          'label': (page > 0 ? '$label · P$page' : label).characters
              .take(100)
              .toString(),
          'object_id': card.id,
          if (a != null)
            'anchor': a.json()
          else if (page > 0)
            'anchor': StudyAnchor(
              id: studyId(),
              objectId: card.id,
              kind: 'pdf',
              page: page,
            ).json()
          else 'anchor': ?selected,
          if (a != null && a.quote.isNotEmpty)
            'quote': a.quote.characters.take(1800).toString(),
        });
      }
      drawer.attach(focus, snapshot);
      if (snapshot != null) await drawer.prepareImage(snapshot);
    } catch (error) {
      if (mounted) _toast('$error');
      return;
    } finally {
      if (drawer.mounted) drawer.finishFocus();
    }
    if (drawer.mounted && send != null && send.trim().isNotEmpty) {
      await drawer.send(preset: send);
    }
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
      _toast('画布卡片已达上限');
      return;
    }
    final question = '${turn['question'] ?? 'AI 解答'}';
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
        type: blocks.isEmpty ? 'text' : 'practice',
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
    if (_focusedMaterial != null) _closeMaterialReader();
    _reveal(rect);
    FocusManager.instance.primaryFocus?.unfocus();
    _toast('已留在画布，可移动、编辑或撤销');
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
        : '\n\n讲义来源摘录\n${excerpts.join('\n\n')}';
    return _startConversation(
      sourceQuery: {
        'revision': d.revision,
        'objects': [card.id],
        'selection': <String, dynamic>{},
      },
      send: review
          ? '${l10n.studyHandoutReviewPrompt}\n\n题目\n$question\n\n我的作答\n$answer$quoted'
          : null,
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
    _flyTo(_viewport.center(Offset.zero) - rect.center * d.zoom, d.zoom);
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
              c.type == 'text' &&
              c.generation.isEmpty &&
              (c.text == answer || c.text == plain),
        )
        .lastOrNull;
  }

  /// Selects a pinned card and carries the view to it.
  void _revealCard(StudyCard card) {
    if (_focusedMaterial != null && _focusedMaterial?.id != card.id) {
      _closeMaterialReader();
    }
    final d = document!;
    if (card.canvasAside && card.collapsed && d.editable(card.layer)) {
      d.checkpoint();
      _setCardCollapsed(card, false);
      d.changed();
    }
    _update(() {
      _selection
        ..clear()
        ..add(card.id);
    });
    _scene.value++;
    if (card.passageLinked) {
      _centerInReadingArea(card.visualBounds, fromStart: true);
    } else {
      _reveal(card.rect);
    }
  }

  void _activateThread(String? id) {
    if (id == null) return;
    final card = document?.cards.where((c) => c.id == id).firstOrNull;
    if (card == null) return;
    _activeConversation = id;
    if (card.canvasAside) {
      _showPassageCard(card);
    } else {
      _openMaterialReader(card);
    }
  }
}
