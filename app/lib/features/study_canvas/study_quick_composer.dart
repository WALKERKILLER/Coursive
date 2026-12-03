part of 'study_canvas.dart';

class _QuickQuestionComposer {
  bool open = false;
  bool sending = false;
  bool allowImages = false;
  String? error;
  final input = TextEditingController();

  /// The screenshot previewed in the quick composer once 「看图」 is on.
  StudySnapshot? snapshot;
  bool capturing = false;

  void sent() {
    input.clear();
    open = false;
    allowImages = false;
    snapshot = null;
  }
}

InputDecoration _questionDecoration(String hint) => InputDecoration(
  hintText: hint,
  counterText: '',
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
  filled: false,
  isDense: true,
  contentPadding: const EdgeInsets.symmetric(vertical: Space.md),
);

extension _StudyQuickComposer on StudyCanvasState {
  Widget _quickComposer(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final bound = _boundSources();
    final unreadable =
        bound.isNotEmpty && bound.every((b) => b.readable == false);
    final d = document!;
    final more =
        d.cards
            .where(
              (c) =>
                  d.visible(c.layer) &&
                  !_selected.cardIds.contains(c.id) &&
                  _selected.detail.objectId != c.id,
            )
            .toList()
          // Nearby material first.
          ..sort(
            (a, b) => (a.rect.center - _selected.bounds!.center).distance
                .compareTo((b.rect.center - _selected.bounds!.center).distance),
          );
    return SizedBox(
      key: const ValueKey('study-quick-composer'),
      width: math.min(380.0, _view.size.width - 24),
      child: GlassSurface(
        radius: Corners.lg,
        depth: GlassDepth.float,
        padding: const EdgeInsets.fromLTRB(
          Space.md,
          Space.sm,
          Space.sm,
          Space.sm,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: math.min(160, _view.size.height / 4)),
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: Space.xs,
                  runSpacing: Space.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final b in bound)
                      _BoundChip(
                        bound: b,
                        onRemove: _composer.sending ? null : () => _unbind(b.id),
                      ),
                    if (more.isNotEmpty)
                      MenuAnchor(
                        menuChildren: [
                          for (final c in more.take(12))
                            MenuItemButton(
                              onPressed: () => _bindCard(c.id),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 240),
                                child: Text(
                                  c.title.isNotEmpty
                                      ? c.title
                                      : l10n.studyBoundCard,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                        ],
                        builder: (context, menu, _) => IconButton(
                          tooltip: l10n.studyBindMore,
                          style: _canvasToolFeedback(context),
                          visualDensity: VisualDensity.compact,
                          onPressed: _composer.sending
                              ? null
                              : () => menu.isOpen ? menu.close() : menu.open(),
                          icon: const Icon(Icons.add_rounded, size: 18),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Focus(
                    canRequestFocus: false,
                    onKeyEvent: (_, e) {
                      if (e is KeyDownEvent &&
                          e.logicalKey == LogicalKeyboardKey.escape) {
                        // The draft stays for the next 「问 AI」.
                        _update(() => _composer.open = false);
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: TextField(
                      key: const ValueKey('study-quick-question'),
                      controller: _composer.input,
                      autofocus: true,
                      maxLength: 4000,
                      style: tt.bodyLarge,
                      decoration: _questionDecoration(l10n.studyQuickHint),
                      onSubmitted: (_) => _sendQuickQuestion(),
                    ),
                  ),
                ),
                IconButton.filled(
                  tooltip: l10n.studySendQuestion,
                  onPressed: _composer.sending ? null : _sendQuickQuestion,
                  icon: _composer.sending
                      ? SizedBox.square(
                          dimension: 18,
                          child: Icon(
                            Icons.more_horiz_rounded,
                            color: cs.onSurfaceVariant,
                          ),
                        )
                      : const Icon(Icons.arrow_upward_rounded),
                ),
              ],
            ),
            Row(
              children: [
                FilterChip(
                  avatar: Icon(
                    _composer.allowImages
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 16,
                  ),
                  label: Text(l10n.studyAllowImages),
                  tooltip: l10n.studyAllowImagesHint,
                  selected: _composer.allowImages,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  onSelected: _composer.sending
                      ? null
                      : (v) => unawaited(_setQuickVision(v)),
                ),
                const SizedBox(width: Space.sm),
                if (_composer.allowImages && (_composer.capturing || _composer.snapshot != null))
                  // The exact pixels that will be sent, lit while taken.
                  ReadingGlow(
                    active: _composer.capturing,
                    radius: Corners.xs,
                    child: _composer.snapshot == null
                        ? SizedBox(
                            width: 48,
                            height: 36,
                            child: Icon(
                              Icons.crop_rounded,
                              size: 18,
                              color: cs.outline,
                            ),
                          )
                        : ClipRRect(
                            borderRadius: BorderRadius.circular(Corners.xs),
                            child: DecoratedBox(
                              position: DecorationPosition.foreground,
                              decoration: BoxDecoration(
                                border: Border.all(color: cs.outlineVariant),
                                borderRadius: BorderRadius.circular(Corners.xs),
                              ),
                              child: Image.memory(
                                _composer.snapshot!.bytes,
                                key: const ValueKey('study-quick-shot'),
                                height: 36,
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                              ),
                            ),
                          ),
                  ),
                const Spacer(),
                Flexible(
                  child: Text(
                    l10n.studyQuickKeys,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.labelSmall?.copyWith(color: cs.outline),
                  ),
                ),
                PopupMenuButton<_QuickStudyAction>(
                  key: const ValueKey('study-quick-create'),
                  style: _actionBarButtonStyle(context),
                  enabled: !_composer.sending,
                  onSelected: (action) => _sendQuickQuestion(action: action),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: _QuickStudyAction.handout,
                      child: Text(l10n.studyQuickHandout),
                    ),
                    PopupMenuItem(
                      value: _QuickStudyAction.outline,
                      child: Text(l10n.outlineQuick),
                    ),
                  ],
                  icon: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(l10n.studyQuickCreate, style: tt.labelLarge),
                        const Icon(Icons.arrow_drop_down_rounded, size: 18),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (unreadable && !_composer.allowImages)
              Padding(
                padding: const EdgeInsets.only(top: Space.xs),
                child: Text(
                  l10n.studyQuickNeedsVision,
                  key: const ValueKey('study-quick-needs-vision'),
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            if (_composer.error != null)
              Padding(
                padding: const EdgeInsets.only(top: Space.xs),
                child: Text(
                  _composer.error!,
                  key: const ValueKey('study-quick-error'),
                  style: tt.bodySmall?.copyWith(color: cs.error),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
