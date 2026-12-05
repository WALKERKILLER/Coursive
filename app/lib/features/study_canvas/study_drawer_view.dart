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

  Widget _surface(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, box) {
          final width = math.min(
            box.maxWidth,
            (box.maxWidth * .38).clamp(360.0, 420.0),
          );
          return Stack(
            children: [
              if (!expanded)
                Positioned(
                  top:
                      owner._topBarsInset +
                      (owner._focusedMaterial == null ? 48 : 116),
                  right: 12,
                  child: ActionChip(
                    key: const ValueKey('drawer-capsule'),
                    avatar: const Icon(Icons.auto_awesome_outlined, size: 17),
                    label: Text(l10n.drawerTitle),
                    onPressed: open,
                  ),
                ),
              if (expanded)
                Positioned(
                  top: owner._topBarsInset,
                  right: 0,
                  bottom: 0,
                  width: width,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 1, end: 0),
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    builder: (context, t, child) => FractionalTranslation(
                      translation: Offset(t, 0),
                      child: child,
                    ),
                    child: _dropZone(
                      Material(
                        key: const ValueKey('canvas-drawer'),
                        color: colors.surface,
                        elevation: 6,
                        child: SafeArea(
                          left: false,
                          top: false,
                          child: Column(
                            children: [
                              Padding(
                                padding: const EdgeInsetsDirectional.fromSTEB(
                                  16,
                                  4,
                                  4,
                                  4,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.auto_awesome_outlined,
                                      color: colors.primary,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        l10n.drawerTitle,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium,
                                      ),
                                    ),
                                    if (context.watch<AssistantController?>() !=
                                        null)
                                      Flexible(
                                        child: AssistantModelButton(
                                          enabled: !busy,
                                        ),
                                      ),
                                    IconButton(
                                      tooltip: pinned
                                          ? l10n.drawerUnpin
                                          : l10n.drawerPin,
                                      onPressed: togglePin,
                                      icon: Icon(
                                        pinned
                                            ? Icons.push_pin
                                            : Icons.push_pin_outlined,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: l10n.drawerClose,
                                      onPressed: dismiss,
                                      icon: const Icon(Icons.close),
                                    ),
                                  ],
                                ),
                              ),
                              const Divider(height: 1),
                              Expanded(
                                child: ListView(
                                  controller: scroll,
                                  padding: const EdgeInsets.all(12),
                                  children: [
                                    if (loaded &&
                                        turns.isEmpty &&
                                        copied.isEmpty)
                                      Text(l10n.drawerEmpty),
                                    for (final turn in [...turns, ...copied])
                                      _bubble(turn),
                                  ],
                                ),
                              ),
                              if (problem != null)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Text(
                                    problem!,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: colors.error),
                                  ),
                                ),
                              if (busy)
                                LinearProgressIndicator(
                                  semanticsLabel: l10n.drawerBusy,
                                  minHeight: 2,
                                ),
                              const Divider(height: 1),
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: box.maxHeight * .5,
                                ),
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    8,
                                    12,
                                    12,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (owner._regionSelection != null &&
                                          snapshots.isEmpty)
                                        Align(
                                          alignment: Alignment.centerLeft,
                                          child: TextButton.icon(
                                            icon: const Icon(
                                              Icons.crop_free,
                                              size: 16,
                                            ),
                                            label: Text(l10n.drawerCapture),
                                            onPressed: () =>
                                                owner._startConversation(
                                                  allowImages: true,
                                                ),
                                          ),
                                        ),
                                      Text(
                                        l10n.drawerScope(chips.length),
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelMedium,
                                      ),
                                      if (snapshots.isNotEmpty)
                                        Wrap(
                                          spacing: 4,
                                          children: [
                                            for (final (i, shot)
                                                in snapshots.values.indexed)
                                              Image.memory(
                                                shot.bytes,
                                                key: ValueKey(
                                                  i == 0
                                                      ? 'drawer-image-preview'
                                                      : 'drawer-image-preview-$i',
                                                ),
                                                height: 44,
                                                width: 68,
                                                fit: BoxFit.contain,
                                              ),
                                          ],
                                        ),
                                      if (chips.isNotEmpty)
                                        Wrap(
                                          spacing: 4,
                                          children: [
                                            for (final c in chips)
                                              InputChip(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                label: Text(
                                                  c['label'] as String,
                                                ),
                                                onDeleted: () => removeChip(c),
                                                deleteButtonTooltipMessage:
                                                    l10n.drawerRemove,
                                              ),
                                          ],
                                        ),
                                      for (final path in matches)
                                        ListTile(
                                          dense: true,
                                          title: Text(
                                            path,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          leading: const Icon(
                                            Icons.attach_file,
                                            size: 16,
                                          ),
                                          onTap: () => chooseFile(path),
                                        ),
                                      const SizedBox(height: 6),
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          Expanded(
                                            child: TextField(
                                              key: const ValueKey(
                                                'drawer-input',
                                              ),
                                              controller: input,
                                              maxLines: 4,
                                              minLines: 1,
                                              maxLength: 4000,
                                              onChanged: search,
                                              decoration: InputDecoration(
                                                hintText: l10n.drawerHint,
                                                counterText: '',
                                                border:
                                                    const OutlineInputBorder(),
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: busy
                                                ? l10n.commonStop
                                                : l10n.drawerSend,
                                            onPressed: busy
                                                ? (cancelling ? null : stop)
                                                : binding > 0
                                                ? null
                                                : () => send(),
                                            icon: Icon(
                                              busy
                                                  ? Icons.stop_circle_outlined
                                                  : Icons.arrow_upward,
                                            ),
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
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _bubble(Map<String, dynamic> turn) {
    final theme = Theme.of(context);
    final question = turn['question'] as String? ?? '';
    final answer = turn['answer'] as String? ?? '';
    final refs = studyTurnEvidence(turn) ?? [];
    final review = owner._needsReview(turn);
    return Padding(
      key: ValueKey('drawer-turn-${turn['id']}'),
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if ((turn['chips'] as List? ?? []).isNotEmpty)
                    Wrap(
                      spacing: 4,
                      children: [
                        for (final c
                            in (turn['chips'] as List).whereType<Map>())
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text('${c['label']}'),
                          ),
                      ],
                    ),
                  Text(question),
                ],
              ),
            ),
          ),
          if (answer.isNotEmpty) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.drawerTitle,
                    style: theme.textTheme.labelLarge,
                  ),
                ),
                if (turn['state'] == 'done')
                  IconButton(
                    tooltip: review ? l10n.drawerReview : l10n.drawerPaste,
                    onPressed: () => owner._keepDrawerTurn(turn, session),
                    icon: Icon(
                      review ? Icons.preview_outlined : Icons.note_add_outlined,
                      size: 19,
                    ),
                  ),
                if (turn['state'] == 'done')
                  PopupMenuButton<String>(
                    tooltip: l10n.drawerCorrection,
                    icon: const Icon(Icons.bookmark_add_outlined, size: 18),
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
                        ('preferences', l10n.drawerPreference),
                      ])
                        PopupMenuItem(
                          value: pair.$1,
                          child: Text('${l10n.drawerCorrection} · ${pair.$2}'),
                        ),
                    ],
                  ),
              ],
            ),
            CoursiveMarkdown(
              studyEvidenceMarkdown(answer, refs),
              evidenceBuilder: (id, _) {
                final i = refs.indexWhere((r) => r['id'] == id);
                if (i < 0) return const SizedBox.shrink();
                return InkWell(
                  onTap: () => owner._drawerCitation(refs[i]),
                  child: Text('[${i + 1}]'),
                );
              },
            ),
            if (refs.isNotEmpty)
              Wrap(
                spacing: 4,
                children: [
                  for (final ref in refs)
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text('${ref['label'] ?? ref['id']}'),
                      onPressed: () => owner._drawerCitation(ref),
                    ),
                ],
              ),
          ],
          if ('${turn['error'] ?? ''}'.isNotEmpty)
            Text(
              '${turn['error']}',
              style: TextStyle(color: theme.colorScheme.error),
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
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [
          TextButton.icon(
            icon: const Icon(Icons.open_in_new, size: 16),
            label: Text(l10n.drawerContinue),
            onPressed: () => widget.owner._drawerKey.currentState?.continueFrom(
              widget.card,
              turns,
              draft,
            ),
          ),
          if (draft.isNotEmpty) ...[
            Text(l10n.outlineCardDraft),
            SelectableText(draft),
          ],
          if (turns.isEmpty && draft.isEmpty) Text(l10n.drawerHistoricalEmpty),
          for (final t in turns) ...[
            Text('${t['question'] ?? ''}'),
            CoursiveMarkdown(studyPlainAnswer('${t['answer'] ?? ''}')),
            for (final e in studyTurnEvidence(t) ?? <Map>[])
              TextButton(
                onPressed: () => widget.owner._drawerCitation(e),
                child: Text('${e['label'] ?? e['id']}'),
              ),
          ],
        ],
      );
    },
  );
}
