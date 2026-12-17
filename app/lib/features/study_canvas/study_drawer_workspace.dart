part of 'study_canvas.dart';

extension _DrawerWorkspace on _CanvasDrawerState {
  Map<String, dynamic> _cardFocus(
    StudyCard card, {
    int? selectedPage,
    bool followSelection = false,
  }) {
    final detail = owner._detail, body = card.contentText;
    final passage =
        followSelection &&
        detail.objectId == card.id &&
        detail.end > detail.start &&
        detail.start >= 0 &&
        detail.end <= body.length;
    final page = selectedPage ?? (card.type == 'pdfdoc' ? card.page : 0);
    final title = owner._cardHeader(card);
    final quote = passage
        ? body
              .substring(detail.start, detail.end)
              .characters
              .take(1800)
              .toString()
        : '';
    final id = _drawerHash(
      '${card.id}/$page/${passage ? detail.start : 0}/${passage ? detail.end : 0}',
    );
    return {
      'id': id,
      'object_id': card.id,
      'kind': passage ? 'passage' : 'card',
      'label': (page > 0 ? '$title · P$page' : title).characters
          .take(100)
          .toString(),
      if (quote.isNotEmpty) 'quote': quote,
      if (page > 0 || passage)
        'anchor': StudyAnchor(
          id: 'object-${card.id}',
          objectId: card.id,
          kind: page > 0 ? 'pdf' : 'text',
          page: page,
          start: passage ? detail.start : 0,
          end: passage ? detail.start + quote.length : 0,
          quote: quote,
        ).json(),
    };
  }

  Map<String, dynamic>? get ambientFocus {
    final d = owner.document;
    final id =
        owner._focusedMaterial?.id ??
        owner._detail.objectId ??
        owner._selection.singleOrNull;
    final card = d?.cards
        .where((c) => c.id == id && c.onCanvas && d.visible(c.layer))
        .firstOrNull;
    final focus = card == null ? null : _cardFocus(card, followSelection: true);
    if (ignoredFocus != null && ignoredFocus != focus?['id']) {
      ignoredFocus = null;
    }
    if (focus == null ||
        ignoredFocus == focus['id'] ||
        chips.any((c) => c['object_id'] == id)) {
      return null;
    }
    return focus;
  }

  void _finishMention(Map<String, dynamic> chip) {
    attach([chip], null);
    input.text = input.text.replaceFirst(RegExp(r'@[^@\n]*$'), '');
    input.selection = TextSelection.collapsed(offset: input.text.length);
    search(input.text);
  }

  Future<void> _choosePage(StudyCard card) async {
    final page = await showDialog<int>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(l10n.workspacePage),
        children: [
          SizedBox(
            width: 240,
            height: 260,
            child: ListView.builder(
              itemCount: card.pageCount,
              itemBuilder: (_, i) => ListTile(
                title: Text('P${i + 1}'),
                selected: card.page == i + 1,
                onTap: () => Navigator.pop(dialog, i + 1),
              ),
            ),
          ),
        ],
      ),
    );
    if (mounted && page != null) {
      _finishMention(_cardFocus(card, selectedPage: page));
    }
  }

  Widget _resourceMenu() {
    final style = Theme.of(context).textTheme.labelSmall;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: math.min(196, MediaQuery.sizeOf(context).height * .24),
      ),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Corners.md),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(horizontal: Space.sm),
          children: [
            if (cardMatches.isNotEmpty) Text(l10n.workspaceCards, style: style),
            for (final c in cardMatches)
              ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.dashboard_outlined, size: 16),
                title: Text(
                  owner._cardHeader(c),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: c.type == 'pdfdoc'
                    ? TextButton(
                        onPressed: () => _choosePage(c),
                        child: Text('P${c.page}'),
                      )
                    : null,
                onTap: () => _finishMention(_cardFocus(c)),
              ),
            if (matches.isNotEmpty || lessonMatches.isNotEmpty)
              Text(l10n.workspaceMaterials, style: style),
            for (final path in matches)
              ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.description_outlined, size: 16),
                title: Text(path, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => chooseFile(path),
              ),
            for (final row in lessonMatches)
              ListTile(
                dense: true,
                leading: Icon(
                  row['kind'] == 'lesson'
                      ? Icons.ondemand_video
                      : Icons.picture_as_pdf_outlined,
                  size: 16,
                ),
                title: Text(
                  '${row['title']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => _finishMention({
                  'id': studyId(),
                  'kind': row['kind'],
                  'object_id': row['lecture_id'],
                  if (row['path'] != null) 'path': row['path'],
                  'label': row['title'],
                }),
              ),
          ],
        ),
      ),
    );
  }

  List<Map> _activities(Map turn) =>
      ((turn['activities'] ?? (turn['result'] as Map?)?['activities'])
                  as List? ??
              const [])
          .whereType<Map>()
          .toList();

  Widget _activityList(Map turn, bool pending) {
    final rows = _activities(turn), id = turn['id'] as String;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ActionChip(
          avatar: const Icon(Icons.manage_search, size: 16),
          onPressed: () => toggleActivity(id),
          label: Text(
            pending
                ? '${rows.last['summary']}…'
                : l10n.workspaceSteps(
                    rows.where((r) => r['status'] == 'done').length,
                  ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (activityExpanded.contains(id))
          for (final row in rows)
            Row(
              children: [
                Icon(switch (row['status']) {
                  'done' => Icons.check,
                  'failed' => Icons.error_outline,
                  _ => Icons.more_horiz,
                }, size: 14),
                const SizedBox(width: Space.xs),
                Expanded(
                  child: Text(
                    '${row['summary']}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
      ],
    );
  }

  Widget _receipt(Map receipt) {
    final task = receipt['task'] as String;
    final draft = owner._deskDrafts.where((d) => d['id'] == task).firstOrNull;
    final state = draft?['decision']?['state'] ?? receipt['state'];
    final card = owner.document?.cards
        .where((c) => c.id == receipt['card_id'])
        .firstOrNull;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Space.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              state == 'accepted'
                  ? '${l10n.workspaceUpdated} · ${l10n.workspaceAdded(receipt['added'] as int? ?? 0)}'
                  : state == 'undone'
                  ? l10n.commonUndone
                  : '${receipt['title']}',
            ),
            Wrap(
              children: [
                if (state == 'pending')
                  TextButton(
                    onPressed: () => owner._decideDesk(task, 'accepted'),
                    child: Text(l10n.workspaceApply),
                  ),
                if (state == 'accepted' && card != null)
                  TextButton(
                    onPressed: () => owner._revealCard(card),
                    child: Text(l10n.workspaceLocate),
                  ),
                if (state == 'accepted')
                  TextButton(
                    onPressed: () => owner._decideDesk(task, 'undone'),
                    child: Text(l10n.workspaceUndo),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
