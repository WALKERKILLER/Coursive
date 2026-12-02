part of 'study_canvas.dart';

extension _StudyCardView on StudyCanvasState {
  void _setCardCollapsed(StudyCard card, bool collapsed) {
    if (card.passageLinked) {
      _foldPassage(card, collapsed);
      return;
    }
    if (collapsed) card.expandedH = card.rect.height;
    final minHeight = card.type == 'conversation' ? 160.0 : 240.0;
    card
      ..collapsed = collapsed
      ..rect = Rect.fromLTWH(
        card.rect.left,
        card.rect.top,
        card.rect.width,
        collapsed ? 60 : math.max(minHeight, card.expandedH),
      );
  }

  bool _keepCardBody(StudyCard card) {
    if (_runningAside(card)) return true;
    if (_reader.isOpen && card.type != 'text' && card.type != 'conversation') return false;
    return _view.visibility.showsDetail(card.visualBounds);
  }

  bool _runningAside(StudyCard card) =>
      card.passageAside && _archive.bodies[card.id]?.currentState?.busy == true;

  Widget _overviewCard(StudyCard card) {
    final chrome = StudyChrome.of(context);
    return DecoratedBox(
      key: ValueKey('study-overview/${card.id}'),
      decoration: BoxDecoration(
        color: chrome.paper,
        borderRadius: BorderRadius.circular(Corners.lg),
        border: Border.all(color: _selected.cardIds.contains(card.id) ? chrome.accent : chrome.line),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.md),
            child: Text(_cardHeader(card), maxLines: 2, overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
          )),
          Align(alignment: Alignment.topRight, child: IconButton(
            tooltip: l10n.studyOpenMaterial,
            icon: const Icon(Icons.open_in_full_rounded),
            onPressed: () => _openMaterialReader(card),
          )),
        ],
      ),
    );
  }

  Widget _card(StudyCard c) {
    final d = document!,
        selected = !_captureSession.rendering && _selected.cardIds.contains(c.id),
        chrome = StudyChrome.of(context),
        cs = Theme.of(context).colorScheme;
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(Corners.lg),
      side: BorderSide(
        color: selected
            ? chrome.accent
            : cs.onSurface.withValues(alpha: _dark ? .12 : .08),
        width: selected ? 2 : 1,
      ),
    );
    Widget action(String tooltip, IconData icon, VoidCallback? onPressed) {
      final button = IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          iconSize: 16,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 32, height: 32),
          padding: EdgeInsets.zero,
          color: cs.onSurfaceVariant,
          icon: Icon(icon),
        );
      return c.passageLinked ? SizedBox(width: _passageActionWidth, child: button) : button;
    }
    final pdfColumn = c.type == 'pdfdoc' && c.pdfColumn.isNotEmpty;
    final compactHeader = c.contentRect.width / c.contentScale < 240 || (c.passageLinked && c.collapsed);
    final fitPassage = c.passageLinked && !c.collapsed && c.expandedH <= 0;
    // Rare actions live in one menu so the header never runs out of room.
    final more = <(String, IconData, VoidCallback?)>[
      if (compactHeader && c.passageNote)
        (l10n.studyEditAnnotation, Icons.edit_outlined, () {
          if (c.collapsed) _togglePassage(c);
          _update(() { _editingPassage = c.id; _passageEditCheckpoint = null; });
        }),
      if (compactHeader && c.type != 'conversation')
        (l10n.studyCardAsk, Icons.add_comment_outlined,
            () => _askAboutCard(c)),
      if (compactHeader && c.type == 'lecture')
        (l10n.studyShelfFromVideo, Icons.subtitles_outlined, () => _toggleShelf(_ShelfTab.transcript)),
      if (d.editable(c.layer)) (l10n.commonRename, Icons.drive_file_rename_outline, () => _renameCard(c)),
      (l10n.cardMemory,Icons.psychology_outlined,()=>_cardMemory(c)),
      if(c.origin case final origin?) (l10n.canvasOrigin,Icons.call_split,()=>openCardLocation(context,widget.api,origin['canvas_id'],origin['card_id'])),
      if (!c.generated)
        for (final source in c.sources.skip(c.passageLinked ? 1 : 0))
          (
            l10n.studySelectionSource(
              source.page > 0 ? '${source.kind} · ${source.page}' : source.kind,
            ),
            Icons.link,
            () => _focusSource(source),
          ),
      if (!pdfColumn && !c.passageLinked && c.quarterTurns == 0)
        (
          c.collapsed ? l10n.studyCardExpand : l10n.studyCardCollapse,
          c.collapsed ? Icons.unfold_more_rounded : Icons.unfold_less_rounded,
          () {
            _update(() => _setCardCollapsed(c, !c.collapsed));
            _scheduleViewport();
            _scene.value++;
          },
        ),
      if (c.pdfColumn.isNotEmpty)
        (
          l10n.studyCardFoldColumn,
          Icons.vertical_align_center_rounded,
          _importing ? null : () => _collapsePDFColumn(c.pdfColumn),
        ),
      if (c.type == 'text' && !c.fileCard && !c.passageNote)
        (
          c.markdownReader ? l10n.studyEditMarkdown : l10n.studyEditText,
          Icons.edit_outlined,
          () => _text(c),
        ),
      if (d.canRemoveCard(c))
        (
          l10n.studyCardDelete,
          Icons.delete_outline_rounded,
          () => _removeCards({c.id}),
        ),
    ];
    return IgnorePointer(
      ignoring: !d.editable(c.layer),
      child: Container(
        decoration: ShapeDecoration(
          color: chrome.paper,
          shape: shape,
          // Dark cards separate by a tonal step; a shadow would only muddy.
          shadows: _dark
              ? null
              : [
                  BoxShadow(
                    color: chrome.shadow.withValues(
                      alpha: selected ? .045 : .08,
                    ),
                    blurRadius: selected ? 8 : 14,
                    offset: const Offset(0, 3),
                  ),
                ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            SizedBox(
              height: 36,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.family == StudyCardFamily.recording
                      ? chrome.accentSoft
                      : Colors.transparent,
                  border: Border(
                    bottom: BorderSide(
                      color: cs.onSurface.withValues(alpha: .08),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: Space.md),
                    if (!compactHeader && c.type != 'text') ...[
                      Icon(
                        switch (c.type) {
                          'lecture' || 'video' => Icons.smart_display_outlined,
                          'conversation' => Icons.forum_outlined,
                          'image' => Icons.image_outlined,
                          'note' ||
                          'explanation' ||
                          'knowledge' => Icons.lightbulb_outline_rounded,
                          'practice' => Icons.quiz_outlined,
                          _ => Icons.description_outlined,
                        },
                        size: 16,
                        color: c.type == 'conversation'
                            ? cs.primary
                            : cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: Space.sm),
                    ],
                    Expanded(
                      child: Tooltip(
                        message: _cardHeader(c),
                        ignorePointer: true,
                        waitDuration: const Duration(milliseconds: 600),
                        child: Text(
                          _cardHeader(c),
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(color: chrome.ink),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    Row(
                      key: _reader.cardHeaderActions.putIfAbsent(
                        c.id,
                        () => GlobalKey(),
                      ),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!compactHeader && c.type == 'lecture')
                          KeyedSubtree(
                            key: const ValueKey('study-video-shelf'),
                            child: action(l10n.studyShelfFromVideo, Icons.subtitles_outlined, () => _toggleShelf(_ShelfTab.transcript)),
                          ),
                        action(l10n.studyOpenMaterial, Icons.open_in_full_rounded, () => _openMaterialReader(c)),
                        if (_inlinePDF && c.type == 'pdfdoc')
                          PopupMenuButton<String>(
                            tooltip: l10n.pdfCardView,
                            style: _canvasToolFeedback(context),
                            iconSize: 17,
                            icon: const Icon(Icons.view_carousel_outlined),
                            enabled: !_importing,
                            onSelected: (view) => _setPDFView(c, view),
                            itemBuilder: (_) => [
                              for (final entry in {
                                'scroll': l10n.pdfCardScroll,
                                'paged': l10n.pdfCardPaged,
                                'column': l10n.pdfCardColumns,
                              }.entries)
                                CheckedPopupMenuItem(
                                  value: entry.key,
                                  checked:
                                      entry.key ==
                                      (pdfColumn
                                          ? 'column'
                                          : c.pdfPaged
                                          ? 'paged'
                                          : 'scroll'),
                                  child: Text(entry.value),
                                ),
                            ],
                          ),
                        if (!_inlinePDF &&
                            c.type == 'pdfdoc' &&
                            (c.pdfColumn.isEmpty ||
                                d.pdfPages(c.id).length < c.pageCount))
                          action(
                            c.pdfColumn.isEmpty ? l10n.studyExpandPageColumn : l10n.studyResumePageColumn,
                            Icons.view_agenda_outlined,
                            _importing ? null : () => _expandPDFColumn(c),
                          ),
                        if (c.passageLinked && c.sources.isNotEmpty)
                          action(
                            l10n.studyBackToPassage,
                            Icons.reply_rounded,
                            () => _focusSource(c.sources.first),
                          ),
                        if (c.passageLinked)
                          action(c.collapsed ? l10n.studyCardExpand : l10n.studyCardCollapse,
                              c.collapsed ? Icons.unfold_more_rounded : Icons.unfold_less_rounded,
                              () => _togglePassage(c)),
                        if (c.passageNote && !compactHeader)
                          action(
                            _editingPassage == c.id
                                ? l10n.commonSave
                                : l10n.studyEditAnnotation,
                            _editingPassage == c.id
                                ? Icons.check
                                : Icons.edit_outlined,
                            () => _update(() {
                              _editingPassage = _editingPassage == c.id
                                  ? null
                                  : c.id;
                              _passageEditCheckpoint = null;
                            }),
                          ),
                        if (!compactHeader && c.type != 'conversation')
                          Draggable<String>(
                            data: c.id,
                            feedback: Material(
                              type: MaterialType.transparency,
                              child: GlassSurface(
                                depth: GlassDepth.float,
                                radius: Corners.full,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: Space.md,
                                  vertical: Space.sm,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.add_comment_outlined,
                                      size: 16,
                                      color: cs.primary,
                                    ),
                                    const SizedBox(width: Space.sm),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 220,
                                      ),
                                      child: Text(
                                        _cardHeader(c),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            child: action(
                              l10n.studyCardAsk,
                              Icons.add_comment_outlined,
                              () => _askAboutCard(c),
                            ),
                          ),
                        if (more.isNotEmpty)
                          MenuAnchor(
                            menuChildren: [
                              for (final (label, icon, run) in more)
                                MenuItemButton(
                                  leadingIcon: Icon(icon, size: 18),
                                  onPressed: run,
                                  child: Text(label),
                                ),
                            ],
                            builder: (context, menu, _) => action(
                              l10n.studyCardMore,
                              Icons.more_horiz_rounded,
                              () => menu.isOpen ? menu.close() : menu.open(),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(width: Space.sm),
                  ],
                ),
              ),
            ),
            Expanded(
              child: OverflowBox(
                alignment: c.passageLinked ? Alignment.topCenter : Alignment.center,
                minHeight: fitPassage ? 0 : c.collapsed ? math.max(480, c.expandedH) - 56 : null,
                maxHeight: fitPassage ? _passageMaxHeight - _passageHeaderHeight : c.collapsed ? math.max(480, c.expandedH) - 56 : null,
                child: Offstage(
                  offstage: c.collapsed,
                  child: IgnorePointer(
                    ignoring:
                        (_palette.tool == StudyTool.region && !(_captureSession.drag != null && c.passageAside)) ||
                        (_palette.tool == StudyTool.pan && c.readingSurface),
                    child: _readerOwnsBody(c) || (c.collapsed && !c.passageAside)
                        ? const SizedBox.shrink()
                        : _inlineMaterial(d, c, fitPassage: fitPassage),
                  ),
                ),
              ),
            ),
            if (!c.passageLinked) SizedBox(
              height: 16,
              child: Align(
                alignment: Alignment.bottomRight,
                child: c.quarterTurns != 0
                    ? null
                    : Icon(
                        Icons.south_east,
                        size: 12,
                        color: selected ? chrome.accent : chrome.inkFaint,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
