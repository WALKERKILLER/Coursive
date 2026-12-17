part of 'study_canvas.dart';

const _recordingExtensions = {
  'mp4',
  'mov',
  'm4v',
  'webm',
  'mkv',
  'm4a',
  'wav',
  'ogg',
  'mp3',
};
const _officeExtensions = {'doc', 'docx', 'ppt', 'pptx'};

String? _clipboardImageExtension(Uint8List bytes) {
  bool matches(List<int> signature, [int at = 0]) =>
      bytes.length >= at + signature.length &&
      listEquals(bytes.sublist(at, at + signature.length), signature);
  if (matches([137, 80, 78, 71, 13, 10, 26, 10])) return 'png';
  if (matches([255, 216, 255])) return 'jpg';
  if (matches(ascii.encode('GIF87a')) || matches(ascii.encode('GIF89a'))) {
    return 'gif';
  }
  if (matches(ascii.encode('RIFF')) && matches(ascii.encode('WEBP'), 8)) {
    return 'webp';
  }
  return null;
}

class _StudyImportFile {
  _StudyImportFile(this.name, this.length, this.openRead);
  factory _StudyImportFile.local(XFile file) =>
      _StudyImportFile(file.name, file.length, file.openRead);
  final String name;
  final Future<int> Function() length;
  final Stream<List<int>> Function() openRead;
}

extension _StudyImport on StudyCanvasState {
  Future<void> _import({
    String? courseware,
    bool wholeCourse = false,
    bool fromClipboard = false,
    List<XFile> dropped = const [],
    Offset? at,
    StudyCard? retry,
  }) async {
    final d = document;
    if (d == null || !d.editable(retry?.layer ?? d.activeLayer)) {
      _toast(l10n.studyPickLayer, kind: ToastKind.warning);
      return;
    }
    var picked = <AndroidMaterial>[];
    try {
      final files = dropped.map(_StudyImportFile.local).toList();
      if (fromClipboard) {
        final paths = Platform.isMacOS
            ? await widget.readClipboardFiles()
            : <String>[];
        for (final path in paths.toSet()) {
          if (await FileSystemEntity.type(path) == FileSystemEntityType.file) {
            files.add(_StudyImportFile.local(XFile(path)));
          }
        }
        if (files.isEmpty && paths.isEmpty) {
          Uint8List? bytes;
          try {
            bytes = await widget.readClipboardImage();
          } on MissingPluginException {
            // Some hosts provide only Flutter's text clipboard.
          }
          if (bytes != null && bytes.isNotEmpty) {
            if (bytes.length > 300 << 20) {
              throw _ImportIssue(l10n.studyImportSizeLimit(300));
            }
            var ext = _clipboardImageExtension(bytes);
            if (ext == null) {
              // Windows clipboard bitmaps and platform-specific image encodings.
              final codec = await ui.instantiateImageCodec(bytes);
              try {
                final frame = await codec.getNextFrame();
                try {
                  final png = await frame.image.toByteData(
                    format: ui.ImageByteFormat.png,
                  );
                  if (png == null) {
                    throw _ImportIssue(l10n.studyShelfUnsupported);
                  }
                  bytes = png.buffer.asUint8List(
                    png.offsetInBytes,
                    png.lengthInBytes,
                  );
                } finally {
                  frame.image.dispose();
                }
              } finally {
                codec.dispose();
              }
              ext = 'png';
            }
            final image = bytes;
            files.add(
              _StudyImportFile(
                '${l10n.commonImage}-${studyId()}.$ext',
                () async => image.length,
                () => Stream.value(image),
              ),
            );
          } else {
            final data = await Clipboard.getData(Clipboard.kTextPlain);
            final uri = _webAddress(data?.text);
            if (mounted && document == d && uri != null) {
              await _importMediaLink(pasted: uri, at: at);
            }
            return;
          }
        }
      } else if (courseware == null && dropped.isEmpty) {
        if (Platform.isAndroid) {
          picked = await AndroidBridge.pickCanvasMaterials(
            const [],
            multiple: retry == null,
          );
          files.addAll(
            picked.map(
              (f) => _StudyImportFile(
                f.name,
                () async => f.length ?? -1,
                f.openRead,
              ),
            ),
          );
        } else if (retry == null) {
          files.addAll((await openFiles()).map(_StudyImportFile.local));
        } else {
          final file = await openFile();
          if (file != null) files.add(_StudyImportFile.local(file));
        }
        if (retry != null &&
            files.isNotEmpty &&
            files.single.name != retry.title) {
          if (mounted) _toast(l10n.studyRetrySameFile, kind: ToastKind.warning);
          return;
        }
      }
      if (!mounted ||
          document != d ||
          !d.editable(retry?.layer ?? d.activeLayer)) {
        return;
      }
      final inputs = <_StudyImportFile?>[
        if (courseware != null) null,
        ...files,
      ];
      if (inputs.isEmpty || (retry != null && inputs.length != 1)) return;
      if (retry == null && d.cards.length + inputs.length > 2000) {
        _toast(l10n.studyCardLimit, kind: ToastKind.warning);
        return;
      }
      final center = at ?? _world(_viewport.center(Offset.zero));
      final pending = <StudyCard>[];
      if (retry == null) d.checkpoint();
      for (int i = 0; i < inputs.length; i++) {
        final card =
            retry ??
            StudyCard(
              id: studyId(),
              type: 'text',
              layer: d.activeLayer,
              generation: 'import-pending',
              title: inputs[i]?.name ?? file_path.posix.basename(courseware!),
              rect: Rect.fromLTWH(
                center.dx - 160 + i * 650,
                center.dy - 60,
                380,
                112,
              ),
            );
        if (retry == null) d.cards.add(card);
        pending.add(card);
      }
      if (retry == null) {
        _selection
          ..clear()
          ..add(pending.first.id);
        _tool = StudyTool.select;
        d.changed();
      }
      // All placeholders are already interactive. Copy files sequentially to bound disk I/O.
      for (int i = 0; i < inputs.length; i++) {
        if (!mounted || document != d) return;
        if (!d.cards.contains(pending[i])) continue;
        await _fillImport(d, pending[i], inputs[i], courseware, wholeCourse);
      }
    } catch (e) {
      if (mounted) {
        _toast(
          l10n.studyImportError(
            e is _ImportIssue ? e.message : l10n.studyCheckFile,
          ),
        );
      }
    } finally {
      if (picked.isNotEmpty) await AndroidBridge.releaseCanvasMaterials(picked);
    }
  }

  Future<void> _insertPlainLink(StudyDocument d, Uri uri, Offset? at) async {
    if (!d.editable(d.activeLayer)) return;
    if (d.cards.length >= 2000) {
      _toast(l10n.studyCardLimit, kind: ToastKind.warning);
      return;
    }
    final card = StudyCard(
      id: studyId(),
      type: 'text',
      layer: d.activeLayer,
      title: uri.host,
      text: uri.toString(),
      generation: 'web-link',
      rect: Rect.fromCenter(
        center: at ?? _world(_viewport.center(Offset.zero)),
        width: 380,
        height: 110,
      ),
    );
    d.checkpoint();
    d.cards.add(card);
    _tool = StudyTool.select;
    _selection
      ..clear()
      ..add(card.id);
    d.changed();
    await flush(commitEditor: false);
  }

  Future<void> _fillImport(
    StudyDocument d,
    StudyCard placeholder,
    _StudyImportFile? file,
    String? courseware,
    bool wholeCourse,
  ) async {
    if (_importProgress.containsKey(placeholder.id)) return;
    final progress = ValueNotifier<double?>(null);
    _update(() => _importProgress[placeholder.id] = progress);
    bool current() => mounted && document == d && d.cards.contains(placeholder);
    try {
      final dynamic result;
      if (file != null) {
        final length = await file.length();
        final ext = file_path
            .extension(file.name)
            .toLowerCase()
            .replaceFirst('.', '');
        final limit = _recordingExtensions.contains(ext) ? 8 << 30 : 300 << 20;
        if (length > limit) {
          throw _ImportIssue(l10n.studyImportSizeLimit(limit >> 20));
        }
        var sent = 0;
        final body = file.openRead().map((chunk) {
          if (!current()) throw StateError(l10n.commonCancel);
          sent += chunk.length;
          if (sent > limit) {
            throw _ImportIssue(l10n.studyImportSizeLimit(limit >> 20));
          }
          if (length > 0) {
            final fraction = (sent / length).clamp(0.0, 1.0);
            if (fraction >= (progress.value ?? 0) + .01 || fraction == 1) {
              progress.value = fraction;
            }
          }
          return chunk;
        });
        result = widget.standalone
            ? await widget.api.upload(
                '${widget.canvasPath}/assets',
                {'name': file.name, 'paged': '1'},
                body,
                length,
              )
            : await widget.api.importStudyAsset(
                widget.canvasId,
                file.name,
                body,
                length,
              );
      } else {
        result = wholeCourse
            ? await widget.api.importStudyMaterial(
                widget.canvasId,
                courseware!,
              )
            : await widget.api.importStudyCourseware(
                widget.canvasId,
                courseware!,
              );
      }
      if (!current()) return;
      if (!d.editable(placeholder.layer)) throw StateError(l10n.studyPickLayer);
      final data = result['objects'] as List;
      if (data.isEmpty) throw _ImportIssue(l10n.studyShelfUnsupported);
      if (d.cards.length - 1 + data.length > 2000) {
        throw _ImportIssue(l10n.studyCardLimit);
      }
      final cards = <StudyCard>[];
      var top = placeholder.rect.top;
      for (final row in data) {
        final card = StudyCard.fromJson({
          ...row as Map,
          if (cards.isEmpty) 'id': placeholder.id,
          'layer': placeholder.layer,
        });
        final resized = placeholder.rect.size != const Size(380, 112);
        card.rect = Rect.fromLTWH(
          placeholder.rect.left,
          top,
          resized ? placeholder.rect.width : card.rect.width,
          resized ? placeholder.rect.height : card.rect.height,
        );
        card.headerTitle = placeholder.headerTitle;
        card.rotation = placeholder.rotation;
        card.quarterTurns = placeholder.quarterTurns;
        card.positionLocked = placeholder.positionLocked;
        card.collapsed = placeholder.collapsed;
        top += card.rect.height + 36;
        cards.add(card);
      }
      final index = d.cards.indexOf(placeholder);
      d.cards.replaceRange(index, index + 1, cards);
      d.changed();
      await flush(commitEditor: false);
    } catch (e) {
      if (current()) {
        _toast(
          l10n.studyImportError(
            e is _ImportIssue ? e.message : l10n.studyCheckFile,
          ),
        );
      }
    } finally {
      _importProgress.remove(placeholder.id);
      if (mounted) _update(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) => progress.dispose());
    }
  }

  Widget _importBody(StudyCard card) {
    final progress = _importProgress[card.id];
    if (progress == null) {
      return Center(
        child: TextButton.icon(
          icon: const Icon(Icons.refresh),
          label: Text(l10n.studyRetryImport),
          onPressed: () => _import(retry: card),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: ValueListenableBuilder<double?>(
        valueListenable: progress,
        builder: (_, value, _) => Center(
          child: LinearProgressIndicator(
            value: value == 1 ? null : value,
            semanticsLabel: l10n.studyImporting,
          ),
        ),
      ),
    );
  }

  Future<void> _openOffice(StudyCard card) async {
    final base = widget.pdfLibraryRoot;
    if (base == null ||
        card.source.isEmpty ||
        (card.generation != 'file-original' &&
            !_officeExtensions.contains(
              file_path.posix
                  .extension(card.source)
                  .toLowerCase()
                  .replaceFirst('.', ''),
            ))) {
      return;
    }
    final scope = widget.standalone
        ? 'notebooks/${widget.notebookId}'
        : widget.ctl.lecture?.dir;
    if (scope == null || scope.isEmpty) return;
    final folder = file_path.join(base, scope, 'study-assets');
    final path = file_path.normalize(file_path.join(base, card.source));
    try {
      final local = await File(path).resolveSymbolicLinks();
      if (file_path.isWithin(
            await Directory(folder).resolveSymbolicLinks(),
            local,
          ) &&
          (card.generation == 'file-original' && !Platform.isAndroid
              ? await revealPath(local)
              : await openStudyOriginal(local))) {
        return;
      }
    } on FileSystemException {
      /* An externally moved original may be unavailable. */
    }
    if (mounted) _toast(l10n.studyOriginalUnavailable, kind: ToastKind.warning);
  }
}

Uri? _webAddress(String? raw) {
  if (raw == null || raw.length > 8192) return null;
  final uri = Uri.tryParse(raw.trim());
  return uri != null &&
          const {'https', 'http'}.contains(uri.scheme) &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty
      ? uri
      : null;
}

class _ImportIssue implements Exception {
  const _ImportIssue(this.message);
  final String message;
}
