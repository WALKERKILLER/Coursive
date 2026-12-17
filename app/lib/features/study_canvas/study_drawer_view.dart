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

  Widget _composer(BuildContext context, BoxConstraints box) =>
      AttachmentComposer(
        api: api,
        thread: session,
        canvas: canvas,
        core: core,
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
                          Icons.school_outlined, size: 18,
                          color: studyMode == 'chat' ? cs.onSurfaceVariant : cs.primary,
                        ),
                        onSelected: selectStudyMode,
                        itemBuilder: (_) => [
                          for (final option in {
                            'chat': l10n.skillChat, 'handout': l10n.skillHandout,
                            'socratic': l10n.skillSocratic, 'propose': l10n.skillPropose,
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
                                final quote = _chipQuoteSnippet(
                                  c,
                                  maxChars: 26,
                                );
                                final fullQuote = _chipQuoteSnippet(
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
                                    onPressed: cancelling ? null : stop,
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
                                        : () => send(),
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
                                                  child: SingleChildScrollView(
                                                    controller: scroll,
                                                    padding:
                                                        const EdgeInsets.fromLTRB(
                                                          Space.md,
                                                          Space.xs,
                                                          Space.md,
                                                          Space.md,
                                                        ),
                                                    child: Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .stretch,
                                                      children: [
                                                        if (loaded &&
                                                            turns.isEmpty &&
                                                            copied.isEmpty)
                                                          _welcome(
                                                            context,
                                                            assistant,
                                                          ),
                                                        for (final turn in [
                                                          ...turns,
                                                          ...copied,
                                                        ])
                                                          _bubble(
                                                            turn,
                                                            prefs: prefs,
                                                            minAnswerHeight:
                                                                identical(
                                                                      turn,
                                                                      anchoredTail,
                                                                    ) &&
                                                                    turn['id'] ==
                                                                        _anchorTurnId
                                                                ? minResponseHeight
                                                                : 0,
                                                          ),
                                                      ],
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
    UiPrefs? prefs,
    double minAnswerHeight = 0,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final question = turn['question'] as String? ?? '';
    final answer = turn['answer'] as String? ?? '';
    final state = '${turn['state'] ?? ''}';
    final pending = state == 'preparing' || state == 'running';
    final refs = studyTurnEvidence(turn) ?? [];
    final review = studyAnswerNeedsDraft(turn);
    final archivedChips = (turn['chips'] as List? ?? [])
        .whereType<Map>()
        .toList();
    final archivedQuotes = [
      for (final c in archivedChips)
        if (_chipQuoteSnippet(c, maxChars: 120).isNotEmpty)
          _chipQuoteSnippet(c, maxChars: 120),
    ];
    final hasUserAvatar =
        context.watch<UserProfile?>() != null &&
        context.watch<AppState?>() != null;

    final userBubble = Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Flexible(
          child: Container(
            margin: const EdgeInsets.only(
              top: Space.md,
              bottom: Space.sm,
              left: 40,
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: Space.lg,
              vertical: Space.md,
            ),
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(Corners.xl),
                topRight: Radius.circular(Corners.xl),
                bottomLeft: Radius.circular(Corners.xl),
                bottomRight: Radius.circular(Corners.sm),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (archivedChips.isNotEmpty) ...[
                  Wrap(
                    spacing: Space.xs,
                    runSpacing: Space.xs,
                    children: [
                      for (final c in archivedChips)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: Space.sm,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surface.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(Corners.full),
                          ),
                          child: Text(
                            '${c['label']}',
                            style: tt.labelSmall?.copyWith(
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (archivedQuotes.isNotEmpty) ...[
                    const SizedBox(height: Space.xs),
                    for (final q in archivedQuotes)
                      Container(
                        margin: const EdgeInsets.only(bottom: 2),
                        padding: const EdgeInsets.only(left: Space.sm),
                        decoration: BoxDecoration(
                          border: Border(
                            left: BorderSide(
                              color: cs.onPrimaryContainer.withValues(
                                alpha: 0.35,
                              ),
                              width: 2,
                            ),
                          ),
                        ),
                        child: Text(
                          '“$q”',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: tt.bodySmall?.copyWith(
                            color: cs.onPrimaryContainer.withValues(
                              alpha: 0.82,
                            ),
                            height: 1.35,
                          ),
                        ),
                      ),
                  ],
                  const SizedBox(height: Space.xs),
                ],
                Text(
                  question,
                  style: tt.bodyMedium?.copyWith(
                    color: cs.onPrimaryContainer,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (hasUserAvatar)
          const Padding(
            padding: EdgeInsets.only(left: Space.sm, bottom: Space.sm),
            child: UserAvatar(size: 28),
          ),
      ],
    );

    final turnId = '${turn['id'] ?? ''}';
    final thinking =
        '${turn['thinking'] ?? (turn['result'] is Map ? (turn['result'] as Map)['thinking'] : null) ?? ''}'
            .trim();
    final thinkingMs =
        (turn['thinking_ms'] ??
                (turn['result'] is Map
                    ? (turn['result'] as Map)['thinking_ms']
                    : null))
            as num?;
    final showThinking = thinking.isNotEmpty && (prefs?.showThinking ?? true);
    final thinkingOpen = _thinkingExpanded[turnId] ?? false;

    final assistantParts = <Widget>[
      if (_activities(turn).isNotEmpty) _activityList(turn, pending),
      if (showThinking)
        Container(
          key: ValueKey('drawer-thinking-$turnId'),
          margin: const EdgeInsets.only(bottom: Space.xs),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(Corners.md),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(Corners.md),
                onTap: () => toggleThinking(turnId, thinkingOpen),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.sm,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.psychology_outlined,
                        size: 15,
                        color: cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          pending && answer.isEmpty
                              ? l10n.drawerThinking
                              : (thinkingMs != null && thinkingMs >= 500
                                    ? l10n.drawerThoughtFor(
                                        math.max(
                                          1,
                                          (thinkingMs / 1000).round(),
                                        ),
                                      )
                                    : l10n.drawerThoughtProcess),
                          style: tt.labelMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Icon(
                        thinkingOpen
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: cs.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
              if (thinkingOpen)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    Space.sm,
                    0,
                    Space.sm,
                    Space.sm,
                  ),
                  child: Text(
                    thinking,
                    style: tt.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                ),
            ],
          ),
        ),
      if (answer.isNotEmpty)
        CoursiveMarkdown(
          studyEvidenceMarkdown(answer, refs),
          allowRemoteImages: false,
          compactHeadings: true,
          isStreaming: pending,
          animation: prefs?.streamAnimation ?? GptMarkdownAnimation.none,
          style: tt.bodyMedium?.copyWith(height: 1.6),
          evidenceBuilder: (id, _) {
            final i = refs.indexWhere((r) => r['id'] == id);
            if (i < 0) return const SizedBox.shrink();
            return InkWell(
              borderRadius: BorderRadius.circular(Corners.xs),
              onTap: () => owner._drawerCitation(refs[i]),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(
                  color: cs.secondaryContainer,
                  borderRadius: BorderRadius.circular(Corners.xs),
                ),
                child: Text(
                  '[${i + 1}]',
                  style: tt.labelSmall?.copyWith(
                    color: cs.onSecondaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            );
          },
        ),
      if (pending && answer.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.sm),
          child: Row(
            children: [
              const ExpressiveLoader(size: 20),
              const SizedBox(width: Space.sm),
              Flexible(
                child: Text(
                  l10n.drawerBusy,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      if (pending && answer.isNotEmpty)
        Padding(
          key: const ValueKey('drawer-generating'),
          padding: const EdgeInsets.only(top: 2, bottom: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ExpressiveLoader(size: 14),
              const SizedBox(width: 6),
              Text(
                l10n.drawerGenerating,
                style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      if (refs.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: Space.xs),
          child: Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              for (final ref in refs)
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(Corners.full),
                  ),
                  side: BorderSide.none,
                  backgroundColor: cs.surfaceContainerHigh,
                  avatar: Icon(
                    Icons.my_location_rounded,
                    size: 14,
                    color: cs.onSurfaceVariant,
                  ),
                  label: Text('${ref['label'] ?? ref['id']}'),
                  onPressed: () => owner._drawerCitation(ref),
                ),
            ],
          ),
        ),
      if (turn['result'] case {'recovery_action': {'type': final String type}})
        ActionChip(
          label: Text(
            type == 'enable_visuals'
                ? l10n.workspaceEnableRetry
                : l10n.workspaceConfigureVision,
          ),
          onPressed: busy
              ? null
              : () async {
                  if (type == 'enable_visuals') {
                    setVisuals(true);
                    await regenerate(turn);
                  } else {
                    await showModelPicker(context);
                  }
                },
        ),
      if (turn['result'] case {'quiz': final Map quiz}) ...[
        if (quiz['undone'] != true)
          QuizCard(
            quiz: Quiz({
              'id': quiz['quiz_id'],
              'title': quiz['title'],
              'count': quiz['count'],
            }),
            dense: true,
          ),
        if (quiz['undone'] != true)
          TextButton(
            onPressed: () => undoQuiz(turn, quiz),
            child: Text(l10n.workspaceUndo),
          )
        else
          Text(l10n.commonUndone),
      ],
      if (turn['result'] case {'canvas_receipt': final Map receipt})
        _receipt(receipt),
      if ('${turn['error'] ?? ''}'.isNotEmpty)
        Container(
          margin: const EdgeInsets.only(top: Space.sm),
          padding: const EdgeInsets.all(Space.md),
          decoration: BoxDecoration(
            color: cs.errorContainer,
            borderRadius: BorderRadius.circular(Corners.md),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.error_outline_rounded,
                size: 18,
                color: cs.onErrorContainer,
              ),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Text(
                  '${turn['error']}',
                  style: tt.bodySmall?.copyWith(color: cs.onErrorContainer),
                ),
              ),
            ],
          ),
        ),
      if (!pending && turns.contains(turn)) versionControls(turn),
      if (!pending &&
          (answer.isNotEmpty || state == 'error' || state == 'cancelled'))
        Row(
          children: [
            if (answer.isNotEmpty)
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                tooltip: l10n.commonCopy,
                onPressed: () {
                  Clipboard.setData(
                    ClipboardData(text: studyPlainAnswer(answer)),
                  );
                  owner._toast(l10n.commonCopied, kind: ToastKind.success);
                },
                icon: const Icon(Icons.copy_rounded),
              ),
            if (answer.isNotEmpty &&
                state == 'done' &&
                turn['result']?['canvas_receipt'] == null &&
                turn['result']?['quiz'] == null)
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                tooltip: review ? l10n.drawerReview : l10n.drawerPaste,
                onPressed: () => owner._keepDrawerTurn(turn, session),
                icon: Icon(
                  review ? Icons.preview_outlined : Icons.note_add_outlined,
                ),
              ),
            if (question.isNotEmpty)
              IconButton(
                key: ValueKey('drawer-regenerate-$turnId'),
                visualDensity: VisualDensity.compact,
                iconSize: 17,
                tooltip: state == 'error'
                    ? l10n.drawerRetry
                    : l10n.drawerRegenerate,
                onPressed: (busy || binding > 0)
                    ? null
                    : () => regenerate(turn),
                icon: const Icon(Icons.refresh_rounded),
              ),
            if (answer.isNotEmpty && state == 'done')
              PopupMenuButton<String>(
                tooltip: l10n.drawerCorrection,
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.bookmark_add_outlined, size: 17),
                onSelected: (scope) => owner._drawerSignal(
                  'explicit_correction',
                  turn['id'] as String,
                  session: session,
                  summary: question,
                  scope: scope,
                ),
                itemBuilder: (_) => [
                  for (final pair in [
                    ('canvas', l10n.drawerCanvas),
                    ('course', l10n.drawerCourse),
                  ])
                    PopupMenuItem(
                      value: pair.$1,
                      child: Text('${l10n.drawerCorrection} · ${pair.$2}'),
                    ),
                ],
              ),
          ],
        ),
    ];

    final assistantContent = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final part in assistantParts)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.xs),
            child: part,
          ),
      ],
    );

    return Padding(
      key: ValueKey('drawer-turn-$turnId'),
      padding: const EdgeInsets.only(bottom: Space.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KeyedSubtree(key: _turnKey(turnId), child: userBubble),
          if (turn['files'] is List)
            AttachmentChips(
              api,
              turn['files'],
              remove: busy ? null : (file) => detachFile(turn, file),
              canvas: canvas,
              place: owner._placeChatCards,
              contains: owner._hasChatCard,
            ),
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: minAnswerHeight),
            child: Align(
              alignment: Alignment.topLeft,
              child: assistantParts.isEmpty
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(
                        top: Space.xs,
                        bottom: Space.sm,
                      ),
                      child: prefs?.chatBubbles == true
                          ? Container(
                              padding: const EdgeInsets.fromLTRB(
                                Space.md,
                                Space.md,
                                Space.md,
                                Space.xs,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainer,
                                borderRadius: const BorderRadius.only(
                                  topLeft: Radius.circular(Corners.sm),
                                  topRight: Radius.circular(Corners.xl),
                                  bottomLeft: Radius.circular(Corners.xl),
                                  bottomRight: Radius.circular(Corners.xl),
                                ),
                              ),
                              child: assistantContent,
                            )
                          : assistantContent,
                    ),
            ),
          ),
        ],
      ),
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

String _chipQuoteSnippet(Map chip, {int maxChars = 36}) {
  final anchor = chip['anchor'];
  final raw = (chip['quote'] ?? (anchor is Map ? anchor['quote'] : null) ?? '')
      .toString()
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (raw.isEmpty) return '';
  final chars = raw.characters;
  if (chars.length <= maxChars) return raw;
  return '${chars.take(maxChars)}…';
}
