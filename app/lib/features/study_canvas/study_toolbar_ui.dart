part of 'study_canvas.dart';

Map<int, String> get _paperColors => {
  0xffffffff: l10n.studyPaperWhite,
  0xfffff6dd: l10n.studyPaperCream,
  0xffeef5e8: l10n.studyPaperGreen,
  0xffeef0f4: l10n.studyPaperGray,
};

/// Only the foreground reacts. A selection action has a 44 dp hit target
/// over a 32 dp surface, so painting the target would spill onto the paper.
ButtonStyle _canvasToolFeedback(
  BuildContext context, {
  Color? color,
  bool alert = false,
}) {
  final scheme = Theme.of(context).colorScheme;
  final normal = color ?? scheme.onSurface;
  final active = alert
      ? Color.lerp(normal, scheme.onSurface, .24)!
      : scheme.primary;
  final foreground = WidgetStateProperty.resolveWith<Color>((states) {
    if (states.contains(WidgetState.disabled)) {
      return normal.withValues(alpha: .38);
    }
    if (states.contains(WidgetState.pressed)) {
      return active.withValues(alpha: .72);
    }
    if (states.contains(WidgetState.hovered) ||
        states.contains(WidgetState.focused)) {
      return active;
    }
    return normal;
  });
  return ButtonStyle(
    iconColor: foreground,
    foregroundColor: foreground,
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    splashFactory: NoSplash.splashFactory,
    animationDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 100),
  );
}

/// Pens, swatches and width samples already encode information in their colour.
Widget _artworkFeedback(
  BuildContext context,
  Set<WidgetState> states,
  Widget? child,
) {
  final focused = states.contains(WidgetState.focused);
  final opacity = states.contains(WidgetState.pressed)
      ? .72
      : states.contains(WidgetState.hovered)
      ? .82
      : 1.0;
  return DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(4),
      border: focused
          ? Border.all(color: Theme.of(context).colorScheme.primary)
          : null,
    ),
    child: AnimatedOpacity(
      opacity: opacity,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 100),
      child: child,
    ),
  );
}

/// Feed the same InkWell states to the custom-painted pen controls.
class _CanvasInkTool extends StatefulWidget {
  const _CanvasInkTool({
    this.inkKey,
    required this.onTap,
    this.onLongPress,
    required this.child,
  });
  final Key? inkKey;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget child;

  @override
  State<_CanvasInkTool> createState() => _CanvasInkToolState();
}

class _CanvasInkToolState extends State<_CanvasInkTool> {
  final states = WidgetStatesController();
  @override
  void dispose() {
    states.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<Set<WidgetState>>(
        valueListenable: states,
        builder: _artworkFeedback,
        child: InkWell(
          key: widget.inkKey,
          statesController: states,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          splashFactory: NoSplash.splashFactory,
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          child: widget.child,
        ),
      );
}

// Layout and interaction reference: Notein 1.2.607.0 on the user's tablet.
// Independently drawn controls; provenance is retained in drawing-controls.md.
extension _StudyToolbars on StudyCanvasState {
  Widget _action(
    String label,
    IconData icon,
    VoidCallback? action, {
    Key? key,
    bool selected = false,
    bool compact = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    // A chosen tool sits in a tonal pill (M3 selected icon button).
    return IconButton(
      key: key,
      tooltip: label,
      onPressed: action,
      isSelected: selected,
      style:
          _canvasToolFeedback(
            context,
            color: selected ? cs.onSecondaryContainer : cs.onSurface,
          ).merge(
            IconButton.styleFrom(
              minimumSize: compact ? const Size(32, 32) : const Size(40, 40),
              padding: EdgeInsets.all(compact ? 5 : 8),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              backgroundColor: selected
                  ? cs.secondaryContainer
                  : Colors.transparent,
            ),
          ),
      icon: Icon(icon, size: compact ? 20 : 22),
    );
  }

  Widget _divider(bool vertical, {bool compact = false}) => SizedBox(
    width: vertical ? 28 : (compact ? 8 : 16),
    height: vertical ? (compact ? 8 : 16) : 28,
    child: Center(
      child: Container(
        width: vertical ? 28 : 1,
        height: vertical ? 1 : 28,
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .14),
      ),
    ),
  );

  Widget _topAction(
    String label,
    IconData icon,
    VoidCallback? action, {
    Key? key,
    bool selected = false,
  }) =>
      _action(label, icon, action, key: key, selected: selected, compact: true);

  bool get _showZoomControls => _view.size.width >= 600;
  double get _topBarsBottom => StudyCanvasTopBar.bottomFor(_view.size.width);

  Widget _assistantCapsule() => Selector<AssistantController?, String?>(
    selector: (_, assistant) => assistant?.botName,
    builder: (_, name, _) => TextButton.icon(
      key: const ValueKey('study-assistant-capsule'),
      onPressed: name == null ? null : _openAssistantCapsule,
      icon: const Icon(Icons.smart_toy_outlined, size: 16),
      label: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 64),
        child: Text(name ?? l10n.botDefaultName, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    ),
  );

  Future<void> _openAssistantCapsule({bool submitIntent = false, String? prompt, Map<String, dynamic>? sourceQuery}) async {
    final doc = document;
    if (doc == null) return;
    // Capture text offsets before the dialog takes keyboard focus.
    final selection = jsonDecode(jsonEncode(sourceQuery ?? _selectedQuery())) as Map<String, dynamic>;
    if (studySourceCount(selection) > maxStudySources) {
      _toast(l10n.studySelectionSourceLimit);
      return;
    }
    final edit = doc.edit;
    if (!await flush() || !mounted || document != doc || doc.edit != edit) return;
    selection['revision'] = doc.revision;
    final assistant = context.read<AssistantController?>();
    if (assistant == null || !await assistant.prepareCanvasChat()) {
      if (mounted) _toast(l10n.canvasAssistantPending);
      return;
    }
    if (!mounted || document != doc || doc.edit != edit) return;
    final binding = {'id': widget.host.id, 'selection': selection};
    final startRequest = {
      ...binding, 'task': 'propose_draft',
      if (widget.packIds.isNotEmpty) 'context_scope': 'course',
    };
    if (submitIntent) {
      final intent = _pendingStartIntent;
      if (intent == null) return;
      await assistant.send(intent, canvas: startRequest, onStarted: () => _pendingStartIntent = null);
      if (mounted) {
        if (_pendingStartIntent != null) _toast(l10n.canvasAssistantPending);
        await _draftReview.refresh();
      }
      return;
    }
    if (prompt != null) {
      await assistant.send(prompt, canvas: binding);
      if (!mounted || document != doc) return;
    }
    await showDialog<void>(
      context: context,
      barrierColor: Colors.transparent,
      builder: (dialog) => Dialog(
        alignment: Alignment.topRight,
        insetPadding: const EdgeInsets.all(Space.sm),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 420,
          height: math.min(680, MediaQuery.sizeOf(dialog).height - 32),
          child: AssistantPanel(
            docked: true, embedded: true, canvas: binding,
            startIntent: _pendingStartIntent, startRequest: startRequest,
            onIntentChanged: (text) => _pendingStartIntent = text,
            canvasTitle: _canvasTitle ?? widget.title ?? widget.host.player?.lecture?.shortTitle,
            onCollapse: () => Navigator.pop(dialog),
            onCanvasEvidence: (evidence) {
              Navigator.pop(dialog);
              unawaited(_followEvidence(evidence));
            },
          ),
        ),
      ),
    );
  }

  List<Widget> _navigationActions() => [
    _topAction(l10n.commonBack, Icons.arrow_back, widget.onBack),
    if (_view.size.width < 1080 && widget.onSelectTab != null)
      CanvasPageTabs(api: widget.api, id: widget.host.id, select: widget.onSelectTab!),
    _topAction(l10n.studyPagesAndMaterials, Icons.view_sidebar_outlined, _pageIndex),
    _topAction(
        l10n.studyShelf,
        Icons.inventory_2_outlined,
        () => _toggleShelf(),
        key: const ValueKey('study-open-shelf'),
        selected: _drawer.tab != null,
      ),
  ];

  List<Widget> _toolbarActions() {
    final d = document!;
    return [
      _topAction(l10n.commonUndo, Icons.undo, d.canUndo ? d.undo : null),
      _topAction(l10n.studyRedo, Icons.redo, d.canRedo ? d.redo : null),
      _divider(false, compact: true),
      _topAction(
        l10n.studyPanTool,
        Icons.pan_tool_outlined,
        () => _chooseTool(StudyTool.pan),
        key: const ValueKey('study-tool-pan'),
        selected: _palette.tool == StudyTool.pan,
      ),
      _topAction(
        l10n.studyReadTool,
        Icons.near_me_outlined,
        () => _chooseTool(StudyTool.select),
        key: const ValueKey('study-tool-select'),
        selected: _palette.tool == StudyTool.select,
      ),
      _divider(false, compact: true),
      _topAction(l10n.studyInsertTextNote, Icons.text_fields, () => _text()),
      _topAction(l10n.studyGroupFrame, Icons.crop_landscape, _makeGroupFrame),
      _topAction(l10n.studyInsertFile, Icons.image_outlined, () => _import()),
      _divider(false, compact: true),
      _topAction(l10n.studyLayers, Icons.layers_outlined, _layers),
      if (_pluginsOffered)
        _topAction(
          l10n.studyPlugins,
          Icons.extension_outlined,
          _plugins,
          key: const ValueKey('study-plugins'),
        ),
      _topAction(l10n.studyPaperBackground, Icons.wallpaper_outlined, _paperSettings),
      if (_persistence.hasConflict) ...[
        TextButton(
          onPressed: !_resolvingConflict ? () => _resolveRemote(true) : null,
          child: Text(l10n.canvasKeepLocalDraft),
        ),
        TextButton(
          onPressed: !_resolvingConflict ? () => _resolveRemote(false) : null,
          child: Text(l10n.canvasUseRemoteDraft),
        ),
      ],
    ];
  }

  Widget _canvasMenu() => PopupMenuButton<String>(
    tooltip: !_hasSaveError ? l10n.studyCanvasMenu : l10n.studySaveFailed,
    padding: EdgeInsets.zero,
    style: IconButton.styleFrom(
      minimumSize: const Size(32, 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: Icon(
      Icons.more_horiz,
      size: 20,
      color: !_hasSaveError ? null : Theme.of(context).colorScheme.error,
    ),
    onSelected: (v) {
      switch (v) {
        case 'skills':
          unawaited(_openCanvasSkills());
        case 'bundle':
          unawaited(_exportBundle());
        case 'desk':
          unawaited(_toggleExternalDesk());
        case 'search':
          _searchCanvas();
        case 'paste':
          unawaited(_import(fromClipboard: true));
        case 'rename':
          unawaited(_renameCanvas());
        case 'course':
          _courseMaterials();
        case 'video':
          openLectureReader();
        case 'save':
          flush();
        case 'fit':
          _fit();
        case 'brush':
          _advancedPenSettings();
        case 'links':
          _connectionSettings();
        case 'export':
          exportRecovery();
      }
    },
    itemBuilder: (_) => [
      PopupMenuItem(
        enabled: false,
        child: Text(
          _canvasTitle ?? widget.title ?? widget.host.player?.lecture?.shortTitle ?? l10n.studyTitle,
        ),
      ),
      PopupMenuItem(value:'skills',child:Text(l10n.canvasSkills)),
      PopupMenuItem(value:'bundle',child:Text(l10n.canvasBundleExport)),
      PopupMenuItem(value:'desk',child:Text(_externalDesk==null?l10n.ghostConnect:l10n.ghostDisconnect)),
      PopupMenuItem(value:'search',child:Text(l10n.canvasUnifiedSearch)),
      PopupMenuItem(value:'rename',child:Text(l10n.commonRename)),
      PopupMenuItem(value: 'paste', child: Text(l10n.commonPaste)),
      if (_hasSaveError)
        PopupMenuItem(value: 'save', child: Text(l10n.studySaveFailed))
      else if (_status != l10n.studySaved)
        PopupMenuItem(enabled: false, child: Text(_status)),
      if (!widget.standalone) ...[
        PopupMenuItem(value: 'course', enabled: widget.ctl.lecture?.courseId != null, child: Text(l10n.studyCourseMaterials)),
        PopupMenuItem(value: 'video', child: Text(l10n.studyOpenRecording)),
        const PopupMenuDivider(),
      ],
      if (!_showZoomControls)
        PopupMenuItem(value: 'fit', child: Text(l10n.studyFit)),
      PopupMenuItem(value: 'brush', child: Text(l10n.studyBrushSettings)),
      PopupMenuItem(value: 'links', child: Text(l10n.studyManageLinks)),
      PopupMenuItem(value: 'export', child: Text(l10n.studyExportCanvasCopy)),
    ],
  );

  Future<void> _renameCanvas() async {
    String value = _canvasTitle ?? widget.title ?? widget.host.player?.lecture?.shortTitle ?? '';
    final title=await showDialog<String>(context:context,builder:(dialog)=>AlertDialog(
      title:Text(l10n.commonRename),content:TextFormField(initialValue:value,maxLength:100,
        autofocus:true,onChanged:(v)=>value=v.trim(),onFieldSubmitted:(v){if(v.trim().isNotEmpty)Navigator.pop(dialog,v.trim());}),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog),child:Text(l10n.commonCancel)),
        FilledButton(onPressed:(){if(value.isNotEmpty)Navigator.pop(dialog,value);},child:Text(l10n.commonSave))]));
    if(title==null || !mounted)return;
    try {
      await widget.api.patchCanvas(widget.host.id,{'title':title});
      if(mounted) _update(()=>_canvasTitle=title);
    } catch(e){if(mounted)_toast('$e');}
  }

  Future<void> _paperSettings() async {
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, refresh) {
          void change(VoidCallback action) {
            _update(action);
            refresh(() {});
            unawaited(_saveLayout());
          }

          return AlertDialog(
            title: Text(l10n.studyPaperBackground),
            content: SizedBox(
              width: 280,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final entry in {
                          'blank': l10n.studyPaperBlank,
                          'ruled': l10n.studyPaperRuled,
                          'dots': l10n.studyPaperDots,
                          'grid': l10n.studyPaperGrid,
                        }.entries)
                          Semantics(
                            selected: _paperStyle == entry.key,
                            child: InkWell(
                              onTap: () =>
                                  change(() => _paperStyle = entry.key),
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                width: 126,
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: _paperStyle == entry.key
                                        ? StudyChrome.of(context).accent
                                        : StudyChrome.of(context).line,
                                    width: 1.5,
                                  ),
                                ),
                                child: Column(
                                  children: [
                                    CustomPaint(
                                      size: const Size(108, 48),
                                      painter: _Paper(
                                        style: entry.key,
                                        color: _paperColor,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(entry.value),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Text(l10n.studyPaperTint),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final entry in _paperColors.entries)
                          ChoiceChip(
                            label: Text(entry.value),
                            backgroundColor: Color(entry.key),
                            selectedColor: Color(entry.key),
                            selected: _paperColor == entry.key,
                            onSelected: (_) =>
                                change(() => _paperColor = entry.key),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: Text(l10n.commonFinished),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _pageIndex() async {
    final selected = await showDialog<String>(
      context: context,
      builder: (c) => Dialog(
        child: SizedBox(
          width: 360,
          height: math.min(620, MediaQuery.sizeOf(c).height - 48),
          child: Column(
            children: [
              ListTile(title: Text(l10n.studyPagesAndMaterials)),
              Expanded(
                child: ListView(
                  children: [
                    for (final card in document!.cards)
                      ListTile(
                        leading: Icon(
                          card.type == 'pdf'
                              ? Icons.picture_as_pdf_outlined
                              : card.type == 'video'
                              ? Icons.play_circle_outline
                              : Icons.description_outlined,
                        ),
                        title: Text(
                          card.title.isEmpty ? card.type : card.title,
                          maxLines: 2,
                        ),
                        onTap: () => Navigator.pop(c, card.id),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || selected == null) return;
    final card = document!.cards.where((c) => c.id == selected).firstOrNull;
    if (card == null) return;
    document!.camera =
        _view.size.center(Offset.zero) - card.rect.center * document!.zoom;
    _cameraChanged();
  }
}

extension _StudyLayerMenu on StudyCanvasState {
  void _layers() {
    showModalBottomSheet(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
          child: SizedBox(
            height: 330,
            child: Column(
              children: [
                ListTile(
                  title: Text(l10n.studyLayers),
                  trailing: IconButton(
                    tooltip: l10n.studyAddLayer,
                    icon: const Icon(Icons.add),
                    onPressed: () {
                      final d = document!;
                      if (d.layers.length >= 32) return;
                      d.checkpoint();
                      final l = StudyLayer(
                        studyId(),
                        l10n.studyLayerName(d.layers.length + 1),
                      );
                      d.layers.add(l);
                      d.activeLayer = l.id;
                      d.changed();
                      update(() {});
                    },
                  ),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final l in document!.layers)
                        ListTile(
                          selected: document!.activeLayer == l.id,
                          title: Text(l.name),
                          onTap: () {
                            _update(() => document!.activeLayer = l.id);
                            update(() {});
                          },
                          leading: IconButton(
                            tooltip: l10n.studyToggleVisible,
                            icon: Icon(
                              l.visible
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                            onPressed: () {
                              document!.checkpoint();
                              l.visible = !l.visible;
                              document!.changed();
                              update(() {});
                            },
                          ),
                          trailing: IconButton(
                            tooltip: l10n.studyToggleLocked,
                            icon: Icon(
                              l.locked
                                  ? Icons.lock_outline
                                  : Icons.lock_open_outlined,
                            ),
                            onPressed: () {
                              document!.checkpoint();
                              l.locked = !l.locked;
                              document!.changed();
                              update(() {});
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
