import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../../core/activity_tracker.dart';
import '../../core/api.dart';
import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../widgets/coursive_markdown.dart';
import '../../widgets/md_reader.dart';
import '../../widgets/report_screen.dart';
import '../../widgets/states.dart';
import '../plugins/plugin_views.dart';
import '../study_canvas/canvas_page.dart';

Future<(CoursewareFile, String)> loadParsedCourseware(
  Api api,
  String lectureId,
  String file,
) async {
  final list = jsonList(
    await api.get('/api/lectures/${Uri.encodeComponent(lectureId)}/courseware'),
  ).map((entry) => CoursewareFile((entry as Map).cast<String, dynamic>()));
  final match = list
      .where((entry) => entry.path == file || entry.name == file)
      .firstOrNull;
  if (match == null) throw Exception(l10n.coursewareGone);
  return _readParsed(api, match);
}

Future<(CoursewareFile, String)> _readParsed(
  Api api,
  CoursewareFile file,
) async {
  if (!file.parsed) throw Exception(l10n.coursewareNotParsed);
  final response = await http.get(Uri.parse(api.fileUrl(file.mdPath)));
  if (response.statusCode != 200) {
    throw Exception(l10n.coursewareReadFailed(response.statusCode));
  }
  return (file, utf8.decode(response.bodyBytes));
}

Future<void> openCoursewareReader(
  BuildContext context,
  CoursewareFile file, {
  required String lectureId,
  String query = '',
  Api? preparedBy,
}) => Navigator.of(context, rootNavigator: true).push(
  MaterialPageRoute(
    builder: (_) => MarkdownMaterialPage._(
      lectureId: lectureId,
      query: query,
      sourcePath: file.path,
      preparedFile: preparedBy == null ? null : file,
      api: preparedBy,
    ),
  ),
);

void openRef(
  BuildContext context,
  CoursiveRef ref, {
  String lectureId = '',
  void Function(TimeRef)? onSeek,
}) {
  switch (ref) {
    case LectureRef():
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(
          builder: (_) =>
              CanvasPage(focusRecording: true, id: 'lec:${ref.lectureId}'),
        ),
      );
    case FileRef():
      openLibraryFile(context, ref.path);
    case TimeRef():
      if (onSeek != null) {
        onSeek(ref);
      } else {
        seekOrOpen(
          context,
          ref.lectureId.isEmpty ? lectureId : ref.lectureId,
          ref.seconds,
        );
      }
    case SlideRef():
      final api = context.read<AppState>().api;
      showImageViewer(
        context,
        slideImageUrl(api.baseUrl, api.token, ref.lectureId, ref.idx),
      );
    case CoursewareRef():
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(
          builder: (_) => MarkdownMaterialPage._(
            lectureId: ref.lectureId,
            query: ref.query,
            sourcePath: ref.file,
          ),
        ),
      );
  }
}

typedef _MaterialText = ({
  String title,
  String path,
  String lecture,
  MdDoc doc,
  Note? note,
});

/// One reader for Markdown from a course note or a parsed document. Source
/// links resolve against the owning lecture and images against the source file.
class MarkdownMaterialPage extends StatefulWidget {
  const MarkdownMaterialPage.note(String id, {Key? key})
    : this._(key: key, noteId: id);

  const MarkdownMaterialPage._({
    super.key,
    this.noteId,
    this.lectureId = '',
    this.query = '',
    this.sourcePath = '',
    this.preparedFile,
    this.api,
  });

  final String? noteId;
  final String lectureId, query, sourcePath;
  final CoursewareFile? preparedFile;
  final Api? api;
  @override
  State<MarkdownMaterialPage> createState() => _MarkdownMaterialPageState();
}

class _MarkdownMaterialPageState extends State<MarkdownMaterialPage> {
  final _reader = MdReaderController();
  late Future<_MaterialText> _text = _load();
  bool _search = false;

  Future<_MaterialText> _load() async {
    final api = widget.api ?? context.read<AppState>().api;
    final id = widget.noteId;
    if (id != null) {
      final raw = await api.get('/api/notes/${Uri.encodeComponent(id)}') as Map;
      final note = Note(raw.cast<String, dynamic>());
      return (
        title: note.title,
        path: note.path,
        lecture: note.lectureId,
        doc: MdDoc(note.body),
        note: note,
      );
    }
    final prepared = widget.preparedFile;
    final (file, body) = prepared == null
        ? await loadParsedCourseware(api, widget.lectureId, widget.sourcePath)
        : await _readParsed(api, prepared);
    return (
      title: file.name,
      path: file.mdPath,
      lecture: widget.lectureId,
      doc: MdDoc(body),
      note: null,
    );
  }

  @override
  void dispose() {
    _reader.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_MaterialText>(
    future: _text,
    builder: (context, snapshot) {
      final material = snapshot.data;
      final note = material?.note;
      return ReportScreen(
        value: {
          'screen': widget.noteId == null
              ? l10n.assetCourseware
              : l10n.commonNotes,
          if (note != null) 'note_id': note.id,
          if (note != null) 'note_title': note.title,
          if (material != null && material.lecture.isNotEmpty)
            'lecture_id': material.lecture,
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(
              material?.title ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              if (material != null) ...[
                IconButton(
                  tooltip: l10n.commonFind,
                  icon: const Icon(Icons.search),
                  onPressed: () => setState(() => _search = !_search),
                ),
                if (material.doc.headings.isNotEmpty)
                  IconButton(
                    tooltip: l10n.commonContents,
                    icon: const Icon(Icons.toc),
                    onPressed: () => showModalBottomSheet(
                      context: context,
                      builder: (sheet) => ReaderToc(
                        doc: material.doc,
                        controller: _reader,
                        onPicked: () => Navigator.pop(sheet),
                      ),
                    ),
                  ),
              ],
              if (note != null) ...[
                IconButton(
                  tooltip: l10n.commonEdit,
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () async {
                    final api = context.read<AppState>().api;
                    final saved = await showDialog<bool>(
                      context: context,
                      barrierDismissible: false,
                      builder: (_) => _EditMarkdown(note: note, api: api),
                    );
                    if (saved == true && mounted) {
                      setState(() {
                        _text = _load();
                      });
                    }
                  },
                ),
                PluginMenuButton(
                  surface: 'note.toolbar',
                  noteViews: true,
                  exportScope: 'note',
                  context_: {
                    'note_id': note.id,
                    if (note.lectureId.isNotEmpty) 'lecture_id': note.lectureId,
                    if (note.courseId.isNotEmpty) 'course_id': note.courseId,
                  },
                ),
              ],
            ],
          ),
          body: snapshot.hasError
              ? Center(
                  child: TextButton(
                    onPressed: () => setState(() {
                      _text = _load();
                    }),
                    child: Text(l10n.catalogLoadFailed('${snapshot.error}')),
                  ),
                )
              : material == null
              ? const CenteredLoader()
              : ActivityRegion(
                  kind: 'read',
                  lectureId: material.lecture,
                  child: Column(
                    children: [
                      if (_search)
                        ReaderSearchBar(
                          doc: material.doc,
                          controller: _reader,
                          onClose: () => setState(() => _search = false),
                        ),
                      Expanded(
                        child: MarkdownReader(
                          doc: material.doc,
                          controller: _reader,
                          lectureId: material.lecture,
                          baseDir: p.posix.dirname(material.path),
                          initialQuery: widget.query,
                          onRef: (ref) => openRef(
                            context,
                            ref,
                            lectureId: material.lecture,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      );
    },
  );
}

/// The original body is the compare-and-swap base even if another device
/// edits the note while this dialog is open. A failed save keeps the draft.
class _EditMarkdown extends StatefulWidget {
  const _EditMarkdown({required this.note, required this.api});
  final Note note;
  final Api api;
  @override
  State<_EditMarkdown> createState() => _EditMarkdownState();
}

class _EditMarkdownState extends State<_EditMarkdown> {
  late String _title = widget.note.title, _body = widget.note.body;
  bool _saving = false;
  Object? _error;

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final note = widget.note;
    try {
      await widget.api.put('/api/notes', {
        'id': note.id,
        'base_body': note.body,
        'course_id': note.courseId,
        'lecture_id': note.lectureId,
        'title': _title.trim().isEmpty ? l10n.noteUntitled : _title.trim(),
        'body': _body,
        'source': note.source.isEmpty ? 'user' : note.source,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(l10n.commonEdit),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: widget.note.title,
                enabled: !_saving,
                decoration: InputDecoration(labelText: l10n.commonTitle),
                onChanged: (value) => _title = value,
              ),
              TextFormField(
                initialValue: widget.note.body,
                enabled: !_saving,
                minLines: 5,
                maxLines: 14,
                decoration: InputDecoration(hintText: l10n.noteEditorHint('')),
                onChanged: (value) => _body = value,
              ),
              if (_error != null) Text(l10n.commonSaveFailed('$_error')),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(l10n.commonSave),
        ),
      ],
    ),
  );
}
