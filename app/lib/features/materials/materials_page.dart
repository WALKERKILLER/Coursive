import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart' show XFile;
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
import 'unified_search.dart';
import 'import_materials.dart';
import '../assistant/tasks_page.dart';
import '../library/canvas_folder_browser.dart';
import '../../core/space.dart' as domain;

import 'dart:async';

class MaterialsPage extends StatefulWidget {
  const MaterialsPage({super.key, this.pickFiles});
  final Future<List<XFile>> Function()? pickFiles;
  @override
  State<MaterialsPage> createState() => _MaterialsPageState();
}

class _MaterialsPageState extends State<MaterialsPage> {
  String query = '';
  bool connected = false;
  String? loadError;
  String? get selected => context.read<UiPrefs>().materialSpace;
  void select(String? id) =>
      context.read<UiPrefs>().update((p) => p.materialSpace = id);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final online = Provider.of<AppState>(context).connected;
    if (connected == online) return;
    connected = online;
    if (online) {
      _refresh();
    } else {
      version++;
    }
  }

  List<domain.Space>? spaces;
  bool hasPersonal = false;
  StreamSubscription? events;
  int version = 0;
  @override
  void initState() {
    super.initState();
    events = context.read<AppState>().events.listen((event) {
      if ([
        'sync_done',
        'courses_changed',
        'canvas_folder_changed',
        'library_changed',
      ].contains(event['type']))
        _refresh();
    });
  }

  @override
  void dispose() {
    events?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final app = context.read<AppState>();
    final request = ++version;
    if (!app.connected) return;
    try {
      List<domain.Space> catalog;
      try {
        catalog = await app.api.spaces();
      } on ApiError catch (error) {
        if (error.status != 404) rethrow;
        if (!mounted || request != version) return;
        setState(() {
          spaces = null;
          hasPersonal = false;
          loadError = null;
        });
        return;
      }
      final personal = await app.api.listCanvasFolder(domain.Space.personal);
      if (!mounted || request != version) return;
      setState(() {
        spaces = catalog.where((s) => s.state == 'active').toList();
        hasPersonal = (personal['items'] as List).isNotEmpty;
        loadError = null;
      });
      if (selected != null && !spaces!.any((s) => s.roots.contains(selected)))
        select(null);
    } catch (error) {
      if (!mounted || request != version) return;
      setState(
        () => loadError = error is ApiError && error.status == 422
            ? l10n.spaceDamaged
            : l10n.spaceUnavailable,
      );
    }
  }

  Future<void> _import() async {
    final owner = spaces == null
        ? domain.Space.personal
        : selected ?? domain.Space.personal;
    if (await importMaterials(context, owner: owner, pick: widget.pickFiles) &&
        mounted) {
      select(owner);
      _refresh();
    }
  }

  void _openCourse(Course course) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => CoursePage(courseId: course.id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final q = query.toLowerCase();
    final all = spaces;
    final ids = all?.map((s) => s.courseId).whereType<String>().toSet();
    final saved = context.watch<UiPrefs>().materialSpace;
    final owner = app.connected && spaces != null ? saved : null;
    if (loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Space.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(loadError!, textAlign: TextAlign.center),
              TextButton(onPressed: _refresh, child: Text(l10n.commonRetry)),
            ],
          ),
        ),
      );
    }
    final labels = <String, String>{
      domain.Space.personal: l10n.spacePersonal,
      if (all == null)
        for (final c in app.courses) 'course:${c.id}': c.title,
      if (all != null)
        for (final space in all)
          for (final root in space.roots)
            if (root != domain.Space.personal)
              root: space.courseId == null
                  ? '${l10n.spacePersonal} · ${app.courses.where((c) => "course:${c.id}" == root).firstOrNull?.title ?? l10n.spacePersonal}'
                  : space.title,
    };

    final matches = q.isEmpty
        ? const <Course>[]
        : sortCourses(
            context.watch<AppState>().courses.where(
              (c) =>
                  (ids == null || ids.contains(c.id)) &&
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
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: Space.md),
          child: Theme(
            data: Theme.of(context).copyWith(
              visualDensity: VisualDensity.standard,
              materialTapTargetSize: MaterialTapTargetSize.padded,
            ),
            child: Row(
              children: [
                if (app.courses.isNotEmpty || hasPersonal || owner != null)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      visualDensity: VisualDensity.standard,
                    ),
                    onPressed: app.connected ? _import : null,
                    icon: const Icon(Icons.add),
                    label: Text(l10n.spaceImport),
                  ),
                if (owner != null && labels.containsKey(owner))
                  IconButton(
                    tooltip: l10n.spaceAutomation,
                    icon: const Icon(Icons.schedule),
                    onPressed: () => showTaskEditor(
                      context,
                      api: app.api.call,
                      template: {
                        'name': '${labels[owner]} · ${l10n.spaceAutomation}',
                        'prompt': '${labels[owner]} ',
                      },
                    ),
                  ),
                ChoiceChip(
                  label: Text(l10n.spaceAll),
                  selected: owner == null,
                  onSelected: (_) => select(null),
                ),
                const SizedBox(width: Space.sm),
                ChoiceChip(
                  label: Text(l10n.spacePersonal),
                  selected: owner == domain.Space.personal,
                  onSelected: (v) => select(v ? domain.Space.personal : null),
                ),
                if (labels.length > 1)
                  PopupMenuButton<String>(
                    tooltip: l10n.spaceCourses,
                    onSelected: (key) => select(key),
                    itemBuilder: (_) => [
                      for (final entry in labels.entries)
                        if (entry.key != domain.Space.personal)
                          PopupMenuItem(
                            value: entry.key,
                            child: Text(entry.value),
                          ),
                    ],
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      child: Chip(
                        avatar: const Icon(Icons.school_outlined),
                        label: Text(
                          owner != null && owner != domain.Space.personal
                              ? labels[owner] ?? l10n.spaceCourses
                              : l10n.spaceCourses,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (owner == null &&
            hasPersonal &&
            app.courses.isNotEmpty &&
            query.isEmpty)
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(l10n.spacePersonal),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => select(domain.Space.personal),
          ),
        Expanded(
          child:
              owner != null ||
                  (app.courses.isEmpty && hasPersonal && query.isEmpty)
              ? CanvasFolderBrowser(
                  api: app.api,
                  canvas: owner ?? domain.Space.personal,
                  libraryRoot: app.health['library'] as String?,
                  initialQuery: query,
                  externalSearch: true,
                )
              : query.isNotEmpty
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
                              onTap: () => _openCourse(matches[i]),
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
              : CourseCollection(
                  onOpen: _openCourse,
                  visibleIds: ids,
                  onImport: _import,
                ),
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
