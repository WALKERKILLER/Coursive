part of 'study_canvas.dart';

extension _StudySelectionExport on StudyCanvasState {
  CanvasRef _exportReference(String id, {bool ink = false}) => CanvasRef(
    widget.notebookId ?? widget.apiWorkspace,
    id,
    notebook: widget.standalone,
    ink: ink,
  );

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

  Future<void> _exportSelectionMarkdown() async {
    final d = document;
    if (d == null) return;
    final cards = d.cards
        .where((c) => _selection.contains(c.id) && d.visible(c.layer))
        .toList();
    final ink = d.strokes
        .where(
          (s) =>
              _detail.strokeIds.contains(s.id) &&
              s.points.isNotEmpty &&
              d.strokeVisible(s),
        )
        .toList();
    if (cards.isEmpty && ink.isEmpty) return;
    final title = l10n.studySelectionNote;
    final markdown = StringBuffer('# $title\n');
    for (final card in cards) {
      markdown.writeln(
        '\n## ${_cardHeader(card).replaceAll(RegExp(r'[\r\n]+'), ' ')}\n',
      );
      if (card.text.isNotEmpty) markdown.writeln(card.text);
      if (card.type == 'conversation' && card.conversationId.isNotEmpty) {
        final data = await widget.api.studyConversation(
          widget.apiWorkspace,
          card.conversationId,
        ) as Map;
        for (final turn
            in (data['turns'] as List? ?? const []).whereType<Map>()) {
          markdown.writeln(
            '\n${turn['question'] ?? ''}\n\n${studyPlainAnswer('${turn['answer'] ?? ''}')}',
          );
        }
      }
      markdown.writeln(
        '\n[${l10n.studySelectionOrigin}](${_exportReference(card.id).external})',
      );
    }
    if (ink.isNotEmpty) {
      final bounds = ink
          .map((s) => s.bounds)
          .reduce((a, b) => a.expandToInclude(b))
          .inflate(4);
      final scale = math.min(2.0, 1600 / bounds.longestSide);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)
        ..scale(scale)
        ..translate(-bounds.left, -bounds.top);
      canvas.drawRect(bounds, Paint()..color = Colors.white);
      for (final stroke in ink) {
        stroke.paint(canvas);
      }
      final picture = recorder.endRecording();
      try {
        final image = await picture.toImage(
          math.max(1, (bounds.width * scale).ceil()),
          math.max(1, (bounds.height * scale).ceil()),
        );
        try {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          if (data == null) throw StateError(l10n.studyInkSource);
          markdown.writeln(
            '\n![${l10n.studyInkSource}](data:image/png;base64,${base64Encode(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes))})',
          );
        } finally {
          image.dispose();
        }
      } finally {
        picture.dispose();
      }
      markdown.writeln(
        '\n[${l10n.studyInkSource}](${_exportReference(ink.first.id, ink: true).external})',
      );
    }
    if (!mounted || document != d) return;
    try {
      await _saveCanvasText(
        markdown.toString(),
        name: '$title.md',
        mime: 'text/markdown',
        types: const [
          XTypeGroup(label: 'Markdown', extensions: ['md']),
        ],
      );
    } catch (e) {
      if (mounted) _toast(l10n.studyExportError('$e'), kind: ToastKind.error);
    }
  }

  Future<bool> _saveCanvasText(
    String content, {
    required String name,
    required String mime,
    List<XTypeGroup> types = const [],
  }) async {
    if (MobilePlatform.embedded || defaultTargetPlatform == TargetPlatform.android) {
      final temp = await Directory.systemTemp.createTemp('coursive-export-');
      try {
        final file = await File(file_path.join(temp.path, file_path.basename(name)))
            .writeAsString(content);
        if (MobilePlatform.embedded) return await MobilePlatform.share(file.path);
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
