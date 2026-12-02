part of 'study_canvas.dart';

extension _StudyShelf on StudyCanvasState {
  /// The shelf sits beside the canvas on wide windows and above the bottom
  /// edge on phones, where dragging needs a long press.
  bool get _shelfSide => _view.size.width >= 720;

  void _toggleShelf([_ShelfTab? tab]) => _update(() =>
    _drawer.toggle(tab, _ShelfTab.files));

  Widget _shelf() {
    final tab = _drawer.tab;
    // Built once first opened, so it can slide away with its content.
    final shown = tab ?? _drawer.lastTab;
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
    if (!d.editable(d.activeLayer)) {
      _toast(l10n.studyPickLayer);
      return;
    }
    at ??= _world(_view.size.center(Offset.zero));
    switch (a.kind) {
      case 'folder-file':
        await _import(folderFile:a.data as String, at:at);
        return;
      case 'file':
        await _import(courseware: a.data as String, wholeCourse: true, at: at);
        return;
    }
    StudyCard? card;
    try {
      card = switch (a.kind) {
        'segments' => _transcriptCard(a.data as List<Segment>, at),
        'quiz' => await _practiceCard(a.data as String, at),
        'note' => await _noteCard(a.data as String, at),
        _ => null,
      };
    } catch (e) {
      _toast(l10n.studyShelfLoadFailed('$e'));
      return;
    }
    if (card == null || !mounted) return;
    if (d.cards.length >= 2000) {
      _toast(l10n.studyCardLimit);
      return;
    }
    d.checkpoint();
    d.cards.add(card);
    d.changed();
    _update(
      () => _selected.cardIds
        ..clear()
        ..add(card!.id),
    );
  }

  StudyCard _transcriptCard(List<Segment> all, Offset at, {String objectId = 'lecture'}) {
    // Eight lines a paragraph, within the 32 blocks a card holds.
    final segments = all.take(256).toList();
    final blocks = <StudyBlock>[
      for (var i = 0; i < segments.length; i += 8)
        StudyBlock(
          type: 'paragraph',
          text: [
            for (final s in segments.skip(i).take(8))
              '${fmtClock(s.startMs)}  ${s.text}',
          ].join('\n'),
        ),
    ];
    if (all.length > segments.length) {
      blocks.add(
        StudyBlock(
          type: 'paragraph',
          text: l10n.studyTranscriptExcerpt(segments.length),
        ),
      );
    }
    final first = segments.first, last = segments.last;
    final quote = first.text;
    return StudyCard(
      id: studyId(),
      type: 'note',
      layer: document!.activeLayer,
      rect: Rect.fromCenter(center: at, width: 420, height: 320),
      title: l10n.studyTranscriptTitle(
        '${fmtClock(first.startMs)}–${fmtClock(last.endMs)}',
      ),
      blocks: blocks,
      sources: [
        StudyAnchor(
          id: studyId(),
          objectId: objectId,
          kind: 'video',
          workspaceId: widget.host.workspaceId,
          timeStartMs: first.startMs,
          timeEndMs: math.max(first.startMs, last.endMs),
          quote: quote.substring(0, math.min(200, quote.length)),
        ),
      ],
    );
  }

  Future<StudyCard?> _practiceCard(String id, Offset at) async {
    final quiz = Quiz(
      ((await widget.api.get('/api/quizzes/${Uri.encodeComponent(id)}')) as Map)
          .cast<String, dynamic>(),
    );
    if (!mounted || quiz.questions.isEmpty) return null;
    const letters = 'ABCDEFGH';
    return StudyCard(
      id: studyId(),
      type: 'practice',
      layer: document!.activeLayer,
      rect: Rect.fromCenter(center: at, width: 520, height: 560),
      title: quiz.title,
      blocks: [
        for (final (i, q) in quiz.questions.take(32).indexed)
          StudyBlock(
            type: 'exercise',
            text: [
              '${i + 1}. ${q.stem}',
              for (final (j, o) in q.options.take(8).indexed)
                '${letters[j]}. ${o.text}',
            ].join('\n'),
            hint: q.hint,
            answer: q.answer >= 0 && q.answer < q.options.length
                ? [
                    l10n.studyAnswerLabel(letters[q.answer]),
                    q.options[q.answer].rationale,
                  ].where((s) => s.isNotEmpty).join('\n')
                : '',
          ),
      ],
    );
  }

  Future<StudyCard?> _noteCard(String id, Offset at) async {
    final note = Note(
      ((await widget.api.get('/api/notes/${Uri.encodeComponent(id)}')) as Map)
          .cast<String, dynamic>(),
    );
    if (!mounted) return null;
    if (!widget.standalone && note.lectureId == widget.ctl.lectureId && RegExp(r'^lesson-[a-f0-9]{32}$').hasMatch(id)) {
      return StudyCard(id: studyId(), type: 'text', layer: document!.activeLayer, generation: 'lesson-note',
        documentId: id, rect: Rect.fromCenter(center: at, width: 540, height: 500), title: note.title, text: note.body);
    }
    final blocks = studyBlocksFromMarkdown(note.body);
    return StudyCard(
      id: studyId(),
      type: 'note',
      layer: document!.activeLayer,
      rect: Rect.fromCenter(center: at, width: 480, height: 420),
      title: note.title.isEmpty ? l10n.studyShelfNotes : note.title,
      blocks: blocks.isEmpty ? [StudyBlock(type: 'paragraph')] : blocks,
    );
  }
}

/// Headings, lists, steps, code and paragraphs from a note's Markdown, within
/// the 32 blocks a card holds; anything past that joins the last paragraph.
List<StudyBlock> studyBlocksFromMarkdown(String text) {
  final out = <StudyBlock>[];
  final para = <String>[];
  List<String>? items;
  String? kind;
  void flush() {
    if (para.isNotEmpty) {
      out.add(StudyBlock(type: 'paragraph', text: para.join('\n')));
      para.clear();
    }
    if (items != null && items!.isNotEmpty) {
      out.add(StudyBlock(type: kind!, items: items!.take(30).toList()));
    }
    items = null;
  }

  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trimRight();
    if (line.trimLeft().startsWith('```')) {
      flush();
      final language = line.trimLeft().substring(3).trim();
      final code = <String>[];
      while (++i < lines.length && !lines[i].trimLeft().startsWith('```')) {
        code.add(lines[i]);
      }
      out.add(
        StudyBlock(type: 'code', text: code.join('\n'), language: language),
      );
      continue;
    }
    final heading = RegExp(r'^#{1,6}\s+(.*)').firstMatch(line);
    final bullet = RegExp(r'^\s*[-*+]\s+(.*)').firstMatch(line);
    final step = RegExp(r'^\s*\d+[.)]\s+(.*)').firstMatch(line);
    if (heading != null) {
      flush();
      out.add(StudyBlock(type: 'heading', text: heading.group(1)!));
    } else if (bullet != null || step != null) {
      final k = bullet != null ? 'list' : 'steps';
      if (para.isNotEmpty || kind != k) flush();
      kind = k;
      (items ??= []).add((bullet ?? step)!.group(1)!);
    } else if (line.trim().isEmpty) {
      flush();
    } else {
      if (items != null) flush();
      para.add(line);
    }
  }
  flush();
  if (out.length > 32) {
    final rest = out.sublist(31).map((b) => b.plainText).join('\n\n');
    out
      ..removeRange(31, out.length)
      ..add(StudyBlock(type: 'paragraph', text: rest));
  }
  return out;
}
