import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api.dart';
import '../../core/app_state.dart';
import '../../core/format.dart';
import '../../core/models.dart';
import '../../core/open_path.dart';
import '../../core/ui_slots.dart';
import '../../l10n/l10n.dart';
import '../../theme/prefs.dart';
import '../../theme/tokens.dart';
import '../courses/course_collection.dart';
import '../courses/course_page.dart';
import '../library/canvas_folder_browser.dart';
import 'unified_search.dart';

class MaterialsPage extends StatefulWidget {
  const MaterialsPage({super.key});
  @override
  State<MaterialsPage> createState() => _MaterialsPageState();
}

class _MaterialsPageState extends State<MaterialsPage> {
  String query = '';

  void _openFolder(Course course) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) {
          final app = context.read<AppState>();
          return Scaffold(
            appBar: AppBar(
              title: Text(course.title),
              actions: [
                TextButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => CoursePage(courseId: course.id),
                    ),
                  ),
                  child: Text(l10n.commonCourses),
                ),
              ],
            ),
            body: CanvasFolderBrowser(
              api: app.api,
              canvas: 'course:${course.id}',
              libraryRoot: app.daemon.libraryRoot,
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = query.toLowerCase();
    final matches = q.isEmpty
        ? const <Course>[]
        : sortCourses(
            context.watch<AppState>().courses.where(
              (c) =>
                  !c.hidden &&
                  '${c.title} ${c.teacher}'.toLowerCase().contains(q),
            ),
            context.watch<UiPrefs>(),
          );
    return Column(
      children: [
        const UiSlotOutlet(target: 'pack.sources'),
        Padding(
          // On wide windows the shell's assistant pill sits top right.
          padding: EdgeInsets.fromLTRB(
            Space.md,
            Space.md,
            context.isCompact ? Space.md : 104,
            Space.md,
          ),
          child: Row(
            children: [
              Expanded(
                child: SearchBar(
                  leading: const Icon(Icons.search),
                  hintText: l10n.catalogSearchHint,
                  onChanged: (v) => setState(() => query = v.trim()),
                ),
              ),
              IconButton(
                tooltip: l10n.screenLibrary,
                icon: const Icon(Icons.storage_rounded),
                onPressed: () {
                  final api = context.read<AppState>().api;
                  showDialog<void>(
                    context: context,
                    builder: (_) => _LibraryIndex(api: api),
                  );
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: query.isNotEmpty
              ? Column(
                  children: [
                    if (matches.isNotEmpty)
                      SizedBox(
                        height: 72,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(
                            horizontal: Space.md,
                          ),
                          itemCount: matches.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(width: Space.sm),
                          itemBuilder: (context, i) => SizedBox(
                            width: 280,
                            child: CourseRow(
                              course: matches[i],
                              onTap: () => _openFolder(matches[i]),
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: UnifiedResults(
                        api: context.read<AppState>().api,
                        query: query,
                      ),
                    ),
                  ],
                )
              : CourseCollection(onOpen: _openFolder),
        ),
      ],
    );
  }
}

class _LibraryIndex extends StatefulWidget {
  const _LibraryIndex({required this.api});
  final Api api;

  @override
  State<_LibraryIndex> createState() => _LibraryIndexState();
}

class _LibraryIndexState extends State<_LibraryIndex> {
  late Future<dynamic> library = widget.api.get('/api/library');
  bool rebuilding = false;
  String? result;

  Future<void> rebuild() async {
    if (rebuilding) return;
    setState(() {
      rebuilding = true;
      result = null;
    });
    try {
      final response = await widget.api.post('/api/library/reindex');
      if (!mounted) return;
      setState(() {
        result = l10n.libraryReindexed(response['indexed']);
        library = widget.api.get('/api/library');
      });
    } catch (error) {
      if (mounted) setState(() => result = l10n.libraryReindexFailed(error));
    } finally {
      if (mounted) setState(() => rebuilding = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(l10n.screenLibrary),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FutureBuilder<dynamic>(
            future: library,
            builder: (_, snapshot) {
              if (snapshot.hasError) {
                return Text(l10n.catalogLoadFailed(snapshot.error.toString()));
              }
              if (!snapshot.hasData) return const LinearProgressIndicator();
              final data = snapshot.data as Map;
              final stats = data['stats'] as Map? ?? {};
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "${stats['local_lectures'] ?? 0} ${l10n.libraryStatLocal} · ${fmtBytes(stats['bytes'] as num? ?? 0)}",
                  ),
                  if (canOpenFolders && data['root'] is String)
                    TextButton.icon(
                      onPressed: () => openPath(data['root']),
                      icon: const Icon(Icons.folder_open_outlined),
                      label: Text(l10n.commonOpenFolder),
                    ),
                ],
              );
            },
          ),
          if (result != null) Text(result!),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: rebuilding ? null : rebuild,
        child: Text(l10n.libraryReindex),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(l10n.commonClose),
      ),
    ],
  );
}
