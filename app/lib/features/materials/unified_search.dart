import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/models.dart';
import '../courses/course_page.dart';
import '../../l10n/l10n.dart';
import '../../widgets/coursive_markdown.dart';
import '../../widgets/states.dart';
import '../library/markdown_material.dart';
import '../library/notebooks.dart';
import '../study_canvas/canvas_page.dart';

Future<void> openCardLocation(
  BuildContext context,
  Api api,
  String canvas,
  String card,
) async {
  try {
    final summary = await api.patchCanvas(canvas, {
      'last_opened_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
    });
    if (context.mounted) {
      await openCanvasSummary(context, summary, focusCard: card);
    }
  } catch (e) {
    if (context.mounted) showSnack(context, '$e');
  }
}

class UnifiedResults extends StatefulWidget {
  const UnifiedResults({
    super.key,
    required this.api,
    required this.query,
    this.canvas,
    this.pack,
    this.onFork,
    this.onLocate,
    this.courses = const [],
  });
  final Api api;
  final String query;
  final List<Course> courses;
  final String? canvas, pack;
  final Future<void> Function(Map hit)? onFork;
  final void Function(String card)? onLocate;
  @override
  State<UnifiedResults> createState() => _UnifiedResultsState();
}

class _UnifiedResultsState extends State<UnifiedResults> {
  List<Map> hits = [];
  Object? error;
  bool loading = false;
  int version = 0;
  Timer? debounce;
  @override
  void initState() {
    super.initState();
    schedule();
  }

  @override
  void didUpdateWidget(UnifiedResults old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query ||
        old.canvas != widget.canvas ||
        old.pack != widget.pack) {
      schedule();
    }
  }

  void schedule() {
    final token = ++version;
    debounce?.cancel();
    hits = [];
    error = null;
    loading = widget.query.trim().isNotEmpty;
    if (!loading) return;
    debounce = Timer(const Duration(milliseconds: 180), () async {
      try {
        final rows = (await widget.api.unifiedSearch(
          widget.query,
          canvasId: widget.canvas,
          packId: widget.pack,
        ) as List).cast<Map>();
        if (mounted && token == version) {
          setState(() {
            hits = rows;
            loading = false;
          });
        }
      } catch (e) {
        if (mounted && token == version) {
          setState(() {
            error = e;
            loading = false;
          });
        }
      }
    });
  }

  @override
  void dispose() {
    debounce?.cancel();
    super.dispose();
  }

  void open(Map h) {
    switch (h['kind']) {
      case 'card':
        if (h['canvas_id'] == widget.canvas && widget.onLocate != null) {
          widget.onLocate!(h['card_id']);
        } else {
          openCardLocation(context, widget.api, h['canvas_id'], h['card_id']);
        }
      case 'note':
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => MarkdownMaterialPage.note(h['note_id'])),
        );
      case 'transcript':
        seekOrOpen(
          context,
          h['lecture_id'],
          (h['start_ms'] as int? ?? 0) ~/ 1000,
        );
      case 'courseware':
        openLibraryFile(context, h['path']);
    }
  }

  Widget row(Map h) => ListTile(
    leading: Icon(
      h['kind'] == 'card' ? Icons.gesture : Icons.description_outlined,
    ),
    title: Text(
      h['title'] as String,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    subtitle: Text(
      '${h['kind'] == 'card' ? l10n.cardMemory : l10n.canvasOriginalMaterial} · ${h['snippet'] ?? ''}',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    trailing:
        widget.onFork != null &&
            h['kind'] == 'card' &&
            h['canvas_id'] != widget.canvas
        ? IconButton(
            tooltip: l10n.canvasFork,
            icon: const Icon(Icons.call_split),
            onPressed: () => widget.onFork!(h),
          )
        : null,
    onTap: () => open(h),
  );
  @override
  Widget build(BuildContext context) {
    final scoped = widget.canvas != null || widget.pack != null;
    return ListView(
      children: [
        for (final course in widget.courses)
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(course.title),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => CoursePage(courseId: course.id),
              ),
            ),
          ),
        if (loading) const Center(child: CircularProgressIndicator()),
        if (error != null)
          TextButton(
            onPressed: () => setState(schedule),
            child: Text(l10n.commonRetry),
          ),
        if (!loading && error == null && hits.isEmpty && widget.courses.isEmpty)
          Center(child: Text(l10n.canvasNoMatches)),
        for (final h in hits)
          if (!scoped || h['tier'] != 4) row(h),
        if (scoped && hits.any((h) => h['tier'] == 4))
          ExpansionTile(
            title: Text(l10n.canvasOtherMatches),
            children: [
              for (final h in hits)
                if (h['tier'] == 4) row(h),
            ],
          ),
      ],
    );
  }
}
