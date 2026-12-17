part of 'study_canvas.dart';

class _ConversationCardView extends StatefulWidget {
  const _ConversationCardView({
    required this.owner,
    required this.input,
    required this.onSend,
    required this.onDrop,
    this.thread,
    this.turns = const [],
    this.asideAnswerVersion = 0,
    this.sources = const [],
    this.busy = false,
    this.loading = false,
    this.live,
    this.error,
    this.onStop,
    this.onRetry,
    this.branchActions,
    this.detachFile,
    this.core,
    this.onRemoveSource,
    this.onPickSources,
    this.onInspectSources,
    this.onEditVideo,
    this.allowImages,
    this.onAllowImages,
    this.onDraft,
    this.attachments = const [],
    this.pendingSnapshots = const [],
    this.contextScope = 'selected',
    this.onContextScope,
    this.onRemoveAttachment,
    this.onSnapshotRetry,
    this.onRemovePending,
  });

  final StudyCanvasState owner;

  final TextEditingController input;
  final ValueChanged<String> onSend;
  final ValueChanged<String> onDrop;
  final StudyCard? thread;
  final List turns, sources;
  final int asideAnswerVersion;
  final bool busy, loading;
  final Map? live;
  final String? error;
  final VoidCallback? onStop, onPickSources, onInspectSources;
  final List attachments;
  final List<StudySnapshot> pendingSnapshots;
  final String contextScope;

  /// Turns 「全课程」 on or off; null while it cannot change.
  final ValueChanged<bool>? onContextScope;
  final ValueChanged<Map>? onRemoveAttachment;
  final ValueChanged<StudySnapshot>? onSnapshotRetry, onRemovePending;
  final ValueChanged<Map>? onRetry;
  final Widget Function(Map)? branchActions;
  final Future<bool> Function(Map, Map)? detachFile;
  final ChatCoreController? core;
  final ValueChanged<Map>? onRemoveSource, onEditVideo;

  /// Null hides the vision switch (no visual selection is bound).
  final bool? allowImages;
  final ValueChanged<bool>? onAllowImages;
  final VoidCallback? onDraft;

  @override
  State<_ConversationCardView> createState() => _ConversationCardViewState();
}

class _ConversationCardViewState extends State<_ConversationCardView> {
  final _composer = GlobalKey();
  final _asideContent = GlobalKey();
  final _latestAnswer = GlobalKey();
  final _messages = ScrollController();
  bool _hover = false;
  bool _measuringAside = false;
  String? _focusSource;

  final _focus = FocusNode();

  StudyCanvasState get owner => widget.owner;

  @override
  void initState() {
    super.initState();
    owner._messageScroll[widget.thread?.id] = _messages;
    _focus.addListener(_focusChanged);
  }

  void _focusChanged() {
    owner._revealKeyboardComposer();
    setState(() {});
  }

  @override
  void didUpdateWidget(_ConversationCardView old) {
    super.didUpdateWidget(old);
    final latest = widget.turns.lastOrNull as Map?;
    if (old.asideAnswerVersion != widget.asideAnswerVersion &&
        latest != null &&
        '${latest['answer'] ?? ''}'.isNotEmpty &&
        latest['task'] != 'propose_outline') {
      unawaited(_revealLatestAnswer(latest['id']));
    }
  }

  Future<void> _revealLatestAnswer(Object? turnId) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final thread = widget.thread;
      if (thread == null ||
          (thread.collapsed && !widget.owner._readerHostsAside(thread)) ||
          widget.busy ||
          (widget.turns.lastOrNull as Map?)?['id'] != turnId ||
          !_messages.hasClients) {
        return;
      }
      final position = _messages.position;
      final answer = _latestAnswer.currentContext?.findRenderObject();
      if (answer != null && answer.attached) {
        // This list is reversed, so alignment 1 reveals the answer's top.
        await position.ensureVisible(answer, alignment: 1);
        return;
      }
      // While reading older turns, the lazy list may not have built this one.
      if (position.pixels == position.minScrollExtent) return;
      position.jumpTo(position.minScrollExtent);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_focusChanged);
    _focus.dispose();
    if (owner._messageScroll[widget.thread?.id] == _messages)
      owner._messageScroll.remove(widget.thread?.id);
    _messages.dispose();
    super.dispose();
  }

  void _send() {
    final text = widget.input.text.trim();
    if (text.isEmpty || widget.busy || widget.loading) return;
    widget.onSend(text);
  }

  void _measureAside() {
    if (_measuringAside) return;
    _measuringAside = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measuringAside = false;
      if (!mounted) return;
      final size = _asideContent.currentContext?.size;
      final card = widget.thread;
      if (size != null && card != null && !owner._readerHostsAside(card)) {
        owner._fitAsideHeight(card, size.height);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.thread!;
    final inReader = owner._readerHostsAside(card);
    if (card.collapsed && !inReader) return const SizedBox.shrink();
    final anchor = card.sources.firstOrNull;
    if (card.fitsAsideHeight && !inReader) _measureAside();
    return LayoutBuilder(
      builder: (context, bounds) =>
          NotificationListener<SizeChangedLayoutNotification>(
            onNotification: (_) {
              if (card.fitsAsideHeight && !inReader) _measureAside();
              if (!inReader && _focus.hasFocus) owner._revealKeyboardComposer();
              return false;
            },
            child: SizeChangedLayoutNotifier(
              child: Padding(
                key: _asideContent,
                padding: const EdgeInsets.all(Space.sm),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Flexible(
                      child: widget.turns.isEmpty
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
                    const SizedBox(height: Space.xs),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: math.min(
                          math.max(
                            0.0,
                            bounds.maxHeight - Space.sm * 2 - Space.xs,
                          ),
                          math.max(56, bounds.maxHeight * .56),
                        ),
                      ),
                      child: SingleChildScrollView(
                        primary: false,
                        child: widget.core == null
                            ? _composerPane(context)
                            : AttachmentComposer(
                                api: owner.widget.api,
                                thread: widget.thread!.conversationId,
                                canvas: owner._canvasId,
                                place: owner._placeChatCards,
                                core: widget.core!,
                                input: widget.input,
                                child: _composerPane(context),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
    );
  }

  Widget _conversation(BuildContext context) {
    final turns = widget.turns.reversed.toList();
    return ListView.builder(
      controller: _messages,
      reverse: true,
      shrinkWrap: true,
      padding: EdgeInsets.only(top: Space.sm),
      itemCount: turns.length,
      itemBuilder: (context, i) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _turn(context, turns[i] as Map, newest: i == 0),
          if (turns[i]['files'] is List)
            AttachmentChips(
              owner.widget.api,
              turns[i]['files'],
              remove: widget.busy || widget.detachFile == null
                  ? null
                  : (file) => widget.detachFile!(turns[i], file),
              canvas: owner._canvasId,
              place: owner._placeChatCards,
              contains: owner._hasChatCard,
            ),
          if (widget.branchActions != null)
            widget.branchActions!(turns[i] as Map),
        ],
      ),
    );
  }

  Widget _turn(BuildContext context, Map raw, {required bool newest}) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final answer = archivedOutlineText(raw) ?? '${raw['answer'] ?? ''}';
    final failed =
        raw['error'] != null ||
        raw['state'] == 'interrupted' ||
        raw['state'] == 'error' ||
        raw['state'] == 'cancelled';
    final working = newest && widget.busy && answer.isEmpty && !failed;
    final preview = working ? '${widget.live?['partial_answer'] ?? ''}' : '';
    final question = '${raw['question']}';
    final brief = owner._handoutBrief(question);
    final sources = ((raw['result'] as Map?)?['sources'] as List?) ?? const [];
    final evidence = studyTurnEvidence(raw);
    final conversation = widget.thread?.conversationId ?? '';
    final pin = raw['state'] == 'done' && widget.thread?.selectionAside != true
        ? _PinButton(
            key: ValueKey('study-pin-answer-${raw['id']}'),
            pinned: owner._pinnedCard(raw, conversation, widget.turns),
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
                maxWidth: owner._viewport.width < 600 ? 280 : 460,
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
          if (preview.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.sm),
              child: Text(preview, style: tt.bodyMedium),
            )
          else if (working)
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
                          _stepLabel(widget.live, widget.sources),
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
              key: newest && widget.thread?.canvasAside == true
                  ? _latestAnswer
                  : null,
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
                        ? CoursiveMarkdown(answer, allowRemoteImages: false)
                        : CoursiveMarkdown(
                            studyEvidenceMarkdown(answer, evidence),
                            allowRemoteImages: false,
                            verifiedLinks: {
                              for (final item in evidence)
                                if (item['teaching_ref'] case final String url)
                                  url: () => owner._followEvidence(item),
                            },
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
                  if (evidence != null && raw['state'] == 'done')
                    Padding(
                      padding: const EdgeInsets.only(top: Space.sm),
                      child: _Provenance(
                        owner: owner,
                        evidence: evidence,
                        suggestions:
                            (raw['result'] as Map)['suggestions'] as List? ??
                            const [],
                        trailing: pin,
                        onFollowup: (text) {
                          widget.input.text = text;
                          widget.input.selection = TextSelection.collapsed(
                            offset: text.length,
                          );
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
                          MouseRegion(
                            onEnter: (_) => setState(
                              () =>
                                  _focusSource = '${source['object_id'] ?? ''}',
                            ),
                            onExit: (_) => setState(() => _focusSource = null),
                            child: ActionChip(
                              backgroundColor:
                                  _focusSource == source['object_id']
                                  ? cs.secondaryContainer
                                  : null,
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
                  TextButton(
                    onPressed: widget.busy
                        ? null
                        : () => widget.onRetry?.call(raw),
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

  String _shotUrl(Map attachment) => owner.widget.api.studyAttachmentUrl(
    owner.widget.apiWorkspace,
    '${attachment['id']}',
  );

  Widget _composerPane(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final passage = widget.thread?.passageAside == true
        ? widget.thread!.sources.firstOrNull
        : null;
    final sources = widget.sources.cast<Map>().where(
      (s) =>
          passage == null ||
          (s['anchor'] as Map?)?['object_id'] != passage.objectId,
    );
    final showScope =
        passage == null &&
        (widget.onContextScope != null || widget.contextScope == 'course');
    return DragTarget<Object>(
      onWillAcceptWithDetails: (details) {
        if (details.data is! String && details.data is! StudySelectionDrop)
          return false;
        if (widget.loading ||
            (details.data is StudySelectionDrop &&
                (passage != null || widget.thread?.selectionAside == true)))
          return false;
        setState(() => _hover = true);
        return true;
      },
      onLeave: (_) => setState(() => _hover = false),
      onAcceptWithDetails: (v) {
        setState(() => _hover = false);
        if (v.data is StudySelectionDrop)
          owner._acceptSnapshot(
            v.data as StudySelectionDrop,
            threadId: widget.thread?.id,
          );
        else
          widget.onDrop(v.data as String);
      },
      builder: (context, _, _) => _Well(
        key: _composer,
        radius: _innerRadius,
        color: _wellOf(cs, strong: true),
        outline: _hover ? cs.primary : null,
        padding: const EdgeInsets.all(Space.sm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.attachments.isNotEmpty ||
                widget.pendingSnapshots.isNotEmpty)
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
                    for (final a in widget.attachments.cast<Map>())
                      _Shot(
                        key: ValueKey('study-shot-${a['id']}'),
                        image: NetworkImage(_shotUrl(a)),
                        onRemove: widget.busy
                            ? null
                            : () => widget.onRemoveAttachment?.call(a),
                      ),
                    for (final p in widget.pendingSnapshots)
                      _Shot(
                        key: ObjectKey(p),
                        image: MemoryImage(p.bytes),
                        uploading: p.uploading,
                        failed: p.error != null,
                        onRetry: () => widget.onSnapshotRetry?.call(p),
                        onRemove: p.uploading
                            ? null
                            : () => widget.onRemovePending?.call(p),
                      ),
                  ],
                ),
              ),
            if (sources.isNotEmpty ||
                showScope ||
                (passage == null && widget.loading))
              _SourceTray(
                sources: sources.toList(),
                loading: widget.loading,
                reading: _readingNow(widget.live, widget.sources),
                build: (s, {required bool row}) {
                  final id = '${(s['anchor'] as Map?)?['object_id']}';
                  final reading = _readingNow(
                    widget.live,
                    widget.sources,
                  ).contains(id);
                  void onHover(bool on) =>
                      setState(() => _focusSource = on ? id : null);
                  void onFocus() => owner._focusSource(
                    StudyAnchor.fromJson(s['anchor'] as Map),
                  );
                  final onEditTime =
                      s['kind'] == 'video' &&
                          !widget.busy &&
                          !widget.loading &&
                          widget.onEditVideo != null
                      ? () => widget.onEditVideo!(s)
                      : null;
                  final onRemove =
                      widget.busy ||
                          widget.loading ||
                          widget.onRemoveSource == null
                      ? null
                      : () => widget.onRemoveSource!(s);
                  return row
                      ? _SourceRow(
                          source: s,
                          reading: reading,
                          onFocus: onFocus,
                          onHover: onHover,
                          onEditTime: onEditTime,
                          onRemove: onRemove,
                        )
                      : _SourcePill(
                          source: s,
                          reading: reading,
                          onFocus: onFocus,
                          onHover: onHover,
                          onEditTime: onEditTime,
                          onRemove: onRemove,
                        );
                },
                trailing: [
                  if (showScope) AssistantModelButton(enabled: !widget.busy),
                  if (showScope)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: Space.xs),
                      child: Tooltip(
                        message: l10n.studyCourseScopeHint,
                        child: FilterChip(
                          key: const ValueKey('study-course-scope'),
                          avatar: const Icon(
                            Icons.travel_explore_rounded,
                            size: 16,
                          ),
                          label: Text(l10n.studyCourseScopeChip),
                          selected: widget.contextScope == 'course',
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          onSelected: widget.onContextScope,
                        ),
                      ),
                    ),
                  if (widget.allowImages != null)
                    Tooltip(
                      message: l10n.studyAllowImagesHint,
                      child: FilterChip(
                        avatar: const Icon(Icons.visibility_outlined, size: 16),
                        label: Text(l10n.studyAllowImages),
                        selected: widget.allowImages!,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        onSelected: widget.busy ? null : widget.onAllowImages,
                      ),
                    ),
                  if (widget.onInspectSources != null)
                    IconButton(
                      tooltip: l10n.studyInspectSources,
                      visualDensity: VisualDensity.compact,
                      onPressed: widget.onInspectSources,
                      icon: const Icon(Icons.manage_search_rounded, size: 20),
                    ),
                ],
              ),
            const AttachmentTray(),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                const AttachmentButton(),
                if (passage == null)
                  IconButton(
                    style: composerControl(),
                    tooltip: l10n.studyPickSources,
                    onPressed: widget.busy || widget.loading
                        ? null
                        : widget.onPickSources,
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
                          widget.input.value.composing.isValid) {
                        return KeyEventResult.ignored;
                      }
                      _send();
                      return KeyEventResult.handled;
                    },
                    child: TextField(
                      controller: widget.input,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 5,
                      maxLength: 4000,
                      style: tt.bodyLarge?.copyWith(height: 1.4),
                      textInputAction: TextInputAction.newline,
                      onChanged: (_) => widget.onDraft?.call(),
                      decoration: InputDecoration(
                        hintText: _hover
                            ? l10n.studyComposerDrop
                            : l10n.studyComposerHint,
                        counterText: '',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        visualDensity: VisualDensity.standard,
                        hintMaxLines: 1,
                        contentPadding: composerInputPadding(
                          context,
                          tt.bodyLarge?.copyWith(height: 1.4),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: Space.xs),
                AnimatedSwitcher(
                  duration: Motion.durationOf(context, Motion.short4),
                  transitionBuilder: (c, a) => FadeTransition(
                    opacity: a,
                    child: ScaleTransition(
                      scale: Tween(begin: .25, end: 1.0).animate(a),
                      child: c,
                    ),
                  ),
                  child: widget.busy
                      ? IconButton.filledTonal(
                          key: const ValueKey('stop'),
                          style: composerControl(),
                          tooltip: l10n.studyStop,
                          onPressed: widget.onStop,
                          icon: const Icon(Icons.stop_rounded),
                        )
                      : IconButton.filled(
                          key: const ValueKey('send'),
                          style: composerControl(),
                          tooltip: l10n.studySend,
                          onPressed: widget.loading ? null : _send,
                          icon: const Icon(Icons.arrow_upward_rounded),
                        ),
                ),
              ],
            ),
            if (widget.error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.md,
                  0,
                  Space.md,
                  Space.xs,
                ),
                child: Text(
                  widget.error!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodySmall?.copyWith(color: cs.error),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The materials bound to a conversation. They sit in one line beside
/// 「看图」 while they fit; past that the line folds into a count that opens
/// a list, where every item keeps its name, range and remove button.
