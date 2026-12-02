part of 'study_canvas.dart';

Future<Uint8List?> _readClipboardImage() => Pasteboard.image;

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

Future<_StudyImportFile?> _clipboardFile(
  Future<Uint8List?> Function() read,
) async {
  Uint8List? bytes;
  try {
    bytes = await read();
  } on MissingPluginException {
    return null;
  }
  if (bytes == null || bytes.isEmpty) return null;
  if (bytes.length > 300 << 20) throw FormatException(l10n.studyFileTooLarge);
  var extension = _clipboardImageExtension(bytes);
  if (extension == null) {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      try {
        final png = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (png == null) throw FormatException(l10n.studyShelfUnsupported);
        bytes = png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
    extension = 'png';
  }
  final image = bytes;
  return _StudyImportFile(
    '${l10n.commonImage}-${studyId()}.$extension',
    () async => image.length,
    () => Stream.value(image),
  );
}

extension _StudyFileImport on StudyCanvasState {
  Widget _fileDropTarget(Widget canvas) => DropTarget(
    enable:
        _reader.current == null &&
        !_importing &&
        ModalRoute.isCurrentOf(context) == true,
    onDragDone: (event) {
      final files = event.files.whereType<DropItemFile>().toList();
      if (files.isNotEmpty) {
        unawaited(_importDroppedFiles(files, _world(event.localPosition)));
      }
    },
    child: canvas,
  );

  Future<void> _importDroppedFiles(List<DropItemFile> files, Offset at) async {
    final access = <Uint8List>[];
    try {
      if (Platform.isMacOS) {
        for (final file in files) {
          if (file.extraAppleBookmark case final bookmark?) {
            if (await DesktopDrop.instance.startAccessingSecurityScopedResource(
              bookmark: bookmark,
            )) {
              access.add(bookmark);
            }
          }
        }
      }
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        await _import(provided: files, at: at);
      }
    } catch (e) {
      if (mounted) _toast(l10n.studyImportError('$e'));
    } finally {
      for (final bookmark in access) {
        try {
          await DesktopDrop.instance.stopAccessingSecurityScopedResource(
            bookmark: bookmark,
          );
        } on PlatformException {
          // Release the remaining grants even if a source has disappeared.
        }
      }
    }
  }

  static const _fileExtensions = [
    'pdf',
    'png',
    'jpg',
    'jpeg',
    'gif',
    'webp',
    'txt',
    'md',
    'markdown',
    'mp4',
    'mov',
    'm4v',
    'webm',
    'mkv',
  ];

  Future<void> _import({
    String? courseware,
    bool wholeCourse = false,
    List<XFile>? provided,
    bool fromClipboard = false,
    Offset? at,
  }) async {
    if (_importing) return;
    final d = document!;
    if (!d.editable(d.activeLayer)) {
      _toast(l10n.studyPickLayer);
      return;
    }
    setState(() {
      _importing = true;
      _status = l10n.studyImporting;
    });
    var picked = <AndroidMaterial>[];
    try {
      final files = <_StudyImportFile>[];
      if (provided != null) {
        files.addAll(provided.map(_StudyImportFile.local));
      } else if (fromClipboard) {
        final paths = Platform.isMacOS
            ? await widget.readClipboardFiles()
            : <String>[];
        for (final path in paths.toSet()) {
          final suffix = filePath.extension(path).toLowerCase();
          if (suffix.length > 1 &&
              _fileExtensions.contains(suffix.substring(1)) &&
              await FileSystemEntity.type(path) == FileSystemEntityType.file) {
            files.add(_StudyImportFile.local(XFile(path)));
          }
        }
        if (files.isEmpty) {
          if (paths.isNotEmpty) {
            if (mounted) _toast(l10n.studyShelfUnsupported);
            return;
          }
          final image = await _clipboardFile(widget.readClipboardImage);
          if (image == null) return;
          files.add(image);
        }
      } else if (courseware == null) {
        if (defaultTargetPlatform == TargetPlatform.android) {
          picked = await AndroidBridge.pickCanvasMaterials(
            _fileExtensions,
            multiple: true,
          );
          files.addAll(
            picked.map(
              (item) => _StudyImportFile(
                item.name,
                () async => item.length ?? -1,
                item.openRead,
              ),
            ),
          );
        } else {
          final selected = await openFiles(
            acceptedTypeGroups: [
              XTypeGroup(
                label: l10n.studyMaterials,
                extensions: _fileExtensions,
              ),
            ],
          );
          files.addAll(selected.map(_StudyImportFile.local));
        }
      }
      if (!mounted || document != d) return;
      final center = at ?? _world(_viewport.center(Offset.zero));
      var y = center.dy - (at == null ? 120 : 60);
      final failures = <String>[];
      // A library reference produces one batch; copied files produce one each.
      for (final file in <_StudyImportFile?>[
        if (courseware != null) null,
        ...files,
      ]) {
        if (!mounted || document != d) return;
        try {
          final dynamic out;
          if (file != null) {
            final length = await file.length();
            if (length > 300 << 20) {
              throw FormatException(l10n.studyFileTooLarge);
            }
            out = await widget.api.importCanvasAsset(
              widget.host.id,
              file.name,
              file.openRead(),
              length,
            );
          } else {
            out = wholeCourse || widget.standalone
                ? await widget.api.importCanvasMaterial(
                    widget.host.id,
                    courseware!,
                  )
                : await widget.api.importStudyCourseware(
                    widget.ctl.lectureId,
                    courseware!,
                  );
          }
          if (!mounted || document != d) return;
          if (!d.editable(d.activeLayer)) throw StateError(l10n.studyPickLayer);
          final cards = [
            for (final a in out['objects'] as List)
              StudyCard.fromJson(a as Map),
          ];
          if (cards.isEmpty) throw FormatException(l10n.studyShelfUnsupported);
          if (cards.length + d.cards.length > 2000) {
            throw FormatException(l10n.studyCardLimit);
          }
          d.checkpoint();
          for (final c in cards) {
            c.layer = d.activeLayer;
            c.rect = Rect.fromLTWH(
              center.dx - 160,
              y,
              c.rect.width,
              c.rect.height,
            );
            y += c.rect.height + 36;
          }
          d.cards.addAll(cards);
          _selection
            ..clear()
            ..add(cards.first.id);
          d.changed();
          _tool = StudyTool.select;
          if (!await flush()) break;
        } catch (e) {
          failures.add(file == null ? '$e' : '${file.name} · $e');
        }
      }
      if (mounted && failures.isNotEmpty) {
        _toast(l10n.studyImportError(failures.join('\n')));
      }
    } catch (e) {
      if (mounted) {
        final message = e is PlatformException && e.code == 'picker_busy'
            ? l10n.studyPickerBusy
            : '$e';
        _toast(l10n.studyImportError(message));
      }
    } finally {
      if (picked.isNotEmpty) {
        try {
          await AndroidBridge.releaseCanvasMaterials(picked);
        } on PlatformException catch (e) {
          if (mounted) _toast(l10n.studyImportError(e.message ?? e.code));
        }
      }
      if (mounted) {
        setState(() {
          _importing = false;
          if (_saveError == null) _status = l10n.studySaved;
        });
      }
    }
  }

  Future<bool> _exportCanvasFile({
    required String name,
    required String mime,
    required Future<void> Function(File) write,
  }) async {
    final filename = filePath.posix.basename(filePath.windows.basename(name));
    if (defaultTargetPlatform == TargetPlatform.android) {
      final temp = await Directory.systemTemp.createTemp('coursive-export-');
      try {
        final file = File(filePath.join(temp.path, 'export'));
        await write(file);
        if (!mounted) return false;
        return await AndroidBridge.saveAs(
          file.path,
          name: filename,
          mime: mime,
        );
      } finally {
        await temp.delete(recursive: true);
      }
    }
    final destination = await getSaveLocation(suggestedName: filename);
    if (destination == null || !mounted) return false;
    await write(File(destination.path));
    return true;
  }
}
