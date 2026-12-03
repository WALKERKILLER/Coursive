import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../l10n/l10n.dart';
import '../../widgets/coursive_markdown.dart' show openLibraryFile;
import '../library/markdown_material.dart';
import '../library/notebooks.dart';

/// Indexed source files stay in their course directory. The drawer can place or
/// drag a reference to one, while the library can open the original directly.
class CourseFiles extends StatefulWidget {
  const CourseFiles({
    super.key,
    required this.api,
    required this.courseId,
    this.onOpen,
    this.dragFile,
  });

  final Api api;
  final String courseId;
  final ValueChanged<String>? onOpen;
  final Widget Function(String path, Widget tile)? dragFile;

  @override
  State<CourseFiles> createState() => _CourseFilesState();
}

class _CourseFilesState extends State<CourseFiles> {
  late Future<List> _files = _load();

  Future<List> _load() async =>
      await widget.api.libraryCatalog(courseId: widget.courseId) as List;

  @override
  void didUpdateWidget(CourseFiles oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.courseId != widget.courseId || oldWidget.api != widget.api) {
      _files = _load();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List>(
    future: _files,
    builder: (context, snapshot) {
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
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final placing = widget.onOpen != null || widget.dragFile != null;
      final files = snapshot.requireData
          .whereType<Map>()
          .where((file) => !placing || file['canvas_id'] == null)
          .toList();
      if (files.isEmpty) return Center(child: Text(l10n.studyShelfNoFiles));
      return ListView.builder(
        itemCount: files.length,
        itemBuilder: (context, i) {
          final file = files[i];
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
                openCanvasSummary(context, {
                  'id': canvas,
                  'title': file['name'],
                });
              } else if (file['note_id'] case final String note) {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => MarkdownMaterialPage.note(note),
                  ),
                );
              } else {
                openLibraryFile(context, path);
              }
            },
          );
          return path.isEmpty
              ? tile
              : widget.dragFile?.call(path, tile) ?? tile;
        },
      );
    },
  );
}
