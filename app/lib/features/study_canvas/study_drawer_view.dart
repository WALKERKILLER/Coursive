part of 'study_canvas.dart';

extension _DrawerView on _CanvasDrawerState {
  Widget _dropZone(Widget child) => DragTarget<StudySelectionDrop>(
    onAcceptWithDetails: (drop) => owner._acceptSnapshot(drop.data),
    builder: (_, _, _) => Focus(
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          dismiss();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: child,
    ),
  );

  BotMood _botMood(AssistantController? assistant) {
    if (busy) return BotMood.thinking;
    return assistant?.mood ?? BotMood.idle;
  }

  // Keep widget tests free of an infinite ticker while animating live in-app.
  bool _animate(BuildContext context) =>
      !(const bool.fromEnvironment('FLUTTER_TEST') ||
          (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST'))) &&
      !MediaQuery.disableAnimationsOf(context);

  Widget _botAvatar(
    BuildContext context,
    AssistantController? assistant, {
    required double size,
    bool followPointer = true,
  }) => BotAvatar(
    size: size,
    shape: assistant?.botShape ?? kDefaultBotShape,
    color: assistant?.botColor ?? 'theme',
    mood: _botMood(assistant),
    animate: _animate(context),
    followPointer: followPointer,
  );

  void _openBotPage(BuildContext context, AssistantController? assistant) {
    if (assistant == null) return;
    Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute(builder: (_) => const BotPage()));
  }

  /// The collapsed drawer: the mascot in the same glass capsule as the app's
  /// assistant launcher, saying what it does while it answers.
  Widget _collapsedPill(BuildContext context, AssistantController? assistant) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final name = assistant?.botName ?? l10n.drawerTitle;
    final mood = _botMood(assistant);
    final live = busy && _animate(context);
    final label = busy
        ? l10n.assistantLauncherStatus(name, kBotMoodLabels[mood]!)
        : name;
    return Semantics(
      button: true,
      label: l10n.botMoodLabel(name, kBotMoodLabels[mood]!),
      child: Tooltip(
        message: name,
        child: SizedBox(
          height: _StudyToolbars._topBarHeight,
          child: AuroraEdge(
            active: live,
            strong: busy,
            child: GlassSurface(
              key: const ValueKey('drawer-capsule'),
              radius: Corners.full,
              depth: GlassDepth.float,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: open,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      Space.xs + 2,
                      0,
                      Space.md,
                      0,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _botAvatar(
                          context,
                          assistant,
                          size: 24,
                          followPointer: false,
                        ),
                        const SizedBox(width: Space.xs + 2),
                        AnimatedSize(
                          duration: Motion.durationOf(context, Motion.medium2),
                          curve: Motion.emphasized,
                          alignment: Alignment.centerLeft,
                          child: AssistantLiveText(
                            label,
                            live: live,
                            style: tt.labelLarge?.copyWith(
                              color: cs.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, AssistantController? assistant) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final name = assistant?.botName ?? l10n.drawerTitle;
    final mood = _botMood(assistant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.sm,
        Space.sm,
        Space.sm,
        Space.xs,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SizedBox(width: Space.xs),
              Tooltip(
                message: '$name · ${kBotMoodLabels[mood]}',
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: assistant == null
                      ? null
                      : () => _openBotPage(context, assistant),
                  child: Padding(
                    padding: const EdgeInsets.all(Space.xs),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        _botAvatar(context, assistant, size: 36),
                        // The badge of a conversation scoped to this canvas.
                        Positioned(
                          right: -3,
                          bottom: -3,
                          child: Container(
                            padding: const EdgeInsets.all(2.5),
                            decoration: ShapeDecoration(
                              color: cs.secondaryContainer,
                              shape: CircleBorder(
                                side: BorderSide(
                                  color: cs.surfaceContainerLow,
                                  width: 2,
                                ),
                              ),
                            ),
                            child: Icon(
                              Icons.dashboard_rounded,
                              size: 11,
                              color: cs.onSecondaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: Space.xs),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(Corners.sm),
                  onTap: assistant == null
                      ? null
                      : () => _openBotPage(context, assistant),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Space.xs,
                      vertical: 2,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          name,
                          style: tt.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        AnimatedSwitcher(
                          duration: Motion.durationOf(context, Motion.medium2),
                          layoutBuilder: (current, previous) => Stack(
                            alignment: Alignment.centerLeft,
                            children: [...previous, ?current],
                          ),
                          child: Text(
                            busy ? kBotMoodLabels[mood]! : l10n.drawerCanvas,
                            key: ValueKey(busy ? mood : null),
                            style: tt.labelMedium?.copyWith(
                              color: busy ? cs.primary : cs.onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('drawer-new-chat'),
                tooltip: l10n.drawerNewChat,
                visualDensity: VisualDensity.compact,
                onPressed: (!busy && (turns.isNotEmpty || copied.isNotEmpty))
                    ? () => _confirmNewChat(context)
                    : null,
                icon: Icon(
                  Icons.add_comment_outlined,
                  size: 19,
                  color: (!busy && (turns.isNotEmpty || copied.isNotEmpty))
                      ? cs.onSurfaceVariant
                      : cs.onSurface.withValues(alpha: 0.28),
                ),
              ),
              IconButton(
                tooltip: pinned ? l10n.drawerUnpin : l10n.drawerPin,
                isSelected: pinned,
                visualDensity: VisualDensity.compact,
                onPressed: togglePin,
                icon: Icon(
                  pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  color: pinned ? cs.primary : cs.onSurfaceVariant,
                ),
              ),
              IconButton(
                tooltip: l10n.drawerClose,
                visualDensity: VisualDensity.compact,
                onPressed: dismiss,
                icon: Icon(Icons.last_page_rounded, color: cs.onSurfaceVariant),
              ),
            ],
          ),
          if (assistant != null) ...[
            const SizedBox(height: Space.xs),
            Padding(
              padding: const EdgeInsets.only(left: Space.sm, right: Space.xs),
              child: Row(
                children: [
                  Flexible(child: AssistantModelButton(enabled: !busy)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _welcome(BuildContext context, AssistantController? assistant) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final name = assistant?.botName ?? l10n.drawerTitle;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.lg,
        Space.xxl,
        Space.lg,
        Space.lg,
      ),
      child: Column(
        children: [
          GestureDetector(
            onTap: assistant == null
                ? null
                : () => _openBotPage(context, assistant),
            child: _botAvatar(context, assistant, size: 88),
          ),
          const SizedBox(height: Space.lg),
          Text(
            name,
            style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w600),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: Space.xs),
          Text(
            l10n.drawerEmpty,
            style: tt.bodyMedium?.copyWith(
              color: cs.onSurfaceVariant,
              height: 1.5,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  CanvasConversationAdapter get _sessionAdapter => CanvasConversationAdapter(
    api: api,
    thread: session,
    core: core,
    canvas: canvas,
    turns: [...turns, ...copied],
    busy: busy,
    send: (text, retry) => send(
      preset: retry == null ? null : text,
      retryTurn: retry?.cast<String, dynamic>(),
    ),
    cancel: stop,
    remove: detachFile,
  );
  Widget _composer(BuildContext context, BoxConstraints box) =>
      SharedChatComposer(
        session: _sessionAdapter,
        input: input,
        place: owner._placeChatCards,
        child: _chatInput(context, box),
      );
  Widget _chatInput(BuildContext context, BoxConstraints box) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: box.maxHeight * .5),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          Space.md,
          Space.xs,
          Space.md,
          Space.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (problem != null)
              Container(
                margin: const EdgeInsets.only(bottom: Space.sm),
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.md,
                  vertical: Space.sm,
                ),
                decoration: BoxDecoration(
                  color: cs.errorContainer,
                  borderRadius: BorderRadius.circular(Corners.md),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 16,
                      color: cs.onErrorContainer,
                    ),
                    const SizedBox(width: Space.sm),
                    Expanded(
                      child: Text(
                        problem!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodySmall?.copyWith(
                          color: cs.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Container(
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(Corners.xl),
              ),
              padding: const EdgeInsets.fromLTRB(
                Space.sm,
                Space.sm,
                Space.sm,
                Space.sm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      // Centre the 14px icon over the attachment button below.
                      SizedBox(width: (composerLine(context) - 14) / 2),
                      Icon(
                        Icons.my_location_rounded,
                        size: 14,
                        color: cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          l10n.drawerScope(chips.length),
                          style: tt.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      PopupMenuButton<String>(
                        key: const ValueKey('study-skills'),
                        enabled: !busy,
                        tooltip: l10n.builtinSkills,
                        initialValue: studyMode,
                        icon: Icon(
                          Icons.school_outlined,
                          size: 18,
                          color: studyMode == 'chat'
                              ? cs.onSurfaceVariant
                              : cs.primary,
                        ),
                        onSelected: selectStudyMode,
                        itemBuilder: (_) => [
                          for (final option in {
                            'chat': l10n.skillChat,
                            'handout': l10n.skillHandout,
                            'socratic': l10n.skillSocratic,
                            'propose': l10n.skillPropose,
                            'quiz': l10n.skillQuiz,
                          }.entries)
                            CheckedPopupMenuItem(
                              value: option.key,
                              checked: studyMode == option.key,
                              child: Text(option.value),
                            ),
                        ],
                      ),
                      IconButton(
                        key: const ValueKey('drawer-visuals'),
                        visualDensity: VisualDensity.compact,
                        tooltip: l10n.workspaceVisuals,
                        isSelected: visuals,
                        onPressed: busy ? null : () => setVisuals(!visuals),
                        icon: Icon(
                          visuals
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 17,
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: autoApply
                            ? l10n.workspaceAutomaticDelivery
                            : l10n.workspaceReviewedDelivery,
                        onPressed: busy ? null : toggleDelivery,
                        icon: Icon(
                          autoApply ? Icons.bolt : Icons.rate_review_outlined,
                          size: 17,
                        ),
                      ),
                      if (owner._regionSelection != null && snapshots.isEmpty)
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: Space.sm,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: const Icon(Icons.crop_free, size: 15),
                          label: Text(l10n.drawerCapture, style: tt.labelSmall),
                          onPressed: () =>
                              owner._startConversation(allowImages: true),
                        ),
                    ],
                  ),
                  if (snapshots.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        Space.sm,
                        Space.xs,
                        Space.sm,
                        0,
                      ),
                      child: Wrap(
                        spacing: Space.xs,
                        runSpacing: Space.xs,
                        children: [
                          for (final (i, entry) in snapshots.entries.indexed)
                            FilterChip(
                              key: ValueKey('drawer-image-consent-$i'),
                              selected: approvedImages.contains(entry.key),
                              onSelected: busy
                                  ? null
                                  : (on) => allowImage(entry.key, on),
                              label: Text(l10n.drawerSendImage),
                              avatar: ClipRRect(
                                borderRadius: BorderRadius.circular(Corners.sm),
                                child: Image.memory(
                                  entry.value.bytes,
                                  key: ValueKey(
                                    i == 0
                                        ? 'drawer-image-preview'
                                        : 'drawer-image-preview-$i',
                                  ),
                                  height: 44,
                                  width: 68,
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (ambientFocus case final focus?)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: InputChip(
                        key: const ValueKey('drawer-ambient-focus'),
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.center_focus_weak, size: 16),
                        label: Text(
                          '${l10n.workspaceCurrentView} · ${focus['label']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onDeleted: () => ignoreFocus(focus['id'] as String),
                      ),
                    ),
                  if (chips.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        Space.xs,
                        Space.xs,
                        Space.xs,
                        0,
                      ),
                      child: Wrap(
                        spacing: Space.xs,
                        runSpacing: Space.xs,
                        children: [
                          for (final c in chips)
                            Builder(
                              builder: (context) {
                                final labelText = '${c['label'] ?? ''}';
                                final quote = chipQuoteSnippet(c, maxChars: 26);
                                final fullQuote = chipQuoteSnippet(
                                  c,
                                  maxChars: 240,
                                );
                                return InputChip(
                                  visualDensity: VisualDensity.compact,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      Corners.full,
                                    ),
                                  ),
                                  side: BorderSide.none,
                                  backgroundColor: cs.surfaceContainerLow,
                                  avatar: quote.isEmpty
                                      ? null
                                      : Icon(
                                          Icons.format_quote_rounded,
                                          size: 15,
                                          color: cs.primary,
                                        ),
                                  label: Text(
                                    quote.isEmpty
                                        ? labelText
                                        : '“$quote” · $labelText',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  tooltip: quote.isEmpty
                                      ? null
                                      : '$labelText\n“$fullQuote”',
                                  onDeleted: busy ? null : () => removeChip(c),
                                  deleteButtonTooltipMessage: l10n.drawerRemove,
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                  const AttachmentTray(),
                  if (matches.isNotEmpty ||
                      cardMatches.isNotEmpty ||
                      lessonMatches.isNotEmpty)
                    _resourceMenu(),
                  const SizedBox(height: Space.xs),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const AttachmentButton(),
                      Expanded(
                        child: CallbackShortcuts(
                          bindings: {
                            const SingleActivator(
                              LogicalKeyboardKey.enter,
                            ): () {
                              final composing = input.value.composing;
                              if (composing.isValid && !composing.isCollapsed) {
                                return;
                              }
                              if (!busy && binding == 0) send();
                            },
                          },
                          child: TextField(
                            key: const ValueKey('drawer-input'),
                            controller: input,
                            maxLines: 5,
                            minLines: 1,
                            maxLength: 4000,
                            textInputAction: TextInputAction.newline,
                            onChanged: search,
                            decoration: InputDecoration(
                              hintText: switch (studyMode) {
                                'handout' => l10n.skillHandout,
                                'socratic' => l10n.skillSocratic,
                                'propose' => l10n.skillPropose,
                                'quiz' => l10n.skillQuiz,
                                _ => l10n.drawerHint,
                              },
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
                                Theme.of(context).textTheme.bodyLarge,
                                horizontal: Space.sm,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: Space.xs),
                      ListenableBuilder(
                        listenable: input,
                        builder: (context, _) {
                          final empty = input.text.trim().isEmpty;
                          return AnimatedSwitcher(
                            duration: Motion.durationOf(context, Motion.short4),
                            transitionBuilder: (c, an) =>
                                ScaleTransition(scale: an, child: c),
                            child: busy
                                ? IconButton.filledTonal(
                                    key: const ValueKey('drawer-stop'),
                                    style: composerControl(),
                                    tooltip: l10n.commonStop,
                                    onPressed: cancelling
                                        ? null
                                        : _sessionAdapter.stop,
                                    icon: const Icon(Icons.stop_rounded),
                                  )
                                : IconButton.filled(
                                    key: const ValueKey('drawer-send'),
                                    tooltip: l10n.drawerSend,
                                    style: composerControl(
                                      empty
                                          ? IconButton.styleFrom(
                                              backgroundColor: cs.onSurface
                                                  .withValues(alpha: 0.12),
                                              foregroundColor: cs.onSurface
                                                  .withValues(alpha: 0.38),
                                            )
                                          : null,
                                    ),
                                    onPressed: binding > 0
                                        ? null
                                        : () => _sessionAdapter.submit(
                                            input.text,
                                          ),
                                    icon: const Icon(
                                      Icons.arrow_upward_rounded,
                                    ),
                                  ),
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _surface(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final assistant = context.watch<AssistantController?>();
    final prefs = context.watch<UiPrefs?>();
    if (!_resizing && prefs != null && prefs.drawerWidth > 0) {
      _prefWidth = prefs.drawerWidth;
    }
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, box) {
          final width = drawerWidth(box.maxWidth);
          final compact = box.maxWidth <= 420;
          final anchoredTail = copied.isEmpty ? turns.lastOrNull : null;
          final minResponseHeight = math.max(0.0, (box.maxHeight - 280) * 0.55);
          return Stack(
            children: [
              if (!expanded)
                Positioned(
                  top:
                      owner._topBarsInset +
                      (owner._focusedMaterial == null ? 0 : 116),
                  right: owner._focusedMaterial == null
                      ? Space.sm + _StudyToolbars._topBarHeight + Space.sm
                      : Space.md,
                  child: _collapsedPill(context, assistant),
                ),
              if (expanded)
                Positioned(
                  top: owner._topBarsInset,
                  right: 0,
                  bottom: 0,
                  width: width,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 1, end: 0),
                    duration: Motion.durationOf(
                      context,
                      const Duration(milliseconds: 180),
                    ),
                    curve: Curves.easeOutCubic,
                    builder: (context, t, child) => FractionalTranslation(
                      translation: Offset(t, 0),
                      child: child,
                    ),
                    child: _dropZone(
                      SizedBox(
                        key: const ValueKey('canvas-drawer'),
                        width: width,
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            0,
                            0,
                            compact ? 0 : Space.sm,
                            compact ? 0 : Space.sm,
                          ),
                          child: AuroraEdge(
                            active: busy && _animate(context),
                            radius: compact ? 0 : Corners.xl,
                            child: Material(
                              color: cs.surfaceContainerLow,
                              elevation: compact ? 6 : 4,
                              shadowColor: cs.shadow.withValues(alpha: 0.16),
                              shape: RoundedRectangleBorder(
                                borderRadius: compact
                                    ? BorderRadius.zero
                                    : BorderRadius.circular(Corners.xl),
                                side: compact
                                    ? BorderSide.none
                                    : BorderSide(
                                        color: cs.outlineVariant.withValues(
                                          alpha: 0.45,
                                        ),
                                      ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Stack(
                                children: [
                                  SafeArea(
                                    left: false,
                                    top: false,
                                    child: Column(
                                      children: [
                                        _header(context, assistant),
                                        Expanded(
                                          child: Stack(
                                            children: [
                                              MediaQuery(
                                                data: MediaQuery.of(context).copyWith(
                                                  textScaler: TextScaler.linear(
                                                    MediaQuery.textScalerOf(
                                                          context,
                                                        ).scale(1) *
                                                        (prefs?.chatTextScale ??
                                                            1.0),
                                                  ),
                                                ),
                                                child: SelectionArea(
                                                  child: SharedChatSurface<Map>(
                                                    session: _sessionAdapter,
                                                    controller: scroll,
                                                    anchored: true,
                                                    padding:
                                                        const EdgeInsets.fromLTRB(
                                                          Space.md,
                                                          Space.xs,
                                                          Space.md,
                                                          Space.md,
                                                        ),
                                                    empty:
                                                        loaded &&
                                                            turns.isEmpty &&
                                                            copied.isEmpty
                                                        ? _welcome(
                                                            context,
                                                            assistant,
                                                          )
                                                        : null,
                                                    message: (context, row) => _bubble(
                                                      row.value
                                                          as Map<
                                                            String,
                                                            dynamic
                                                          >,
                                                      row: row,
                                                      prefs: prefs,
                                                      minAnswerHeight:
                                                          identical(
                                                                row.value,
                                                                anchoredTail,
                                                              ) &&
                                                              row.value['id'] ==
                                                                  _anchorTurnId
                                                          ? minResponseHeight
                                                          : 0,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              if (_showScrollDown)
                                                Positioned(
                                                  right: Space.md,
                                                  bottom: Space.sm,
                                                  child: Material(
                                                    key: const ValueKey(
                                                      'drawer-scroll-bottom',
                                                    ),
                                                    color: cs
                                                        .surfaceContainerHighest,
                                                    elevation: 3,
                                                    shadowColor: cs.shadow
                                                        .withValues(
                                                          alpha: 0.18,
                                                        ),
                                                    shape: CircleBorder(
                                                      side: BorderSide(
                                                        color: cs.outlineVariant
                                                            .withValues(
                                                              alpha: 0.6,
                                                            ),
                                                      ),
                                                    ),
                                                    clipBehavior:
                                                        Clip.antiAlias,
                                                    child: IconButton(
                                                      tooltip: l10n
                                                          .drawerScrollToBottom,
                                                      visualDensity:
                                                          VisualDensity.compact,
                                                      iconSize: 18,
                                                      onPressed: scrollToBottom,
                                                      icon: Icon(
                                                        Icons
                                                            .arrow_downward_rounded,
                                                        color: cs.onSurface,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                        _composer(context, box),
                                      ],
                                    ),
                                  ),
                                  if (!compact)
                                    Positioned(
                                      left: 0,
                                      top: 0,
                                      bottom: 0,
                                      width: 8,
                                      child: Tooltip(
                                        message: l10n.drawerResize,
                                        waitDuration: const Duration(
                                          milliseconds: 600,
                                        ),
                                        child: MouseRegion(
                                          cursor: SystemMouseCursors
                                              .resizeLeftRight,
                                          onEnter: (_) => setResizeHover(true),
                                          onExit: (_) => setResizeHover(false),
                                          child: GestureDetector(
                                            key: const ValueKey(
                                              'drawer-resize-handle',
                                            ),
                                            behavior:
                                                HitTestBehavior.translucent,
                                            onHorizontalDragUpdate: (d) =>
                                                resizeDrawer(
                                                  d.delta.dx,
                                                  box.maxWidth,
                                                ),
                                            onHorizontalDragEnd: (_) =>
                                                finishResizeDrawer(prefs),
                                            onHorizontalDragCancel: () =>
                                                finishResizeDrawer(prefs),
                                            child: AnimatedContainer(
                                              duration: Motion.durationOf(
                                                context,
                                                Motion.short2,
                                              ),
                                              alignment: Alignment.centerLeft,
                                              child: Container(
                                                width: _resizing || _resizeHover
                                                    ? 3
                                                    : 0,
                                                color: cs.primary.withValues(
                                                  alpha: _resizing
                                                      ? 0.55
                                                      : 0.25,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _confirmNewChat(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.drawerNewChatConfirmTitle),
        content: Text(l10n.drawerNewChatConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.drawerNewChat),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await clearConversation();
    }
  }

  Widget _bubble(
    Map<String, dynamic> turn, {
    required ChatRow<Map> row,
    UiPrefs? prefs,
    double minAnswerHeight = 0,
  }) {
    final id = turn['id'] as String;
    final open = _thinkingExpanded[id] ?? false;
    return DrawerMessage(
      row: row,
      anchor: _turnKey(id),
      prefs: prefs,
      minAnswerHeight: minAnswerHeight,
      thinkingOpen: open,
      busy: busy,
      binding: binding > 0,
      versions: !row.running && turns.contains(turn)
          ? versionControls(turn)
          : null,
      activity: _activities(turn).isEmpty
          ? null
          : _activityList(turn, row.running),
      toggleThinking: () => toggleThinking(id, open),
      enableVisuals: () => setVisuals(true),
      copied: () => owner._toast(l10n.commonCopied, kind: ToastKind.success),
      keep: () => owner._keepDrawerTurn(turn, session),
      correct: (scope) => owner._drawerSignal(
        'explicit_correction',
        id,
        session: session,
        summary: '${turn['question'] ?? ''}',
        scope: scope,
      ),
      regenerate: () => regenerate(turn),
      cite: owner._drawerCitation,
      undoQuiz: (quiz) => undoQuiz(turn, quiz),
      renderReceipt: _receipt,
      place: owner._placeChatCards,
      contains: owner._hasChatCard,
    );
  }
}

/// The saved card owns its original sidecar. Continuing copies its messages to
/// the canvas drawer only on the learner's next submission.
class _HistoricalAside extends StatefulWidget {
  const _HistoricalAside({super.key, required this.owner, required this.card});
  final StudyCanvasState owner;
  final StudyCard card;
  @override
  State<_HistoricalAside> createState() => _HistoricalAsideState();
}

class _HistoricalAsideState extends State<_HistoricalAside> {
  late final history = widget.owner.widget.api.studyConversation(
    widget.owner.widget.apiWorkspace,
    widget.card.conversationId,
  );
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: history,
    builder: (context, data) {
      if (data.hasError) return Text('${data.error}');
      if (!data.hasData) return const SizedBox.shrink();
      final draft = data.data['draft'] as String? ?? '';
      final turns = [
        for (final t in (data.data['turns'] as List? ?? []).whereType<Map>())
          Map<String, dynamic>.from(t),
      ];
      for (final turn in turns) {
        studyUpgradeCitations(turn);
      }
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextButton.icon(
              icon: const Icon(Icons.open_in_new, size: 16),
              label: Text(l10n.drawerContinue),
              onPressed: () => widget.owner._drawerKey.currentState
                  ?.continueFrom(widget.card, turns, draft),
            ),
            if (draft.isNotEmpty) ...[
              Text(l10n.drawerUnsentDraft),
              SelectableText(draft),
            ],
            if (turns.isEmpty && draft.isEmpty)
              Text(l10n.drawerHistoricalEmpty),
            for (final t in turns) ...[
              Text('${t['question'] ?? ''}'),
              CoursiveMarkdown(
                studyPlainAnswer('${t['answer'] ?? ''}'),
                allowRemoteImages: false,
              ),
              for (final e in studyTurnEvidence(t) ?? <Map>[])
                TextButton(
                  onPressed: () => widget.owner._drawerCitation(e),
                  child: Text('${e['label'] ?? e['id']}'),
                ),
            ],
          ],
        ),
      );
    },
  );
}
