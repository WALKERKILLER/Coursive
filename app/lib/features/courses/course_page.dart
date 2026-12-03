import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api.dart';
import '../../core/app_state.dart';
import '../../core/format.dart';
import '../../core/models.dart';
import '../../core/ui_slots.dart';
import '../../theme/prefs.dart';
import '../../theme/tokens.dart';
import '../../widgets/course_visuals.dart';
import '../../widgets/report_screen.dart';
import '../../widgets/states.dart';
import '../assistant/assistant_panel.dart';
import '../study_canvas/canvas_page.dart';
import '../lms/lms_course.dart';
import '../library/notebooks.dart';
import '../plugins/plugin_views.dart';
import 'download_sheet.dart';
import 'local_course_dialog.dart';
import '../../l10n/l10n.dart';

class CoursePage extends StatefulWidget {
  const CoursePage({super.key, required this.courseId});
  final String courseId;
  @override
  State<CoursePage> createState() => _CoursePageState();
}

class _CoursePageState extends State<CoursePage> {
  Course? _course;
  List<Lecture> _lectures = [];
  Object? _error;
  bool _loading = true;
  bool _syncing = false;
  bool _openingHome = false;
  bool _localNewestFirst = false;
  final Set<String> _sel = {};
  StreamSubscription? _sub;

  bool get _selecting => _sel.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _course = context.read<AppState>().course(widget.courseId);
    _load();
    _sub = context.read<AppState>().events.listen((e) {
      final d = e['data'];
      if (e['type'] == 'lecture_changed' &&
          d is Map &&
          d['course_id'] == widget.courseId) {
        _load(quiet: true);
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load({bool sync = false, bool quiet = false}) async {
    if (sync) setState(() => _syncing = true);
    try {
      final r = await context.read<AppState>().api.get(
        '/api/courses/${widget.courseId}/lectures',
        sync ? {'sync': '1'} : null,
      ) as Map;
      if (!mounted) return;
      setState(() {
        _course = Course((r['course'] as Map).cast<String, dynamic>());
        _lectures = jsonList(r['lectures'])
            .map((e) => Lecture((e as Map).cast<String, dynamic>()))
            .toList();
        final available = _lectures
            .where((lecture) => lecture.hasPlayback)
            .map((lecture) => lecture.id)
            .toSet();
        _sel.retainAll(available);
        _error = null;
      });
    } catch (e) {
      if (mounted && !quiet) setState(() => _error = e);
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _syncing = false;
        });
      }
    }
  }

  Future<void> _openHome() async {
    if (_openingHome) return;
    setState(() => _openingHome = true);
    try {
      final home = await context.read<AppState>().api.courseCanvasHome(widget.courseId);
      if (mounted) await openCanvasSummary(context, home);
    } catch (error) {
      if (mounted) showSnack(context, '$error');
    } finally {
      if (mounted) setState(() => _openingHome = false);
    }
  }

  void _open(Lecture l) => Navigator.of(context, rootNavigator: true)
      .push(
        MaterialPageRoute(
          builder: (_) =>
              CanvasPage(focusRecording: l.hasPlayback, id: 'lec:${l.id}'),
        ),
      )
      .then((_) => _load(quiet: true));

  void _toggleLecture(String id) => setState(() {
    if (!_sel.remove(id)) _sel.add(id);
  });

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final course = app.course(widget.courseId) ?? _course;
    final prefs = context.watch<UiPrefs>();
    final newestFirst = course?.isLocal == true
        ? _localNewestFirst
        : prefs.lecturesNewestFirst;
    final ordered = [..._lectures]
      ..sort(
        (a, b) => a.beginAt == b.beginAt
            ? a.id.compareTo(b.id)
            : a.beginAt.compareTo(b.beginAt),
      );
    final ordinals = {
      for (final (index, lecture) in ordered.indexed) lecture.id: index + 1,
    };
    final playable = ordered.where((lecture) => lecture.hasPlayback).toList();
    final selection = playable
        .where((lecture) => _sel.contains(lecture.id))
        .toList();
    final allSelected =
        playable.isNotEmpty && selection.length == playable.length;
    final last = playable.lastIndexWhere((lecture) => lecture.positionMs > 0);
    final resumeIndex = last < 0
        ? 0
        : playable[last].durationS > 0 &&
              playable[last].positionMs >= playable[last].durationS * 900
        ? last + 1
        : last;
    final resume = resumeIndex < playable.length ? playable[resumeIndex] : null;
    final rows = <Object>[];
    String? month;
    for (final lecture in newestFirst ? ordered.reversed : ordered) {
      final date = lecture.begin;
      final group = course?.isLocal == true
          ? l10n.localCourse
          : date == null
          ? l10n.courseUnscheduled
          : l10n.dateYearMonth(date.year, date.month);
      if (group != month) rows.add(group);
      month = group;
      rows.add(lecture);
    }

    return ReportScreen(
      value: {
        'screen': l10n.screenCourse,
        'course_id': widget.courseId,
        if (course != null) 'course': course.title,
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _selecting
                ? l10n.courseSelectedCount(selection.length)
                : course?.title ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          leading: _selecting
              ? CloseButton(onPressed: () => setState(_sel.clear))
              : null,
          actions: _selecting
              ? [
                  TextButton(
                    onPressed: () => setState(() {
                      _sel.clear();
                      if (!allSelected) {
                        _sel.addAll(playable.map((lecture) => lecture.id));
                      }
                    }),
                    child: Text(
                      allSelected
                          ? l10n.commonDeselectAll
                          : l10n.commonSelectAll,
                    ),
                  ),
                ]
              : [
                  if (course?.isLocal == true)
                    IconButton(
                      tooltip: l10n.localVideosAdd,
                      icon: const Icon(Icons.video_call_outlined),
                      onPressed: () async {
                        await openLocalCourseDialog(
                          context,
                          app.api,
                          courseId: widget.courseId,
                        );
                        if (!mounted) return;
                        await _load();
                        await app.loadCourses(quiet: true);
                      },
                    ),
                  if (course != null)
                    IconButton(
                      tooltip: l10n.courseAssistant,
                      icon: const Icon(Icons.forum_outlined),
                      onPressed: () => openCourseAssistant(
                        context,
                        widget.courseId,
                        course.title,
                      ),
                    ),
                  IconButton(
                    tooltip: l10n.courseRefreshSchedule,
                    icon: const Icon(Icons.sync_rounded),
                    onPressed: _syncing ? null : () => _load(sync: true),
                  ),
                  if (course != null) ...[
                    PluginMenuButton(
                      surface: 'course.menu',
                      exportScope: 'course',
                      context_: {'course_id': course.id},
                    ),
                    Builder(
                      builder: (button) => IconButton(
                        tooltip: l10n.commonMore,
                        icon: const Icon(Icons.more_vert),
                        onPressed: () {
                          final box = button.findRenderObject() as RenderBox;
                          _showCourseMenu(
                            context,
                            course,
                            box.localToGlobal(
                              box.size.bottomCenter(Offset.zero),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ],
        ),
        body: ContentWidth(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(
              Space.md,
              Space.sm,
              Space.md,
              104,
            ),
            itemCount: rows.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                final text = Theme.of(context).textTheme;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (course != null) ...[
                      if (course.alias.isNotEmpty)
                        Text(course.rawTitle, style: text.bodySmall),
                      Text(
                        [
                          if (course.teachers.isNotEmpty)
                            course.teachers.join(l10n.listSeparator)
                          else if (course.teacher.isNotEmpty)
                            course.teacher,
                          if (course.college.isNotEmpty) course.college,
                          course.termLabel,
                        ].join(' · '),
                      ),
                      Text(
                        [
                          l10n.courseStatLectures(ordered.length),
                          l10n.courseStatLocal(
                            ordered
                                .where((lecture) => lecture.assets.isNotEmpty)
                                .length,
                          ),
                          l10n.courseProgress((course.progress * 100).round()),
                        ].join(' · '),
                        style: text.bodySmall,
                      ),
                      if (resume != null)
                        TextButton.icon(
                          icon: const Icon(Icons.play_arrow),
                          onPressed: () => _open(resume),
                          label: Text(
                            '${resume.positionMs == 0 ? l10n.courseStart : l10n.courseContinue} · ${resume.shortTitle}',
                          ),
                        ),
                      Wrap(
                        spacing: Space.sm,
                        children: [
                          TextButton.icon(
                            onPressed: _openingHome ? null : _openHome,
                            icon: const Icon(Icons.dashboard_outlined),
                            label: Text(l10n.folderOpenCanvas),
                          ),
                          TextButton.icon(
                            onPressed: () => createDocument(context, course.id),
                            icon: const Icon(Icons.add),
                            label: Text(l10n.documentCreate),
                          ),
                        ],
                      ),
                    ],
                    LmsCourseSection(courseId: widget.courseId),
                    UiSlotOutlet(
                      target: 'course.detail.sections',
                      context_: {'course_id': widget.courseId},
                    ),
                    if (_loading || _syncing) const LinearProgressIndicator(),
                    if (_error != null)
                      ErrorState(
                        error: _error!,
                        onRetry: () => _load(sync: true),
                      ),
                    Wrap(
                      spacing: Space.md,
                      children: [
                        TextButton.icon(
                          icon: const Icon(Icons.sort),
                          label: Text(
                            newestFirst
                                ? l10n.courseNewestFirst
                                : l10n.courseOldestFirst,
                          ),
                          onPressed: () {
                            if (course?.isLocal == true) {
                              setState(() => _localNewestFirst = !newestFirst);
                            } else {
                              prefs.update(
                                (prefs) =>
                                    prefs.lecturesNewestFirst = !newestFirst,
                              );
                            }
                          },
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.checklist),
                          label: Text(l10n.courseBatchDownload),
                          onPressed: playable.isEmpty
                              ? null
                              : () {
                                  final missing = playable.where(
                                    (lecture) => lecture.assets.isEmpty,
                                  );
                                  setState(
                                    () => _sel.addAll(
                                      (missing.isEmpty ? playable : missing)
                                          .map((lecture) => lecture.id),
                                    ),
                                  );
                                },
                        ),
                      ],
                    ),
                  ],
                );
              }
              final row = rows[index - 1];
              if (row is String) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: Space.sm),
                  child: Text(
                    row,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                );
              }
              final lecture = row as Lecture;
              final jobs = ['video', 'slides', 'courseware', 'transcript']
                  .map((kind) => app.jobFor(lecture.id, kind))
                  .whereType<Job>()
                  .where((job) => job.active);
              final date = lecture.begin;
              return ListTile(
                key: ValueKey(lecture.id),
                leading: _selecting
                    ? Checkbox(
                        value: _sel.contains(lecture.id),
                        onChanged: lecture.hasPlayback
                            ? (_) => _toggleLecture(lecture.id)
                            : null,
                      )
                    : const Icon(Icons.ondemand_video_outlined),
                title: Text(lecture.shortTitle),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      [
                        l10n.lectureOrdinal(ordinals[lecture.id]!),
                        if (date != null) fmtLectureDate(date),
                        if (lecture.durationS > 0)
                          fmtDuration(lecture.durationS),
                        if (lecture.room.isNotEmpty) lecture.room,
                        if (!lecture.hasPlayback)
                          lecture.upcoming
                              ? l10n.lectureNotStarted
                              : l10n.lectureNoReplay,
                      ].join(' · '),
                    ),
                    if (lecture.assets.isNotEmpty || lecture.segments > 0)
                      AssetBadges(
                        assets: lecture.assets,
                        segments: lecture.segments,
                      ),
                    if (lecture.positionMs > 0 && lecture.durationS > 0)
                      LinearProgressIndicator(
                        value: (lecture.positionMs / (lecture.durationS * 1000))
                            .clamp(0, 1),
                      ),
                    for (final job in jobs) JobProgressLine(job: job),
                  ],
                ),
                onTap: _selecting
                    ? (lecture.hasPlayback
                          ? () => _toggleLecture(lecture.id)
                          : null)
                    : () => _open(lecture),
                onLongPress: lecture.hasPlayback
                    ? () => _toggleLecture(lecture.id)
                    : null,
                trailing: _selecting
                    ? null
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: l10n.canvasOpenMaterial,
                            icon: const Icon(Icons.gesture),
                            onPressed: () => chooseCanvasForMaterial(
                              context,
                              lecture.courseId,
                              '',
                              lecture.shortTitle,
                              lecture: lecture.id,
                            ),
                          ),
                          if (lecture.hasPlayback)
                            IconButton(
                              tooltip: l10n.commonDownload,
                              icon: const Icon(Icons.download_outlined),
                              onPressed: () => showDownloadSheet(context, [
                                lecture.id,
                              ], title: lecture.shortTitle),
                            ),
                        ],
                      ),
              );
            },
          ),
        ),
        floatingActionButton: !_selecting
            ? null
            : FloatingActionButton.extended(
                heroTag: null,
                icon: const Icon(Icons.download),
                label: Text(l10n.courseDownloadSelected(selection.length)),
                onPressed: selection.isEmpty
                    ? null
                    : () async {
                        await showDownloadSheet(
                          context,
                          selection.map((lecture) => lecture.id).toList(),
                        );
                        if (mounted) setState(_sel.clear);
                      },
              ),
      ),
    );
  }
}

Future<void> _showCourseMenu(BuildContext context, Course c, Offset pos) async {
  final app = context.read<AppState>();
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final v = await showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(
      pos & const Size(1, 1),
      Offset.zero & overlay.size,
    ),
    items: [
      PopupMenuItem(
        value: 'pin',
        child: ListTile(
          leading: Icon(
            c.pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded,
          ),
          title: Text(c.pinned ? l10n.coursesUnpin : l10n.coursesPin),
        ),
      ),
      PopupMenuItem(
        value: 'rename',
        child: ListTile(
          leading: Icon(Icons.edit_outlined),
          title: Text(l10n.commonRename),
        ),
      ),
      PopupMenuItem(
        value: 'color',
        child: ListTile(
          leading: Icon(Icons.palette_outlined),
          title: Text(l10n.coursesColor),
        ),
      ),
      PopupMenuItem(
        value: 'hide',
        child: ListTile(
          leading: Icon(
            c.hidden
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined,
          ),
          title: Text(c.hidden ? l10n.coursesUnhide : l10n.commonHide),
        ),
      ),
    ],
  );
  if (!context.mounted || v == null) return;
  switch (v) {
    case 'pin':
      await app.patchCourse(c.id, {'pinned': !c.pinned});
    case 'hide':
      await app.patchCourse(c.id, {'hidden': !c.hidden});
    case 'rename':
      final name = await _renameDialog(context, c);
      if (name != null) await app.patchCourse(c.id, {'alias': name});
    case 'color':
      final color = await _colorDialog(context, c);
      if (color != null) await app.patchCourse(c.id, {'color': color});
  }
}

Future<String?> _renameDialog(BuildContext context, Course c) {
  final ctl = TextEditingController(text: c.alias);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.edit_outlined),
      title: Text(l10n.coursesRenameTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.coursesOriginalName(c.rawTitle),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: Space.md),
          TextField(
            controller: ctl,
            autofocus: true,
            decoration: InputDecoration(
              labelText: l10n.coursesDisplayName,
              helperText: l10n.coursesDisplayNameHelper,
            ),
            onSubmitted: (v) => Navigator.pop(context, v.trim()),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, ctl.text.trim()),
          child: Text(l10n.commonSave),
        ),
      ],
    ),
  );
}

Future<String?> _colorDialog(BuildContext context, Course c) {
  String hex(Color col) =>
      '#${(col.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.coursesColor),
      content: Wrap(
        spacing: Space.md,
        runSpacing: Space.md,
        children: [
          _Swatch(
            color: null,
            selected: c.color.isEmpty,
            onTap: () => Navigator.pop(context, ''),
          ),
          for (final (_, col) in kSeedPalette)
            _Swatch(
              color: col,
              selected: c.color.toUpperCase() == hex(col),
              onTap: () => Navigator.pop(context, hex(col)),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.commonCancel),
        ),
      ],
    ),
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.color,
    required this.selected,
    required this.onTap,
  });
  final Color? color;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: AnimatedContainer(
        duration: Motion.short4,
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: color ?? cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(selected ? Corners.md : 22),
          border: Border.all(
            color: selected ? cs.onSurface : Colors.transparent,
            width: 2,
          ),
        ),
        child: color == null
            ? Icon(
                Icons.auto_awesome_outlined,
                size: 18,
                color: cs.onSurfaceVariant,
              )
            : (selected
                  ? const Icon(Icons.check_rounded, color: Colors.white)
                  : null),
      ),
    );
  }
}
