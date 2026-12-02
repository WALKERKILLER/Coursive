part of 'study_canvas.dart';

extension _OriginalMaterial on StudyCanvasState {
  // A runnable attachment can be inspected in the desktop file manager.
  bool _revealOriginal(StudyCard card) =>
      !Platform.isAndroid &&
      const {
        '.app',
        '.exe',
        '.com',
        '.bat',
        '.cmd',
        '.lnk',
        '.url',
        '.desktop',
        '.command',
        '.ps1',
        '.vbs',
        '.msi',
        '.scr',
        '.scf',
        '.hta',
        '.sh',
      }.contains(filePath.posix.extension(card.source).toLowerCase());

  Widget _fileCardBody(StudyCard card) => Center(
    child: TextButton.icon(
      icon: const Icon(Icons.insert_drive_file_outlined),
      label: Text(
        _revealOriginal(card)
            ? l10n.commonOpenInFileManager
            : l10n.coursewareOpenOriginal,
      ),
      onPressed: () => _openOriginal(document!, card),
    ),
  );

  Future<void> _openOriginal(StudyDocument doc, StudyCard card) async {
    try {
      // Check the stored card and the local library again on every open.
      if (!await flush() ||
          !mounted ||
          document != doc ||
          !doc.cards.contains(card))
        return;
      final original = await widget.api.readCanvasOriginal(
        widget.host.id,
        card.id,
      );
      if (!mounted ||
          document != doc ||
          !doc.cards.contains(card) ||
          !doc.visible(card.layer) ||
          original['source'] != card.source)
        return;
      final scope = widget.standalone
          ? 'notebooks/${widget.host.notebookId}'
          : widget.ctl.lecture?.dir;
      final root = widget.pdfLibraryRoot;
      final rel = card.source;
      if (root == null ||
          scope == null ||
          !filePath.posix.isWithin('$scope/study-assets', rel) ||
          filePath.posix.normalize(rel) != rel ||
          rel.contains('\\') ||
          rel.contains(':') ||
          filePath.posix.isAbsolute(rel))
        throw FormatException(l10n.studyEvidenceMissing);
      final base = await Directory(root).resolveSymbolicLinks();
      final path = filePath.joinAll([base, ...filePath.posix.split(rel)]);
      final file = File(path);
      if (!filePath.equals(await file.resolveSymbolicLinks(), path))
        throw FormatException(l10n.studyEvidenceMissing);
      if (!mounted || document != doc || !doc.cards.contains(card)) return;
      final opened = _revealOriginal(card)
          ? await revealPath(path)
          : await openPath(path);
      if (!opened && mounted) _toast(l10n.studyEvidenceMissing);
    } catch (e) {
      if (mounted) _toast('$e');
    }
  }
}

class _OriginalPreview extends StatefulWidget {
  const _OriginalPreview({
    super.key,
    required this.title,
    required this.close,
    required this.read,
    required this.install,
  });
  final String title;
  final VoidCallback close;
  final Future<Map> Function() read;
  final bool Function(Map) install;
  @override
  State<_OriginalPreview> createState() => _OriginalPreviewState();
}

class _OriginalPreviewState extends State<_OriginalPreview> {
  late Future<void> _loading = _load();
  Future<void> _load() async {
    final data = await widget.read();
    if (mounted && !widget.install(data))
      throw FormatException(l10n.studySelectionChanged);
  }

  @override
  Widget build(BuildContext context) => _MaterialFocusScaffold(
    title: widget.title,
    close: widget.close,
    closeAside: () {},
    aside: null,
    body: FutureBuilder<void>(
      future: _loading,
      builder: (_, result) => Center(
        child: result.hasError
            ? TextButton(
                onPressed: () => setState(() => _loading = _load()),
                child: Text(l10n.commonRetry),
              )
            : const CircularProgressIndicator(),
      ),
    ),
  );
}
