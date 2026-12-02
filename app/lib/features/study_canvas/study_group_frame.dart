part of 'study_canvas.dart';

extension _StudyGroupFrame on StudyCanvasState {
  void _makeGroupFrame() {
    final d = document!;
    final layers = <String>{
      for (final card in d.cards)
        if (_selected.cardIds.contains(card.id)) card.layer,
      for (final stroke in d.strokes)
        if (_selected.detail.strokeIds.contains(stroke.id)) stroke.layer,
    };
    if (layers.length > 1) {
      _toast(l10n.studyGroupLayers);
      return;
    }
    final layer = layers.firstOrNull ?? d.activeLayer;
    if (!d.editable(layer)) {
      _toast(l10n.studyLocked);
      return;
    }
    if (d.cards.length >= 2000) {
      _toast(l10n.studyCardLimit);
      return;
    }
    final selection = _boundsOfSelection();
    final frame = StudyCard(
      id: studyId(),
      type: 'text',
      generation: 'group-frame',
      layer: layer,
      title: l10n.studyGroupFrame,
      rect: selection == null
          ? _freeSpot(const Size(560, 360))
          : Rect.fromLTRB(
              selection.left - 24,
              selection.top - 56,
              selection.right + 24,
              selection.bottom + 24,
            ),
    );
    d.checkpoint();
    d.cards.insert(0, frame);
    d.changed();
    _clearSelection();
    _update(() {
      _palette.tool = StudyTool.select;
      _selected.cardIds.add(frame.id);
    });
  }

  Widget _groupFrame(StudyCard frame) {
    final chrome = StudyChrome.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Corners.sm),
        border: Border.all(
          color: chrome.accent.withValues(alpha: .6),
          width: 2,
        ),
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          height: 36,
          child: ColoredBox(
            color: chrome.accentSoft,
            child: Row(
              children: [
                const SizedBox(width: Space.sm),
                Expanded(
                  child: Text(
                    _cardHeader(frame),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Row(
                  key: _reader.cardHeaderActions.putIfAbsent(frame.id, GlobalKey.new),
                  children: [
                    IconButton(
                      tooltip: l10n.studyOpenMaterial,
                      icon: const Icon(Icons.open_in_full_rounded, size: 18),
                      onPressed: () => _openMaterialReader(frame),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openGroupMember(StudyCard group, StudyCard member) {
    if (member.groupFrame && member == group) return;
    _openMaterialReader(member);
    if (_reader.current == member.id || member.type == 'video') {
      _reader.previous = group.id;
    }
  }

  Widget _groupReader(StudyDocument d, StudyCard frame) {
    final members = d.groupCards(frame).toList();
    final ids = members.map((c) => c.id).toSet();
    return _MaterialFocusScaffold(
      title: _cardHeader(frame),
      close: _closeMaterialReader,
      aside: null,
      closeAside: () {},
      actions: [
        IconButton(
          tooltip: l10n.studyDuplicateCard,
          icon: const Icon(Icons.copy_all_outlined),
          onPressed: !d.editable(d.activeLayer)
              ? null
              : () {
                  _clearSelection();
                  _selected.cardIds.add(frame.id);
                  _duplicateSelection();
                },
        ),
        IconButton(
          tooltip: l10n.studyUngroup,
          icon: const Icon(Icons.grid_off_outlined),
          onPressed: !d.canRemoveCard(frame)
              ? null
              : () {
                  _closeMaterialReader();
                  _removeCards({frame.id});
                },
        ),
        IconButton(
          tooltip: l10n.commonRename,
          icon: const Icon(Icons.drive_file_rename_outline),
          onPressed: d.editable(frame.layer) ? () => _renameCard(frame) : null,
        ),
      ],
      body: ListView(
        children: [
          if (members.isEmpty) ListTile(title: Text(l10n.studyGroupEmpty)),
          for (final member in members)
            ListTile(
              leading: const Icon(Icons.crop_original),
              title: Text(_cardHeader(member)),
              trailing: const Icon(Icons.open_in_full_rounded),
              onTap: () => _openGroupMember(frame, member),
            ),
          for (final link in d.connections)
            if (ids.contains(link.from) && ids.contains(link.to))
              ListTile(
                leading: const Icon(Icons.timeline),
                title: Text(_connectionTitle(link)),
                onTap: () => _readConnection(d, link, group: frame),
              ),
        ],
      ),
    );
  }

  String _connectionTitle(StudyConnection link) =>
      link.label.isEmpty ? l10n.studyConnectionReader : link.label;

  Future<void> _readConnection(
    StudyDocument d,
    StudyConnection link, {
    StudyCard? group,
  }) async {
    final chosen = await showDialog<StudyCard>(
      context: context,
      builder: (dialog) => Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            title: Text(_connectionTitle(link)),
            leading: BackButton(onPressed: () => Navigator.pop(dialog)),
          ),
          body: ListView(
            children: [
              for (final id in [link.from, link.to])
                if (d.cards
                        .where((c) => c.id == id && d.visible(c.layer))
                        .firstOrNull
                    case final card?)
                  ListTile(
                    title: Text(_cardHeader(card)),
                    trailing: const Icon(Icons.open_in_full_rounded),
                    onTap: () => Navigator.pop(dialog, card),
                  )
                else if (d.pluginObjects.where((p) => p.id == id).firstOrNull
                    case final plugin?)
                  ListTile(
                    title: Text(plugin.fallback.title),
                    subtitle: Text(plugin.fallback.summary),
                  ),
            ],
          ),
        ),
      ),
    );
    if (chosen == null ||
        !mounted ||
        document != d ||
        !d.cards.contains(chosen)) {
      return;
    }
    if (group != null) {
      _openGroupMember(group, chosen);
    } else {
      _openMaterialReader(chosen);
    }
  }
}
