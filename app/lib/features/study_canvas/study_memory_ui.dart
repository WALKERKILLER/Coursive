part of 'study_canvas.dart';

extension _CanvasMemories on StudyCanvasState {
  void _locateMemoryCard(String id) {
    final card = document?.cards.where((c) => c.id == id).firstOrNull;
    if (card == null) {
      _toast(l10n.canvasNoMatches);
      return;
    }
    _selected.cardIds
      ..clear()
      ..add(id);
    _revealCard(card);
  }

  Future<void> _searchCanvas() async {
    String query = '';
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (_, refresh) => AlertDialog(
          title: Text(l10n.canvasUnifiedSearch),
          content: SizedBox(
            width: 560,
            height: 400,
            child: Column(
              children: [
                TextField(
                  autofocus: true,
                  onChanged: (v) => refresh(() => query = v),
                  decoration: InputDecoration(
                    hintText: l10n.canvasUnifiedSearch,
                  ),
                ),
                if (query.isNotEmpty)
                  Expanded(
                    child: UnifiedResults(
                      api: widget.api,
                      query: query,
                      canvas: widget.host.id,
                      onLocate: (id) {
                        Navigator.pop(dialog);
                        _locateMemoryCard(id);
                      },
                      onFork: (hit) async {
                        if (!await flush() || !mounted || !dialog.mounted) {
                          return;
                        }
                        final dest = _world(_view.size.center(Offset.zero));
                        try {
                          final out = await widget.api.forkCard(
                            widget.host.id,
                            hit['canvas_id'],
                            hit['card_id'],
                            dest.dx,
                            dest.dy,
                          );
                          if (!mounted || !dialog.mounted) return;
                          Navigator.pop(dialog);
                          await _refreshFromSync();
                          if (mounted) _locateMemoryCard(out['card']['id']);
                        } catch (e) {
                          if (mounted) _toast('$e');
                        }
                      },
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l10n.commonClose),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _cardMemory(StudyCard card) async {
    if (!await flush() || !mounted) return;
    try {
      final memory = await widget.api.canvasMemory(widget.host.id) as Map;
      if (!mounted) return;
      final saved = Map.from(
        (memory['cards'] as Map? ?? {})[card.id] as Map? ?? {},
      );
      final levels = {
        'unknown': l10n.cardMemoryUnknown,
        'learning': l10n.cardMemoryLearning,
        'review': l10n.cardMemoryReview,
        'mastered': l10n.cardMemoryMastered,
      };
      String summary = saved['summary'] ?? '',
          mastery = saved['mastery'] ?? 'unknown';
      if (!levels.containsKey(mastery)) mastery = 'unknown';
      String questions = (saved['open_questions'] as List? ?? []).join('\n');
      final changes = <String, dynamic>{};
      final accept = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l10n.cardMemory),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(card.title),
                if ((memory['source_excerpts'] as Map?)?[card.id] case final String excerpt)
                  ListTile(title: Text(l10n.studyExcerpt), subtitle: Text(excerpt)),
                TextFormField(
                  initialValue: summary,
                  decoration: InputDecoration(
                    labelText: l10n.cardMemorySummary,
                  ),
                  maxLines: 3,
                  onChanged: (v) => changes['summary'] = v,
                ),
                DropdownButtonFormField<String>(
                  initialValue: mastery,
                  decoration: InputDecoration(
                    labelText: l10n.cardMemoryMastery,
                  ),
                  items: [
                    for (final e in levels.entries)
                      DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => changes['mastery'] = v,
                ),
                TextFormField(
                  initialValue: questions,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: l10n.cardMemoryQuestions,
                  ),
                  onChanged: (v) => changes['open_questions'] = v
                      .split('\n')
                      .map((x) => x.trim())
                      .where((x) => x.isNotEmpty)
                      .toList(),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(l10n.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(l10n.commonSave),
            ),
          ],
        ),
      );
      if (accept == true && changes.isNotEmpty && mounted) {
        await widget.api.patchCardMemory(widget.host.id, card.id, changes);
      }
    } catch (e) {
      if (mounted) _toast('$e');
    }
  }
}
