import 'dart:async';

import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';

import '../../core/api.dart';
import '../study_canvas/lecture_canvas_page.dart';

import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../l10n/l10n.dart';
import '../../theme/prefs.dart';
import '../../widgets/states.dart';
import '../study_canvas/study_canvas.dart';
import '../study_canvas/study_page_tabs.dart';
import '../study_canvas/study_canvas_surface.dart';
import 'note_reader.dart';

// Independent documents share the editor and identity across both entry points.
// Design: docs/decisions/0038-independent-canvas-documents.md.
Future<void> createDocument(BuildContext context, String courseId) =>
    startCanvas(context, packIds: [if (courseId.isNotEmpty) courseId]);

Future<void> startCanvas(
  BuildContext context, {
  String? title,
  List<String> packIds = const [],
  List<XFile> files = const [],
  String intent = '',
  List<String> initialPaths = const [],
}) async {
  final api = context.read<AppState>().api;
  try {
    final created = await api.createCanvas(
      title: title,
      packIds: packIds,
      initialFiles: initialPaths,
    ) as Map;
    if (!context.mounted) return;
    await openNotebook(
      context,
      created['id'] as String,
      created['title'] as String,
      packIds: packIds,
      files: files,
      intent: intent,
      discardIfEmpty: title == null,
    );
  } catch (e) {
    if (context.mounted) showSnack(context, '$e');
  }
}

void touchCanvasOpened(BuildContext context, String canonicalId) {
  _recordOpened(context.read<AppState>().api, canonicalId);
}

void _recordOpened(Api api, String canonicalId) {
  unawaited(
    api
        .patchCanvas(canonicalId, {
          'last_opened_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        })
        .catchError((_) {}),
  );
}

Future<void> openCanvasSummary(
  BuildContext context,
  Map canvas, {
  String? focusCard,
}) async {
  final id = canvas['id'] as String;
  touchCanvasOpened(context, id);
  if (id.startsWith('lec:')) {
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) =>
            LectureCanvasPage(lectureId: id.substring(4), focusCard: focusCard),
      ),
    );
    return;
  }
  await openNotebook(
    context,
    id,
    canvas['title'] as String,
    packIds: List<String>.from(canvas['pack_ids'] ?? []),
    focusCard: focusCard,
  );
}

Future<void> openNotebook(
  BuildContext context,
  String id,
  String title, {
  List<String> packIds = const [],
  List<XFile> files = const [],
  String intent = '',
  bool discardIfEmpty = false,
  String? focusCard,
}) async {
  final api = context.read<AppState>().api;
  final canonicalId = id.startsWith('nb:') ? id : 'nb:$id';
  final checkEmpty = await Navigator.of(context, rootNavigator: true)
      .push<bool>(
        MaterialPageRoute(
          builder: (_) => _NotebookPage(
            id: canonicalId.substring(3),
            title: title,
            packIds: packIds,
            files: files,
            intent: intent,
            discardIfEmpty: discardIfEmpty,
            focusCard: focusCard,
          ),
        ),
      );
  if (checkEmpty != true) return;
  try {
    await api.deleteCanvas(canonicalId, onlyEmpty: true);
  } on ApiError catch (e) {
    if (e.status == 409) {
      _recordOpened(api, canonicalId);
    } else if (e.status != 404 && context.mounted) {
      showSnack(context, l10n.canvasCleanupFailed(e.toString()));
    }
  } catch (e) {
    if (context.mounted) {
      showSnack(context, l10n.canvasCleanupFailed(e.toString()));
    }
  }
}

Future<void> chooseCanvasForMaterial(
  BuildContext context,
  String pack,
  String rel,
  String name, {
  String? lecture,
}) async {
  final api = context.read<AppState>().api;
  try {
    final items = (await api.listCanvases() as List).cast<Map>();
    if (!context.mounted) return;
    final id = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: const Icon(Icons.add),
              title: Text(l10n.canvasStartNew),
              onTap: () => Navigator.pop(sheet, ''),
            ),
            for (final c in items)
              ListTile(
                leading: const Icon(Icons.gesture),
                title: Text(c['title']),
                onTap: () => Navigator.pop(sheet, c['id']),
              ),
          ],
        ),
      ),
    );
    if (!context.mounted || id == null) return;
    if (id.isEmpty) {
      if (lecture == null) {
        await startCanvas(
          context,
          title: name,
          packIds: [pack],
          initialPaths: [rel],
        );
      } else {
        final canvas = await api.createCanvas(lectureId: lecture);
        if (context.mounted) await openCanvasSummary(context, canvas);
      }
    } else {
      final canvas = lecture == null
          ? await api.attachCanvasMaterial(id, pack, rel)
          : await api.attachCanvasLecture(id, pack, lecture);
      if (context.mounted) await openCanvasSummary(context, canvas);
    }
  } catch (e) {
    if (context.mounted) showSnack(context, '$e');
  }
}

class _NotebookPage extends StatefulWidget {
  const _NotebookPage({
    required this.id,
    required this.title,
    required this.files,
    required this.packIds,
    required this.intent,
    required this.discardIfEmpty,
    this.focusCard,
  });
  final String id, title, intent;
  final List<String> packIds;
  final List<XFile> files;
  final bool discardIfEmpty;
  final String? focusCard;
  @override
  State<_NotebookPage> createState() => _NotebookPageState();
}

class _NotebookPageState extends State<_NotebookPage> {
  final _pages = CanvasPageSession();
  GlobalKey<StudyCanvasState> get canvas => _pages.editor;
  String get activeId => _pages.active?['id'] as String? ?? 'nb:${widget.id}';
  Future<void> _select(Map tab) async {
    if (tab['id'] == activeId) return;
    final id = tab['id'] as String;
    if (id.startsWith('lec:')) {
      if (await canvas.currentState?.prepareToLeave() == CanvasExit.stay ||
          !mounted) {
        return;
      }
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => LectureCanvasPage(lectureId: id.substring(4)),
        ),
      );
    } else {
      await _pages.select(tab, attached: () => mounted, update: setState);
    }
  }

  bool leaving = false;
  Future<void> close() async {
    if (leaving) return;
    leaving = true;
    final editor = canvas.currentState;
    if (editor?.document == null) {
      Navigator.pop(context);
      return;
    }
    final choice = await editor!.prepareToLeave();
    if (!mounted) return;
    if (choice == CanvasExit.stay) {
      leaving = false;
      return;
    }
    final checkEmpty =
        widget.discardIfEmpty && !_pages.switched && choice == CanvasExit.saved;
    if (!checkEmpty) touchCanvasOpened(context, activeId);
    Navigator.pop(context, checkEmpty);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) close();
    },
    child: Scaffold(
      body: StudyCanvasSurface(
        prefs: context.watch<UiPrefs>(),
        child: StudyCanvas(
          pdfLibraryRoot: context.read<AppState>().daemon.libraryRoot,
          key: canvas,
          focusCard: _pages.switched ? null : widget.focusCard,
          onSelectTab: _select,
          host: CanvasHostAdapter.notebook(
            context.read<AppState>().api,
            activeId.substring(3),
          ),
          title: _pages.active?['title'] as String? ?? widget.title,
          initialFiles: _pages.switched ? const [] : widget.files,
          packIds: widget.packIds,
          initialIntent: _pages.switched ? '' : widget.intent,
          onBack: close,
        ),
      ),
    ),
  );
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
      if (e['type'] == 'canvas_changed' ||
          e['type'] == 'notes_changed' ||
          e['type'] == 'sync_done') {
        setState(() => documents = load());
      }
    });
  }

  Future<List<Map>> load() async {
    final api = context.read<AppState>().api;
    final q = {'course_id': widget.courseId};
    final lists = await Future.wait([
      api.get('/api/notes', q),
      api.listCanvases(packId: widget.courseId),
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
          IconButton(
            tooltip: l10n.documentMarkdown,
            icon: const Icon(Icons.edit_note),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => NotePage(courseId: widget.courseId),
              ),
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
          if (snap.hasError) {
            return TextButton(
              onPressed: () => setState(() => documents = load()),
              child: Text(l10n.commonRetry),
            );
          }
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
                      ? openCanvasSummary(context, n)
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
