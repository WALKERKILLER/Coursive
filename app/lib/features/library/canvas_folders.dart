import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/models.dart';
import '../../widgets/course_visuals.dart';
import '../../l10n/l10n.dart';
import '../sources/sources_page.dart';
import '../courses/course_page.dart';
import '../courseware/course_files.dart';
import 'canvas_folder_browser.dart';
import 'notebooks.dart';

class CanvasFolders extends StatefulWidget {
  const CanvasFolders({
    super.key,
    required this.api,
    required this.courses,
    required this.libraryRoot,
    this.courseFolders,
  });
  final Widget Function(ValueChanged<Course> open)? courseFolders;
  final Api api;
  final List<Course> courses;
  final String? libraryRoot;
  @override
  State<CanvasFolders> createState() => _CanvasFoldersState();
}

class _CanvasFoldersState extends State<CanvasFolders> {
  List<Map>? _canvases;
  Object? _error;
  Map? _current;
  String? _currentCourse;
  bool _opening = false;
  @override
  void initState() {
    super.initState();
    unawaited(_list());
  }

  Future<void> _list() async {
    try {
      final rows = (await widget.api.listCanvases() as List).cast<Map>();
      if (mounted) {
        setState(() {
          _canvases = rows;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _open(Map item, {bool canvas = false}) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final target = item['course'] == null
          ? item
          : await widget.api.courseCanvasHome(item['course'] as String);
      if (!mounted) return;
      if (canvas) {
        await openCanvasSummary(context, target);
        await _list();
      } else {
        setState(() {
          _current = target;
          _currentCourse = item['course'] as String?;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    if (current != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              BackButton(
                onPressed: () {
                  setState(() => _current = null);
                  _list();
                },
              ),
              Expanded(
                child: Text(
                  current['title'] as String,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (_currentCourse != null)
                IconButton(
                  tooltip: l10n.screenCourse,
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => CoursePage(courseId: _currentCourse!))),
                  icon: const Icon(Icons.school_outlined),
                ),
              TextButton.icon(
                onPressed: () => _open(current, canvas: true),
                icon: const Icon(Icons.dashboard_outlined),
                label: Text(l10n.folderOpenCanvas),
              ),
            ],
          ),
          SizedBox(
            height: MediaQuery.sizeOf(context).height * .58,
            child: CanvasFolderBrowser(
              key: ValueKey(current['id']),
              api: widget.api,
              canvas: current['id'] as String,
              libraryRoot: widget.libraryRoot,
              courseFiles: _currentCourse != null
                  ? CourseFiles(api: widget.api, courseId: _currentCourse!)
                  : null,
            ),
          ),
        ],
      );
    }
    final folders = [
      if (widget.courseFolders == null) for (final c in widget.courses)
        {
          'course': c.id,
          'title': c.title,
          'color': courseScheme(context, c).primary,
        },
      for (final n in _canvases ?? const <Map>[])
        if (n['kind'] == 'notebook' && n['home_course_id'] == null) n,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.folderList,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            TextButton.icon(
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const SourcesPage())),
              icon: const Icon(Icons.sync),
              label: Text(l10n.folderSchoolSync),
            ),
          ],
        ),
        if (_opening || _canvases == null && _error == null)
          const LinearProgressIndicator(),
        if (_error != null)
          TextButton(
            onPressed: _list,
            child: Text(l10n.catalogLoadFailed('$_error')),
          ),
        if (widget.courseFolders case final buildFolders?)
          buildFolders((course) => _open({'course': course.id, 'title': course.title})),
        if (folders.isEmpty && widget.courses.isEmpty && _canvases != null) Text(l10n.folderEmpty),
        for (final item in folders)
          ListTile(
            leading: Icon(
              Icons.folder_outlined,
              color: item['color'] as Color?,
            ),
            title: Text(item['title'] as String),
            onTap: () => _open(item),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (item['course'] is String)
                  IconButton(
                    tooltip: l10n.screenCourse,
                    icon: const Icon(Icons.school_outlined),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            CoursePage(courseId: item['course'] as String),
                      ),
                    ),
                  ),
                IconButton(
                  tooltip: l10n.folderOpenCanvas,
                  onPressed: () => _open(item, canvas: true),
                  icon: const Icon(Icons.dashboard_outlined),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
