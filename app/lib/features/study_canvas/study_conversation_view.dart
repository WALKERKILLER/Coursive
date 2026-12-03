part of 'study_canvas.dart';

extension _ConversationSurface on _ConversationBodyState {
  List get _previewSources => preview?['sources'] as List? ?? const [];
  bool get _waiting => loading || (data == null && error == null);

  bool get _canOfferImages =>
      data != null &&
      attachments.isEmpty &&
      pendingSnapshots.isEmpty &&
      (visuals.isNotEmpty ||
          data!['allow_images'] == true ||
          _previewSources.any(
            (s) =>
                const {'pdf', 'image', 'ink', 'video'}.contains(s['kind']) ||
                ((s['anchor'] as Map?)?['region'] as List? ?? []).isNotEmpty,
          ));

  Widget _conversationSurface(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final message = error ?? referenceNotice;
    if (widget.thread.aside case final card?) {
      final anchor = widget.thread.passage;
      if (card.collapsed && owner._reader.aside != card.id) {
        return const SizedBox.shrink();
      }
      return LayoutBuilder(
        builder: (context, bounds) => _PassageMeasure(
          onHeight: (h) => owner._fitPassage(card, h),
          child: Padding(
            padding: const EdgeInsets.all(Space.sm),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: turns.isEmpty
                      ? SingleChildScrollView(
                          primary: false,
                          child: Text(
                            anchor?.quote ?? '',
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        )
                      : _conversation(context),
                ),
                if (message != null)
                  Text(
                    message,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.error),
                  ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: math.max(0.0, bounds.maxHeight * .60 - 16),
                  ),
                  child: _composerPane(context),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Material(
      key: const ValueKey('study-conversation-archive'),
      color: cs.surface,
      child: SafeArea(
        child: Column(
          children: [
            ListTile(
              leading: BackButton(onPressed: owner._closeArchive),
              title: Text(
                widget.thread.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: TextButton.icon(
                key: const ValueKey('study-archive-resume'),
                onPressed: data == null
                    ? null
                    : () => owner._resumeArchivedThread(widget.thread, query),
                icon: const Icon(Icons.sticky_note_2_outlined),
                label: Text(l10n.studyArchiveContinue),
              ),
            ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 840),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Space.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _waiting
                              ? const Center(child: CircularProgressIndicator())
                              : turns.isEmpty
                              ? Center(
                                  child: Text(message ?? l10n.studyThreadEmpty),
                                )
                              : _conversation(context),
                        ),
                        if (input.text.isNotEmpty || attachments.isNotEmpty)
                          Flexible(
                            child: SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    l10n.studyArchiveDraft,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall,
                                  ),
                                  if (input.text.isNotEmpty)
                                    SelectableText(input.text),
                                  Wrap(
                                    children: [
                                      for (final a in attachments.cast<Map>())
                                        _Shot(
                                          key: ValueKey(
                                            'study-shot-${a['id']}',
                                          ),
                                          image: NetworkImage(_shotUrl(a)),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _conversation(BuildContext context) {
    final ordered = turns.reversed.toList();
    return ShaderMask(
      // The oldest messages fade into the canvas instead of being cut off.
      shaderCallback: (r) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.transparent, Colors.black],
        stops: [0, .08],
      ).createShader(r),
      blendMode: BlendMode.dstIn,
      child: ListView.builder(
        controller: _messages,
        reverse: true,
        shrinkWrap: true,
        padding: const EdgeInsets.only(top: Space.xl),
        itemCount: ordered.length,
        itemBuilder: (context, i) =>
            _turn(context, ordered[i] as Map, newest: i == 0),
      ),
    );
  }

  Widget _turn(BuildContext context, Map raw, {required bool newest}) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final (:answer, :evidence) = _answerForDisplay(raw);
    final failed =
        raw['error'] != null ||
        raw['state'] == 'interrupted' ||
        raw['state'] == 'error' ||
        raw['state'] == 'cancelled';
    final working = newest && busy && answer.isEmpty && !failed;
    final question = '${raw['question']}';
    final brief = owner._handoutBrief(question);
    final sources = ((raw['result'] as Map?)?['sources'] as List?) ?? const [];
    final conversation = widget.thread.conversationId;
    final pin = raw['state'] == 'done' && raw['task'] != 'propose_draft'
        ? _PinButton(
            key: ValueKey('study-pin-answer-${raw['id']}'),
            pinned: owner._pinnedCard(raw, conversation),
            onPin: () => owner._pinAnswer(raw, conversation),
            onShow: (card) => owner._revealCard(card),
          )
        : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: owner._view.size.width < 600 ? 280 : 460,
              ),
              child: _Well(
                radius: _innerRadius,
                color: cs.primaryContainer,
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.lg,
                  vertical: Space.md,
                ),
                child: SelectableText(
                  brief == null
                      ? question
                      : brief.isEmpty
                      ? l10n.studyQuickHandout
                      : '${l10n.studyQuickHandout} · $brief',
                  style: tt.bodyMedium?.copyWith(color: cs.onPrimaryContainer),
                ),
              ),
            ),
          ),
          if ((raw['attachments'] as List? ?? []).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Space.xs),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [
                  for (final a in (raw['attachments'] as List).cast<Map>())
                    _Shot(
                      key: ValueKey('study-turn-shot-${a['id']}'),
                      image: NetworkImage(_shotUrl(a)),
                    ),
                ],
              ),
            ),
          const SizedBox(height: Space.sm),
          if (working)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: _Well(
                radius: Corners.full,
                color: _wellOf(cs),
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.md,
                  vertical: Space.sm,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const ReadingOrb(),
                    const SizedBox(width: Space.sm),
                    Flexible(
                      child: ReadingShimmer(
                        active: true,
                        color: cs.onSurfaceVariant,
                        child: Text(
                          _stepLabel(live, _previewSources),
                          style: tt.labelLarge?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (answer.isNotEmpty)
            _Well(
              radius: _innerRadius,
              color: _wellOf(cs),
              padding: const EdgeInsets.fromLTRB(
                Space.lg,
                Space.md,
                Space.lg,
                Space.sm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectionArea(
                    contextMenuBuilder: readingSelectionMenu,
                    child: evidence == null
                        ? CoursiveMarkdown(answer)
                        : CoursiveMarkdown(
                            studyEvidenceMarkdown(answer, evidence),
                            evidenceLinks: studyEvidenceLinks(
                              evidence,
                              owner._followEvidence,
                            ),
                            evidenceBuilder: (id, _) {
                              final i = evidence.indexWhere(
                                (e) => '${e['id']}' == id,
                              );
                              return i < 0
                                  ? const SizedBox.shrink()
                                  : _CitationMark(
                                      owner: owner,
                                      evidence: evidence[i],
                                      number: i + 1,
                                    );
                            },
                          ),
                  ),
                  if (evidence != null &&
                      (raw['result'] as Map)['schema_version'] == 2 &&
                      raw['state'] == 'done')
                    Padding(
                      padding: const EdgeInsets.only(top: Space.sm),
                      child: _Provenance(
                        owner: owner,
                        evidence: evidence,
                        suggestions:
                            (raw['result'] as Map)['suggestions'] as List? ??
                            const [],
                        trailing: pin,
                        onOutline:
                            widget.thread.aside == null || busy || data == null
                            ? null
                            : outline,
                        onFollowup: widget.thread.aside == null
                            ? null
                            : (text) {
                                input.text = text;
                                input.selection = TextSelection.collapsed(
                                  offset: text.length,
                                );
                                _scheduleDraftSave();
                                _focus.requestFocus();
                              },
                      ),
                    )
                  else if (pin != null)
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: pin,
                    ),
                  if (evidence == null && sources.isNotEmpty) ...[
                    const SizedBox(height: Space.sm),
                    Wrap(
                      spacing: Space.xs,
                      runSpacing: Space.xs,
                      children: [
                        for (final source in sources.cast<Map>())
                          ActionChip(
                            avatar: const Icon(
                              Icons.my_location_rounded,
                              size: 16,
                            ),
                            label: Text(
                              '${source['label'] ?? l10n.studySourceShow}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            visualDensity: VisualDensity.compact,
                            onPressed: () => owner._focusSource(
                              StudyAnchor.fromJson(source),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          if (raw['state'] == 'pending')
            Padding(
              padding: const EdgeInsets.only(top: Space.xs),
              child: Text(
                l10n.studyLegacyOperations,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          if (failed)
            _Well(
              radius: _innerRadius,
              color: cs.errorContainer,
              padding: const EdgeInsetsDirectional.fromSTEB(
                Space.lg,
                Space.xs,
                Space.xs,
                Space.xs,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    size: 18,
                    color: cs.onErrorContainer,
                  ),
                  const SizedBox(width: Space.sm),
                  Expanded(
                    child: Text(
                      '${raw['error'] ?? l10n.studyTurnInterrupted}',
                      style: tt.bodySmall?.copyWith(color: cs.onErrorContainer),
                    ),
                  ),
                  if (widget.thread.aside != null)
                    TextButton(
                      onPressed: busy ? null : () => start(retry: raw),
                      style: TextButton.styleFrom(
                        foregroundColor: cs.onErrorContainer,
                      ),
                      child: Text(l10n.studyTurnRetry),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _shotUrl(Map attachment) => owner.widget.api.canvasAttachmentUrl(
    owner.widget.host.id,
    '${attachment['id']}',
  );

  Widget _composerPane(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final passage = widget.thread.passage;
    final sources = _previewSources.cast<Map>().where(
      (s) =>
          passage == null ||
          (s['anchor'] as Map?)?['object_id'] != passage.objectId,
    );
    final courseScope = data?['context_scope'] == 'course';
    final canChangeScope =
        data != null && !busy && (passage == null || courseScope);
    final showScope = canChangeScope || courseScope;
    return DragTarget<Object>(
      onWillAcceptWithDetails: (details) {
        if (details.data is! String && details.data is! StudySelectionDrop) {
          return false;
        }
        if (_waiting || busy) {
          return false;
        }
        _redraw(() => _hover = true);
        return true;
      },
      onLeave: (_) => _redraw(() => _hover = false),
      onAcceptWithDetails: (v) {
        _redraw(() => _hover = false);
        if (v.data case final StudySelectionDrop drop) {
          unawaited(owner._acceptSnapshot(drop, recipient: this));
        } else {
          _dropCard(v.data as String);
        }
      },
      builder: (context, _, _) => _Well(
        radius: _innerRadius,
        color: _wellOf(cs, strong: true),
        outline: _hover ? cs.primary : null,
        padding: const EdgeInsets.all(Space.sm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                primary: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (attachments.isNotEmpty || pendingSnapshots.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          Space.xs,
                          Space.xs,
                          Space.xs,
                          Space.sm,
                        ),
                        child: Wrap(
                          spacing: Space.sm,
                          runSpacing: Space.sm,
                          children: [
                            for (final a in attachments.cast<Map>())
                              _Shot(
                                key: ValueKey('study-shot-${a['id']}'),
                                image: NetworkImage(_shotUrl(a)),
                                onRemove: busy
                                    ? null
                                    : () {
                                        _redraw(() => attachments.remove(a));
                                        unawaited(save());
                                      },
                              ),
                            for (final p in pendingSnapshots)
                              _Shot(
                                key: ObjectKey(p),
                                image: MemoryImage(p.bytes),
                                uploading: p.uploading,
                                failed: p.error != null,
                                onRetry: () => attachSnapshot(p),
                                onRemove: p.uploading
                                    ? null
                                    : () => _redraw(
                                        () => pendingSnapshots.remove(p),
                                      ),
                              ),
                          ],
                        ),
                      ),
                    if (sources.isNotEmpty ||
                        showScope ||
                        (passage == null && _waiting))
                      _SourceTray(
                        sources: sources.toList(),
                        loading: _waiting,
                        reading: _readingNow(live, _previewSources),
                        onFocus: (s) => owner._focusSource(
                          StudyAnchor.fromJson(s['anchor'] as Map),
                        ),
                        onEditVideo: busy || _waiting ? null : editVideo,
                        onRemove: busy || _waiting ? null : removeSource,
                        trailing: [
                          if (showScope)
                            Padding(
                              padding: const EdgeInsetsDirectional.only(
                                end: Space.xs,
                              ),
                              child: Tooltip(
                                message: l10n.studyCourseScopeHint,
                                child: FilterChip(
                                  key: const ValueKey('study-course-scope'),
                                  avatar: const Icon(
                                    Icons.travel_explore_rounded,
                                    size: 16,
                                  ),
                                  label: Text(l10n.studyCourseScopeChip),
                                  selected: courseScope,
                                  showCheckmark: false,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: !canChangeScope
                                      ? null
                                      : (enabled) {
                                          _redraw(
                                            () => data!['context_scope'] =
                                                enabled ? 'course' : 'selected',
                                          );
                                          unawaited(save());
                                        },
                                ),
                              ),
                            ),
                          if (_canOfferImages)
                            Tooltip(
                              message: l10n.studyAllowImagesHint,
                              child: FilterChip(
                                avatar: const Icon(
                                  Icons.visibility_outlined,
                                  size: 16,
                                ),
                                label: Text(l10n.studyAllowImages),
                                selected: data!['allow_images'] == true,
                                showCheckmark: false,
                                visualDensity: VisualDensity.compact,
                                onSelected: busy ? null : _setAllowImages,
                              ),
                            ),
                          if (preview != null)
                            IconButton(
                              tooltip: l10n.studyInspectSources,
                              visualDensity: VisualDensity.compact,
                              onPressed: inspectSources,
                              icon: const Icon(
                                Icons.manage_search_rounded,
                                size: 20,
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (passage == null)
                  IconButton(
                    tooltip: l10n.studyPickSources,
                    onPressed: busy || _waiting
                        ? null
                        : data != null
                        ? pickSources
                        : load,
                    icon: Icon(
                      Icons.add_circle_outline_rounded,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                Expanded(
                  child: Focus(
                    // Enter sends, Shift+Enter breaks the line; an open IME
                    // composition keeps Enter for itself.
                    canRequestFocus: false,
                    onKeyEvent: (_, e) {
                      if (e is KeyDownEvent &&
                          e.logicalKey == LogicalKeyboardKey.escape &&
                          owner._goBack()) {
                        return KeyEventResult.handled;
                      }
                      if (e is! KeyDownEvent ||
                          (e.logicalKey != LogicalKeyboardKey.enter &&
                              e.logicalKey != LogicalKeyboardKey.numpadEnter) ||
                          HardwareKeyboard.instance.isShiftPressed ||
                          input.value.composing.isValid) {
                        return KeyEventResult.ignored;
                      }
                      start();
                      return KeyEventResult.handled;
                    },
                    child: TextField(
                      controller: input,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 5,
                      maxLength: 4000,
                      style: tt.bodyLarge?.copyWith(height: 1.4),
                      textInputAction: TextInputAction.newline,
                      onChanged: (_) => _scheduleDraftSave(),
                      decoration: _questionDecoration(
                        _hover
                            ? l10n.studyComposerDrop
                            : l10n.studyComposerHint,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: Space.xs),
                busy
                    ? IconButton.filledTonal(
                        key: const ValueKey('stop'),
                        tooltip: l10n.studyStop,
                        onPressed: stop,
                        icon: const Icon(Icons.stop_rounded),
                      )
                    : IconButton.filled(
                        key: const ValueKey('send'),
                        tooltip: l10n.studySend,
                        onPressed: _waiting ? null : start,
                        icon: const Icon(Icons.arrow_upward_rounded),
                      ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
