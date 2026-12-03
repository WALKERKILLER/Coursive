import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../l10n/l10n.dart';
import '../../widgets/coursive_markdown.dart' show openLibraryFile;
import '../library/markdown_material.dart';
import '../library/notebooks.dart';

/// Indexed source files stay in their course directory. The drawer can place or
/// drag a reference to one, while the library can open the original directly.
class CourseFiles extends StatefulWidget {
  const CourseFiles({super.key, required this.api, required String courseId})
    : scope = courseId,
      currentLecture = null,
      onOpen = null,
      dragFile = null;

  const CourseFiles.forCanvas({
    super.key,
    required this.api,
    required String canvasId,
    this.currentLecture,
    required ValueChanged<String> this.onOpen,
    this.dragFile,
  }) : scope = canvasId;

  final Api api;
  final String scope;
  final String? currentLecture;
  final ValueChanged<String>? onOpen;
  final Widget Function(String path, Widget tile)? dragFile;

  @override
  State<CourseFiles> createState() => _CourseFilesState();
}

class _CourseFilesState extends State<CourseFiles> {
  String _query = '';
  late Future<List> _files = _load();

  Future<List> _load() async =>
      (widget.onOpen == null
              ? await widget.api.libraryCatalog(courseId: widget.scope)
              : await widget.api.listCanvasMaterials(widget.scope))
          as List;

  @override
  void didUpdateWidget(CourseFiles oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope ||
        (oldWidget.onOpen == null) != (widget.onOpen == null) ||
        oldWidget.api != widget.api) {
      _query = '';
      _files = _load();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List>(
    future: _files,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError) {
        return Center(
          child: TextButton(
            onPressed: () => setState(() {
              _files = _load();
            }),
            child: Text(l10n.catalogLoadFailed('${snapshot.error}')),
          ),
        );
      }
      final files = snapshot.requireData.whereType<Map>().toList();
      if (files.isEmpty) return Center(child: Text(l10n.studyShelfNoFiles));
      final groups = <String, List<Map>>{};
      for (final file in files) {
        if (!(file['name'] as String).toLowerCase().contains(_query)) continue;
        (groups[file['lecture_id'] as String? ?? ''] ??= []).add(file);
      }
      final rows = <Object>[
        for (final group in groups.entries) ...[
          if (group.key.isEmpty)
            l10n.courseSharedFiles
          else if (group.key == widget.currentLecture)
            l10n.courseCurrentFiles(
              group.value.first['lecture'] as String? ?? group.key,
            )
          else
            group.value.first['lecture'] as String? ?? group.key,
          ...group.value,
        ],
      ];
      return Column(
        children: [
          TextField(
            key: ValueKey(widget.scope),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: l10n.courseFileNameSearch,
            ),
            onChanged: (value) =>
                setState(() => _query = value.trim().toLowerCase()),
          ),
          Expanded(
            child: rows.isEmpty
                ? Center(child: Text(l10n.folderNoResults))
                : ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (context, i) {
                      final row = rows[i];
                      if (row is String) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: Text(
                            row,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        );
                      }
                      return _fileTile(context, row as Map);
                    },
                  ),
          ),
        ],
      );
    },
  );

  Widget _fileTile(BuildContext context, Map file) {
    final path = file['path'] as String? ?? '';
    final tile = ListTile(
      leading: const Icon(Icons.description_outlined),
      title: Text(
        file['name'] as String,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(path, maxLines: 1, overflow: TextOverflow.ellipsis),
      enabled: path.isNotEmpty,
      onTap: () {
        final open = widget.onOpen;
        if (open != null) {
          open(path);
        } else if (file['canvas_id'] case final String canvas) {
          openCanvasSummary(context, {'id': canvas, 'title': file['name']});
        } else if (file['note_id'] case final String note) {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => MarkdownMaterialPage.note(note)),
          );
        } else {
          openLibraryFile(context, path);
        }
      },
    );
    return path.isEmpty ? tile : widget.dragFile?.call(path, tile) ?? tile;
  }
}
