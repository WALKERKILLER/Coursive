import 'dart:async';
import 'dart:io';

import '../../core/platform_drop_target.dart';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;

import '../../core/android_bridge.dart';
import '../../core/api.dart';
import '../../core/open_path.dart';
import '../../core/models.dart';
import '../courseware/courseware_reader.dart';
import '../../core/reference_navigation.dart';
import '../../l10n/l10n.dart';

/// The drawer and the library page browse the same daemon-owned directory.
class CanvasFolderBrowser extends StatefulWidget {
  const CanvasFolderBrowser({
    super.key,
    required this.api,
    required this.canvas,
    required this.libraryRoot,
    this.initialDirectory = '',
    this.moveToCourse,
    this.initialQuery = '',
    this.externalSearch = false,
    this.onPlace,
    this.onAddToCanvas,
    this.dragFile,
    this.legacy,
    this.active = true,
  });
  final String initialDirectory;
  final Future<void> Function(String)? moveToCourse;
  final String initialQuery;
  final bool externalSearch;
  final Api api;
  final String canvas;
  final String? libraryRoot;
  final ValueChanged<String>? onPlace;
  final Future<void> Function(List<String>)? onAddToCanvas;
  final Widget Function(String path, Widget tile)? dragFile;
  final Widget? legacy;
  final bool active;

  @override
  State<CanvasFolderBrowser> createState() => _CanvasFolderBrowserState();
}

class _CanvasFolderBrowserState extends State<CanvasFolderBrowser>
    with WidgetsBindingObserver {
  String _dir = '', _libraryDir = '', _query = '';
  final _selected = <String>{};
  final _search = TextEditingController();
  List<Map>? _items;
  Object? _error;
  bool _busy = false, _showLegacy = false, _truncated = false;
  bool _choosingCanvas = false;
  int _request = 0;
  StreamSubscription? _events;
  StreamSubscription<FileSystemEvent>? _files;
  String? _watched;
  int _watchGeneration = 0;
  Timer? _refresh, _typing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _dir = widget.initialDirectory;
    _search.text = _query = widget.initialQuery;
    _listen();
  }

  void _listen() {
    _events = widget.api.sse('/api/events').listen((event) {
      if (event['type'] == 'canvas_folder_changed' ||
          event['type'] == 'lecture_changed' ||
          event['type'] == 'sync_done') {
        _schedule();
      }
    }, onError: (_) {});
    unawaited(_load());
  }

  @override
  void didUpdateWidget(CanvasFolderBrowser old) {
    super.didUpdateWidget(old);
    if (old.canvas != widget.canvas ||
        old.api != widget.api ||
        old.initialQuery != widget.initialQuery) {
      _request++;
      _stopWatching();
      _events?.cancel();
      _selected.clear();
      _dir = '';
      _search.text = _query = widget.initialQuery;
      _items = null;
      _error = null;
      _showLegacy = false;
      _listen();
    } else if (old.active && !widget.active) {
      _request++;
      _stopWatching();
    } else if (!old.active && widget.active ||
        old.libraryRoot != widget.libraryRoot) {
      unawaited(_load());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.active) _schedule();
  }

  void _schedule() {
    if (!mounted || !widget.active) return;
    _refresh?.cancel();
    _refresh = Timer(const Duration(milliseconds: 120), _load);
  }

  Future<void> _load() async {
    if (!mounted || !widget.active) return;
    final ticket = ++_request;
    try {
      final result = await widget.api.listCanvasFolder(
        widget.canvas,
        _dir,
        _query,
      );
      if (!mounted || ticket != _request) return;
      setState(() {
        _libraryDir = result['library_dir'] as String;
        _items = (result['items'] as List).cast<Map>();
        _truncated = result['truncated'] == true;
        _error = null;
      });
      unawaited(_watchDirectory());
    } catch (e) {
      if (mounted && ticket == _request) setState(() => _error = e);
    }
  }

  void _stopWatching() {
    _watchGeneration++;
    _watched = null;
    _files?.cancel();
    _files = null;
  }

  Future<void> _watchDirectory() async {
    final root = widget.libraryRoot;
    if (root == null || _libraryDir.isEmpty) return;
    final requested = path.joinAll([
      root,
      ...path.posix.split(_libraryDir),
      ...path.posix.split(_dir),
    ]);
    if (_watched == requested) return;
    _stopWatching();
    final generation = _watchGeneration;
    _watched = requested;
    try {
      final base = await Directory(root).resolveSymbolicLinks();
      final local = path.normalize(
        path.join(base, path.relative(requested, from: root)),
      );
      final directory = Directory(local);
      if (!path.isWithin(base, local) ||
          !path.equals(await directory.resolveSymbolicLinks(), local)) {
        return;
      }
      if (!mounted || generation != _watchGeneration) return;
      _files = directory.watch().listen(
        (_) => _schedule(),
        onError: (_) {
          if (generation == _watchGeneration) _stopWatching();
        },
        cancelOnError: true,
      );
    } on FileSystemException {
      if (generation == _watchGeneration) _stopWatching();
    } on UnsupportedError {
      if (generation == _watchGeneration) _stopWatching();
    }
  }

  void _navigate(String dir) {
    _stopWatching();
    _request++;
    setState(() {
      _query = '';
      _search.clear();
      _items = null;
      _dir = dir;
      _error = null;
    });
    unawaited(_load());
  }

  Future<String?> _prompt(String label, String initial) async {
    var text = initial;
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(label),
        content: TextFormField(
          initialValue: initial,
          autofocus: true,
          onChanged: (v) => text = v,
          onFieldSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, text.trim()),
            child: Text(l10n.commonSave),
          ),
        ],
      ),
    );
  }

  Future<void> _work(Future<void> Function() run) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await run();
    } catch (e) {
      if (mounted) _report(errorText(e));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _load();
      }
    }
  }

  Future<void> _addToCanvas(List<String> files) async {
    if (_choosingCanvas || widget.onAddToCanvas == null) return;
    _choosingCanvas = true;
    try {
      await widget.onAddToCanvas!(files);
    } finally {
      _choosingCanvas = false;
    }
  }

  void _report(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _mkdir() async {
    final canvas = widget.canvas, dir = _dir;
    final name = await _prompt(l10n.folderNew, '');
    if (name == null || name.isEmpty || !mounted || widget.canvas != canvas) {
      return;
    }
    await _work(() async {
      await widget.api.createCanvasFolder(canvas, _join(dir, name));
    });
  }

  Future<void> _move(String source) async {
    final canvas = widget.canvas;
    final target = await _prompt(l10n.folderMovePath, source);
    if (target == null ||
        target.isEmpty ||
        target == source ||
        !mounted ||
        widget.canvas != canvas) {
      return;
    }
    await _work(() async {
      await widget.api.moveCanvasFile(canvas, source, target);
    });
  }

  String _join(String dir, String leaf) => dir.isEmpty ? leaf : '$dir/$leaf';

  Future<void> _upload([List<XFile>? provided]) => _work(() async {
    final failures = <String>[];
    final dir = _dir, canvas = widget.canvas, api = widget.api;
    Future<void> add(
      String name,
      Stream<List<int>> Function() read,
      Future<int> Function() length,
    ) async {
      try {
        if (path.posix.basename(name) != name || name.contains('\\')) {
          throw FormatException(l10n.folderInvalidName);
        }
        final size = await length();
        await api.uploadCanvasFile(canvas, _join(dir, name), read(), size);
      } catch (e) {
        failures.add('$name · ${errorText(e, fallback: l10n.spaceImportFailed)}');
      }
    }

    if (provided == null && defaultTargetPlatform == TargetPlatform.android) {
      final picked = await AndroidBridge.pickCanvasMaterials(
        const [],
        multiple: true,
      );
      try {
        for (final item in picked) {
          await add(item.name, item.openRead, () async => item.length ?? -1);
        }
      } finally {
        if (picked.isNotEmpty) {
          await AndroidBridge.releaseCanvasMaterials(picked);
        }
      }
    } else {
      final files = provided ?? await openFiles();
      for (final f in files) {
        Uint8List? access;
        try {
          if (Platform.isMacOS &&
              f is DropItemFile &&
              f.extraAppleBookmark != null) {
            if (await DesktopDrop.instance.startAccessingSecurityScopedResource(
              bookmark: f.extraAppleBookmark!,
            )) {
              access = f.extraAppleBookmark;
            }
          }
          await add(f.name, f.openRead, f.length);
        } finally {
          if (access != null) {
            await DesktopDrop.instance.stopAccessingSecurityScopedResource(
              bookmark: access,
            );
          }
        }
      }
    }
    if (failures.isNotEmpty && mounted) _report(failures.join('\n'));
  });

  Future<void> _parsePDF(String relative) async {
    final api = widget.api, canvas = widget.canvas;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.folderParsePDF),
        content: Text(l10n.folderParseDescription),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.folderParsePDF),
          ),
        ],
      ),
    );
    if (proceed != true || !mounted || widget.canvas != canvas) return;
    Map? result;
    await _work(() async {
      result = await api.parseFolderPDF(canvas, relative);
    });
    if (!mounted || widget.canvas != canvas || result == null) return;
    final file = CoursewareFile({
      'name': path.posix.basename(relative),
      'path': relative,
      'parse': result,
    });
    await openCoursewareReader(
      context,
      file,
      lectureId: '',
      preparedBy: api,
      onRef: openRef,
    );
  }

  Future<void> _open(String relative) {
    final canvas = widget.canvas;
    return _work(
      () => openFolderOriginal(
        widget.api,
        canvas,
        relative,
        widget.libraryRoot,
        _libraryDir,
        currentOwner: () => mounted && widget.canvas == canvas,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_showLegacy && widget.legacy != null) {
      return Column(
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: BackButton(
              onPressed: () => setState(() => _showLegacy = false),
            ),
          ),
          Expanded(child: widget.legacy!),
        ],
      );
    }
    final items = _items;
    return PlatformDropTarget(
      enable: widget.active && !_busy,
      onDragDone: (e) =>
          unawaited(_upload(e.files.whereType<DropItemFile>().toList())),
      child: Column(
        children: [
          Row(
            children: [
              if (_selected.isNotEmpty)
                IconButton(
                  tooltip: l10n.coursePlaceItems,
                  icon: const Icon(Icons.add_to_photos_outlined),
                  onPressed: _busy
                      ? null
                      : () => _addToCanvas(_selected.toList()),
                ),
              if (_dir.isNotEmpty)
                BackButton(
                  onPressed: () => _navigate(
                    path.posix.dirname(_dir) == '.'
                        ? ''
                        : path.posix.dirname(_dir),
                  ),
                ),
              Expanded(
                child: Text(
                  _dir.isEmpty ? l10n.folderRoot : _dir,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: l10n.folderNew,
                onPressed: _busy ? null : _mkdir,
                icon: const Icon(Icons.create_new_folder_outlined),
              ),
              IconButton(
                tooltip: l10n.folderUpload,
                onPressed: _busy ? null : () => _upload(),
                icon: const Icon(Icons.upload_file_outlined),
              ),
              IconButton(
                tooltip: l10n.folderRefresh,
                onPressed: _load,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          if (!widget.externalSearch)
            TextField(
              key: const ValueKey('material-folder-search'),
              controller: _search,
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search),
                hintText: l10n.folderSearch,
              ),
              onChanged: (value) {
                _request++;
                _query = value.trim();
                _typing?.cancel();
                _typing = Timer(const Duration(milliseconds: 200), _load);
              },
            ),
          if (_busy) const LinearProgressIndicator(),
          if (widget.legacy != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _showLegacy = true),
                child: Text(l10n.folderCourseSources),
              ),
            ),
          Expanded(
            child: _error != null
                ? Center(
                    child: TextButton(
                      onPressed: _load,
                      child: Text(
                        '${errorText(_error!, fallback: l10n.spaceUnavailable)} ${l10n.commonRetry}',
                      ),
                    ),
                  )
                : items == null
                ? const Center(child: CircularProgressIndicator())
                : items.isEmpty
                ? Center(
                    child: Text(
                      _query.isEmpty ? l10n.folderEmpty : l10n.folderNoResults,
                    ),
                  )
                : ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (_, i) {
                      final item = items[i],
                          rel = item['path'] as String,
                          isDir = item['directory'] == true;
                      final tile = ListTile(
                        dense: true,
                        key: ValueKey('material-entry-$rel'),
                        leading: !isDir && widget.onAddToCanvas != null
                            ? Checkbox(
                                value: _selected.contains(rel),
                                onChanged: (_) => setState(
                                  () => _selected.contains(rel)
                                      ? _selected.remove(rel)
                                      : _selected.add(rel),
                                ),
                              )
                            : Icon(
                                isDir
                                    ? Icons.folder_outlined
                                    : Icons.insert_drive_file_outlined,
                              ),
                        title: Text(
                          _query.isEmpty ? path.posix.basename(rel) : rel,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => isDir ? _navigate(rel) : _open(rel),
                        trailing: PopupMenuButton<String>(
                          onSelected: (action) {
                            if (action == 'canvas') {
                              _addToCanvas([rel]);
                            } else if (action == 'course') {
                              _work(() => widget.moveToCourse!(rel));
                            } else if (action == 'move') {
                              _move(rel);
                            } else if (action == 'parse') {
                              _parsePDF(rel);
                            } else {
                              widget.onPlace?.call(rel);
                            }
                          },
                          itemBuilder: (_) => [
                            if (!isDir && widget.moveToCourse != null)
                              PopupMenuItem(
                                value: "course",
                                child: Text(l10n.shelfMove),
                              ),
                            if (!isDir && widget.onAddToCanvas != null)
                              PopupMenuItem(
                                value: 'canvas',
                                child: Text(l10n.coursePlaceItems),
                              ),
                            if (!isDir && rel.toLowerCase().endsWith('.pdf'))
                              PopupMenuItem(
                                value: 'parse',
                                child: Text(l10n.folderParsePDF),
                              ),
                            if (!isDir && widget.onPlace != null)
                              PopupMenuItem(
                                value: 'place',
                                child: Text(l10n.studyShelfPlace),
                              ),
                            PopupMenuItem(
                              value: 'move',
                              child: Text(l10n.folderMove),
                            ),
                          ],
                        ),
                      );
                      return isDir
                          ? tile
                          : widget.dragFile?.call(rel, tile) ?? tile;
                    },
                  ),
          ),
          if (_truncated) Text(l10n.folderRefineSearch),
        ],
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _request++;
    _refresh?.cancel();
    _typing?.cancel();
    _events?.cancel();
    _stopWatching();
    _search.dispose();
    super.dispose();
  }
}

Future<void> openFolderOriginal(
  Api api,
  String id,
  String relative,
  String? root,
  String libraryDir, {
  required bool Function() currentOwner,
}) async {
  if (root == null || libraryDir.isEmpty) {
    throw UserFacingError(l10n.studyEvidenceMissing);
  }
  // Recheck the owning folder and canonical local path before handing a file to the OS.

  final current = await api.listCanvasFolder(
    id,
    path.posix.dirname(relative) == '.' ? '' : path.posix.dirname(relative),
  );
  if (!currentOwner() ||
      current['library_dir'] != libraryDir ||
      !(current['items'] as List).any(
        (it) => it['path'] == relative && it['directory'] == false,
      )) {
    throw UserFacingError(l10n.studyEvidenceMissing);
  }
  final base = await Directory(root).resolveSymbolicLinks();
  final local = path.normalize(
    path.joinAll([
      base,
      ...path.posix.split(libraryDir),
      ...path.posix.split(relative),
    ]),
  );
  if (!path.isWithin(base, local) ||
      !path.equals(await File(local).resolveSymbolicLinks(), local)) {
    throw UserFacingError(l10n.studyEvidenceMissing);
  }
  if (!currentOwner() || !(await openStudyOriginal(local))) {
    throw UserFacingError(l10n.studyEvidenceMissing);
  }
}
