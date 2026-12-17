part of 'study_canvas.dart';

extension _StudySelectionExport on StudyCanvasState {
  bool _showExportTarget(String id) {
    final d = document;
    if (d == null || _viewport.isEmpty) return false;
    if (id.startsWith('ink/')) {
      final stroke = d.strokes
          .where((s) => s.id == id.substring(4) && d.visible(s.layer))
          .firstOrNull;
      if (stroke == null || stroke.points.isEmpty) return false;
      final bounds = stroke.bounds.inflate(32);
      final zoom = math
          .min(_viewport.width / bounds.width, _viewport.height / bounds.height)
          .clamp(.05, 1.5)
          .toDouble();
      _flyTo(_viewport.center(Offset.zero) - bounds.center * zoom, zoom);
      return true;
    }
    final card = d.cards
        .where((c) => c.id == id && c.onCanvas && d.visible(c.layer))
        .firstOrNull;
    if (card == null) return false;
    _showAssistantCard(card);
    return true;
  }

  Future<void> _chooseExport() async {
    final choice = await showDialog<ExportChoice>(
      context: context,
      builder: (_) => ExportMenu(
        hasSelection: _selection.isNotEmpty || _detail.strokeIds.isNotEmpty,
      ),
    );
    if (mounted && choice != null) await _writeExport(choice);
  }

  Future<void> _exportSelectionMarkdown() => _writeExport((
    format: CanvasFormat.markdown,
    selected: true,
    media: false,
    dpi: 192,
  ));

  Future<void> _writeExport(ExportChoice choice) async {
    final d = document;
    if (d == null) return;
    final cards = {..._selection};
    final ink = {..._detail.strokeIds};
    final api = widget.api;
    final canvasId = widget.canvasId;
    final title = choice.selected
        ? l10n.studySelectionNote
        : widget.title ??
              widget._player?.lecture?.shortTitle ??
              l10n.canvasUntitled;
    const destination = ExportDestination();
    try {
      String? saved;
      if (choice.format == CanvasFormat.bundle) {
        if (!await flush() || document != d || !mounted) {
          if (mounted) _toast(l10n.exportPending, kind: ToastKind.error);
          return;
        }
        final edit = d.edit;
        saved = await destination.save(context, title, choice.format, (
          file,
        ) async {
          if (!mounted || document != d || edit != d.edit) {
            throw StateError(l10n.exportPending);
          }
          await BundleExporter(api)
              .write(canvasId, file, media: choice.media, saved: d);
        });
      } else {
        if (!await _saveText() || document != d || !mounted) return;
        final snapshot = await ExportSnapshot.capture(
          d,
          canvasId: canvasId,
          title: title,
          selection: choice.selected ? cards : null,
          ink: ink,
          asset: api.studyImageBytes,
          conversation: (id) async =>
              await api.studyConversation(canvasId, id) as Map,
        );
        if (!mounted || document != d) return;
        if (choice.format == CanvasFormat.markdown) {
          saved = await destination.markdown(
            context,
            title,
            (dir, stem) => const MarkdownExporter().write(snapshot, dir, stem),
          );
        } else {
          final scene = CanvasSceneRenderer(snapshot);
          saved = await destination.save(
            context,
            title,
            choice.format,
            (file) => choice.format == CanvasFormat.pdf
                ? scene.pdf(file)
                : scene.png(file, dpi: choice.dpi),
          );
        }
      }
      if (mounted && saved != null) {
        _toast(l10n.exportSaved, kind: ToastKind.success);
      }
    } catch (e) {
      if (mounted) {
        _toast(l10n.studyExportError(errorText(e)), kind: ToastKind.error);
      }
    }
  }

  Future<bool> _saveCanvasText(
    String content, {
    required String name,
    required String mime,
    List<XTypeGroup> types = const [],
  }) async {
    if (MobilePlatform.embedded ||
        defaultTargetPlatform == TargetPlatform.android) {
      final temp = await Directory.systemTemp.createTemp('coursive-export-');
      try {
        final file = await File(
          file_path.join(temp.path, file_path.basename(name)),
        ).writeAsString(content);
        if (MobilePlatform.embedded) {
          return await MobilePlatform.share(file.path);
        }
        return await AndroidBridge.saveAs(file.path, name: name, mime: mime);
      } finally {
        await temp.delete(recursive: true);
      }
    }
    final destination = await getSaveLocation(
      suggestedName: name,
      acceptedTypeGroups: types,
    );
    if (destination == null || !mounted) return false;
    await File(destination.path).writeAsString(content);
    return true;
  }
}
