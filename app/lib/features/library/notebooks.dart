import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../l10n/l10n.dart';
import '../../widgets/states.dart';
import '../study_canvas/canvas_page.dart';
import 'note_reader.dart';

// Independent documents share the editor and identity across both entry points.
// Design: docs/decisions/0038-independent-canvas-documents.md.
Future<void> createDocument(BuildContext context, String courseId) async {
  final canvas = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.edit_note),
            title: Text(l10n.documentMarkdown),
            onTap: () => Navigator.pop(sheet, false),
          ),
          ListTile(
            leading: const Icon(Icons.gesture),
            title: Text(l10n.documentCanvas),
            onTap: () => Navigator.pop(sheet, true),
          ),
        ],
      ),
    ),
  );
  if (canvas == null || !context.mounted) return;
  if (!canvas) {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => NotePage(courseId: courseId)),
    );
    return;
  }
  await createBlankCanvas(context, courseId);
}

/// Creates a notebook and opens it. Without a title the notebook is
/// untitled and removed again if it is left empty.
Future<void> startCanvas(
  BuildContext context, {
  String? title,
  List<String> packIds = const [],
  List<XFile> files = const [],
}) async {
  try {
    final created = await context.read<AppState>().api.createCanvas(
      title: title,
      packIds: packIds,
    ) as Map;
    if (!context.mounted) return;
    await openCanvas(
      context,
      created['id'] as String,
      created['title'] as String,
      files: files,
      discardIfEmpty: title == null && files.isEmpty,
    );
  } catch (e) {
    if (context.mounted) showSnack(context, '$e');
  }
}

class CourseDocuments extends StatefulWidget {
  const CourseDocuments({super.key, required this.courseId});
  final String courseId;
  @override
  State<CourseDocuments> createState() => _CourseDocumentsState();
}

class _CourseDocumentsState extends State<CourseDocuments> {
  late Future<List<Map>> documents;
  StreamSubscription? events;
  @override
  void initState() {
    super.initState();
    documents = load();
    events = context.read<AppState>().events.listen((e) {
      if (e['type'] == 'notes_changed' || e['type'] == 'sync_done')
        setState(() => documents = load());
    });
  }

  Future<List<Map>> load() async {
    final api = context.read<AppState>().api;
    final q = {'course_id': widget.courseId};
    final lists = await Future.wait([
      api.get('/api/notes', q),
      api.get('/api/notebooks', q),
    ]);
    return [
      for (final n in lists[0] as List? ?? [])
        if ((n['lecture_id'] ?? '') == '') {...n as Map, 'canvas': false},
      for (final n in lists[1] as List? ?? []) {...n as Map, 'canvas': true},
    ];
  }

  @override
  void dispose() {
    events?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              l10n.courseDocuments,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          TextButton.icon(
            icon: const Icon(Icons.add),
            label: Text(l10n.documentCreate),
            onPressed: () => createDocument(context, widget.courseId),
          ),
        ],
      ),
      FutureBuilder<List<Map>>(
        future: documents,
        builder: (_, snap) {
          if (snap.hasError)
            return TextButton(
              onPressed: () => setState(() => documents = load()),
              child: Text(l10n.commonRetry),
            );
          return Column(
            children: [
              for (final n in snap.data ?? <Map>[])
                ListTile(
                  dense: true,
                  leading: Icon(
                    n['canvas'] == true ? Icons.gesture : Icons.edit_note,
                  ),
                  title: Text(n['title'] as String),
                  onTap: () => n['canvas'] == true
                      ? openCanvas(context, n['id'], n['title'])
                      : Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => NotePage(noteId: n['id']),
                          ),
                        ),
                ),
            ],
          );
        },
      ),
    ],
  );
}
