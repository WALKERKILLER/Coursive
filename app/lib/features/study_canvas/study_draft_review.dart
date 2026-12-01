part of 'study_canvas.dart';

extension _DraftReview on StudyCanvasState {
  Future<void> _openCanvasSkills() async{
    try{
      final skill=await pickCanvasSkill(context,widget.api,canvas:widget.host.id);
      if(skill==null||!mounted||!await flush())return;
      await widget.api.runCanvasSkill({...skill,if(_selection.length==1)'card_id':_selection.first});await _readDrafts();
    }catch(e){if(mounted)_toast('$e');}
  }

  Future<void> _exportBundle() async {
    final include=await showDialog<bool>(context:context,builder:(ctx)=>SimpleDialog(title:Text(l10n.canvasBundleExport),children:[
      UiSlotOutlet(target:'export.compilers',context_:{'canvas_id':widget.host.id}),
      SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,false),child:Text(l10n.canvasBundleLight)),
      SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,true),child:Text(l10n.canvasBundleMedia)),
    ]));
    if(include==null||!mounted||!await flush())return;
    final dest=await getSaveLocation(suggestedName:'${filePath.basename(_canvasTitle??widget.title??'canvas')}.coursive');
    if(dest==null||!mounted)return;
    try{await widget.api.exportCanvasBundle(widget.host.id,File(dest.path),withMedia:include);if(mounted)_toast(l10n.canvasBundleSaved);}
    catch(e){if(mounted)_toast('$e');}
  }

  Future<void> _toggleExternalDesk() async {
    final existing=_externalDesk;
    try{
      if(existing!=null){await widget.api.closeExternalCanvas(existing);if(mounted)_update(()=>_externalDesk=null);return;}
      if(!await flush())return;
      final api=widget.api;final session=(await api.openExternalCanvas(widget.host.id))['session'] as String;
      if(!mounted){await api.closeExternalCanvas(session);return;}
      _update(()=>_externalDesk=session);
      _toast(l10n.ghostConnected);
    }catch(e){if(mounted)_toast('$e');}
  }

  Future<void> _readDrafts() async {
    final seq = ++_draftRead;
    try {
      final raw = await Future.wait([
        widget.api.listCanvasDrafts(widget.host.id),
        widget.api.canvasCommits(widget.host.id),
      ]);
      if (!mounted || seq != _draftRead) return;
      final drafts = (raw[0] as List).whereType<Map>().toList(),
          commits = (raw[1] as List).whereType<Map>().toList();
      if (drafts.isEmpty &&
          commits.isEmpty &&
          _drafts.isEmpty &&
          _commits.isEmpty)
        return;
      _update(() {
        _drafts = drafts;
        _commits = commits;
      });
    } catch (e) {
      if (mounted && _drafts.isNotEmpty) _toast('$e');
    }
  }

  Future<bool> _reviewGhost(String draft, String? op, bool accept) async {
    if (_reviewingGhost || _drawingPointer != null) return false;
    _update(() => _reviewingGhost = true);
    try {
      if (!await flush()) return false;
      final ids = op == null ? null : [op];
      if (accept) {
        final result = await widget.api.applyCanvasDraft(
          widget.host.id,
          draft,
          operations: ids,
        );
        if (result['commit'] == null) return false;
        if (!mounted) return false;
        await _load(synced: await widget.load() as Map);
      } else {
        await widget.api.rejectCanvasDraft(
          widget.host.id,
          draft,
          operations: ids,
        );
      }
      await _readDrafts();
      return true;
    } catch (e) {
      if (mounted) _toast('$e');
      return false;
    } finally {
      if (mounted) _update(() => _reviewingGhost = false);
    }
  }

  Future<void> _showDraftHistory() async {
    final id = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(title: Text(l10n.ghostHistory)),
            for (final c in _commits)
              ListTile(
                title: Text('${c['author']['label']} · ${c['title']}'),
                subtitle: Text(
                  c['reverted'] == true ? l10n.ghostReverted : l10n.ghostRevert,
                ),
                enabled: c['reverted'] != true,
                onTap: () => Navigator.pop(ctx, '${c['commit_id']}'),
              ),
          ],
        ),
      ),
    );
    if (id == null || !mounted || _reviewingGhost) return;
    _update(() => _reviewingGhost = true);
    try {
      if (!await flush()) return;
      await widget.api.revertCanvasCommit(widget.host.id, id);
      if (!mounted) return;
      await _load(synced: await widget.load() as Map);
      await _readDrafts();
    } catch (e) {
      if (mounted) _toast('$e');
    } finally {
      if (mounted) _update(() => _reviewingGhost = false);
    }
  }

  // The platform keeps routing this pointer after the ghost has disappeared.
  // Snapshot the view and brush at down, then save the complete gesture once.
  void _beginGhostStroke(Map draft, Map op, PointerDownEvent down) {
    if (_ghostPointer != null || _reviewingGhost || _drawingPointer != null)
      return;
    final d = document,
        box = _inputSurface.currentContext?.findRenderObject() as RenderBox?;
    if (d == null || box == null) return;
    final offset = box.localToGlobal(Offset.zero),
        camera = d.camera,
        zoom = d.zoom;
    final brush = _brush,
        color = _color,
        width = _penWidth,
        layer = d.activeLayer;
    final tool = _tool == StudyTool.highlighter ? 'highlighter' : 'pen';
    final points = <InkPoint>[];
    void add(PointerEvent e) {
      final p = (e.position - offset - camera) / zoom;
      if (points.isEmpty || points.last.p != p) {
        points.add(InkPoint(p, _pressure(e)));
      }
    }

    add(down);
    final accepted = _reviewGhost(draft['draft_id'], op['op_id'], true);
    final id = op['card']?['id'];
    _ghostPointer = down.pointer;
    late PointerRoute route;
    route = (event) {
      if (event is PointerMoveEvent) {
        add(event);
        return;
      }
      if (event is! PointerUpEvent && event is! PointerCancelEvent) return;
      GestureBinding.instance.pointerRouter.removeRoute(down.pointer, route);
      _ghostRoute = null;
      _ghostPointer = null;
      if (event is PointerCancelEvent) return;
      add(event);
      unawaited(() async {
        final ok = await accepted;
        final doc = document;
        if (!mounted || doc == null) return;
        final card = ok ? doc.cards.where((c) => c.id == id).firstOrNull : null;
        doc.addStroke(
          StudyStroke(
            id: studyId(),
            layer: card?.layer ?? layer,
            anchor: card?.id ?? '',
            points: points,
            tool: tool,
            color: color,
            width: width,
            brush: brush,
          ),
        );
        await flush();
      }());
    };
    _ghostRoute = route;
    GestureBinding.instance.pointerRouter.addRoute(down.pointer, route);
  }

  Widget _ghosts(StudyDocument d) => GhostDraftOverlay(
    drafts: _drafts,
    document: d,
    camera: _camera,
    review: _reviewGhost,
    history: _showDraftHistory,
    hasHistory: _commits.isNotEmpty,
    evidence: _followEvidence,
    focus: (r) =>
        _flyTo(_viewport.center(Offset.zero) - r.center * d.zoom, d.zoom),
    hoverEvidence: (ev, on) => _canvasTraces.update({
      'run_id': 'ghost-preview',
      'author': ev['label'],
      'tool': 'preview',
      'state': on ? 'reading' : 'done',
      'object_id': ev['anchor']?['object_id'],
    }),
    pen: _beginGhostStroke,
  );
}
