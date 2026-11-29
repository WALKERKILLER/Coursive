import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/horizontal_scroller.dart';
import '../../widgets/states.dart';
import '../sources/sources_page.dart';
import 'course_card.dart';
import 'course_page.dart';
import 'course_menu.dart';
import '../../l10n/l10n.dart';

class CoursesPage extends StatefulWidget {
  const CoursesPage({super.key});
  @override
  State<CoursesPage> createState() => _CoursesPageState();
}

class _CoursesPageState extends State<CoursesPage> {
  final _q = TextEditingController();
  String? _term; // null = latest term, '' = all
  bool _showHidden = false;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _create() =>
      startLocalCourse(context, onCreated: (_) => setState(() => _term = 'local'));

  void _openSources() => Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => const SourcesPage()));

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final compact = context.isCompact;
    final pad = compact ? Space.lg : Space.xl;

    final terms = app.courses.map((c) => c.term).toSet().toList()
      ..sort((a, b) => b.compareTo(a));
    final term =
        _term ??
        (terms.where((t) => t != 'local').firstOrNull ??
            (terms.isEmpty ? '' : terms.first));
    final q = _q.text.trim().toLowerCase();
    final list =
        app.courses.where((c) {
          if (term.isNotEmpty && c.term != term) return false;
          if (c.hidden && !_showHidden) return false;
          if (q.isEmpty) return true;
          return c.title.toLowerCase().contains(q) ||
              c.rawTitle.toLowerCase().contains(q) ||
              c.teacher.contains(q) ||
              c.teachers.any((t) => t.contains(q));
        }).toList()..sort((a, b) {
          if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
          return b.lastLearnAt.compareTo(a.lastLearnAt);
        });
    final hiddenCount = app.courses
        .where((c) => c.hidden && (term.isEmpty || c.term == term))
        .length;

    final none = app.courses.isEmpty;

    final body = RefreshIndicator(
      onRefresh: () => app.loadCourses(sync: app.anySignedIn),
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: ContentWidth(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  pad,
                  compact ? Space.xl : Space.xxl,
                  pad,
                  Space.md,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.commonCourses,
                            style: compact
                                ? tt.headlineMedium
                                : tt.displaySmall,
                          ),
                        ),
                        IconButton(
                          tooltip: l10n.sourcesTitle,
                          icon: const Icon(Icons.extension_outlined),
                          onPressed: _openSources,
                        ),
                        if (app.anySignedIn)
                          IconButton(
                            tooltip: l10n.coursesSync,
                            onPressed: app.coursesLoading
                                ? null
                                : () => app.loadCourses(sync: true),
                            icon: app.coursesLoading
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                    ),
                                  )
                                : const Icon(Icons.sync_rounded),
                          ),
                      ],
                    ),
                    if (!none) ...[
                      const SizedBox(height: Space.lg),
                      SearchBar(
                        controller: _q,
                        hintText: l10n.coursesSearchHint,
                        leading: const Icon(Icons.search_rounded),
                        trailing: [
                          if (_q.text.isNotEmpty)
                            IconButton(
                              onPressed: () => setState(_q.clear),
                              icon: const Icon(Icons.close_rounded),
                            ),
                        ],
                        onChanged: (_) => setState(() {}),
                        elevation: const WidgetStatePropertyAll(0),
                        backgroundColor: WidgetStatePropertyAll(
                          cs.surfaceContainerHigh,
                        ),
                      ),
                      const SizedBox(height: Space.md),
                      HorizontalScroller(
                        fade: true,
                        builder: (c) => SingleChildScrollView(
                          controller: c,
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final t in terms) ...[
                                ChoiceChip(
                                  label: Text(
                                    t == 'local'
                                        ? l10n.localCourse
                                        : Course({'term': t}).termLabel,
                                  ),
                                  selected: term == t,
                                  onSelected: (_) => setState(() => _term = t),
                                ),
                                const SizedBox(width: Space.sm),
                              ],
                              ChoiceChip(
                                label: Text(l10n.coursesAllTerms),
                                selected: term.isEmpty,
                                onSelected: (_) => setState(() => _term = ''),
                              ),
                              if (hiddenCount > 0) ...[
                                const SizedBox(width: Space.sm),
                                FilterChip(
                                  label: Text(
                                    l10n.coursesHiddenCount(hiddenCount),
                                  ),
                                  selected: _showHidden,
                                  onSelected: (v) =>
                                      setState(() => _showHidden = v),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (app.coursesLoading && none)
            SliverFillRemaining(
              hasScrollBody: false,
              child: CenteredLoader(label: l10n.coursesSyncing),
            )
          else if (app.coursesError != null && none)
            SliverFillRemaining(
              hasScrollBody: false,
              child: ErrorState(
                error: app.coursesError!,
                onRetry: () => app.loadCourses(sync: true),
              ),
            )
          else if (none)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.video_library_outlined,
                title: l10n.coursesEmptyTitle,
                body: l10n.coursesEmptyBody,
                action: Column(
                  children: [
                    FilledButton.icon(
                      onPressed: app.connected ? _create : null,
                      icon: const Icon(Icons.add_rounded),
                      label: Text(l10n.localCourseCreate),
                    ),
                    const SizedBox(height: Space.sm),
                    TextButton(
                      onPressed: _openSources,
                      child: Text(l10n.coursesEmptySources),
                    ),
                  ],
                ),
              ),
            )
          else if (list.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: q.isNotEmpty
                  ? EmptyState(
                      icon: Icons.search_off_rounded,
                      title: l10n.coursesNoMatch(_q.text),
                      action: TextButton(
                        onPressed: () => setState(_q.clear),
                        child: Text(l10n.coursesClearSearch),
                      ),
                    )
                  : term.isNotEmpty
                  ? EmptyState(
                      icon: Icons.event_busy_outlined,
                      title: l10n.coursesEmptyTerm,
                      action: TextButton(
                        onPressed: () => setState(() => _term = ''),
                        child: Text(l10n.coursesViewAllTerms),
                      ),
                    )
                  : EmptyState(
                      icon: Icons.visibility_off_outlined,
                      title: l10n.coursesAllHidden,
                      action: TextButton(
                        onPressed: () => setState(() => _showHidden = true),
                        child: Text(l10n.coursesShowHidden),
                      ),
                    ),
            )
          else
            SliverToBoxAdapter(
              child: ContentWidth(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(pad, Space.sm, pad, 96 + MediaQuery.paddingOf(context).bottom),
                  child: LayoutBuilder(
                    builder: (context, c) {
                      final cols = (c.maxWidth / 280).floor().clamp(1, 4);
                      final w = (c.maxWidth - Space.md * (cols - 1)) / cols;
                      return Wrap(
                        spacing: Space.md,
                        runSpacing: Space.md,
                        children: [
                          for (final course in list)
                            SizedBox(
                              key: ValueKey(course.id),
                              width: w,
                              child: AnimatedOpacity(
                                opacity: course.hidden ? 0.55 : 1,
                                duration: Motion.durationOf(context, Motion.medium1),
                                child: CourseCard(
                                  course: course,
                                  onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          CoursePage(courseId: course.id),
                                    ),
                                  ),
                                  onMenu: (pos) =>
                                      showCourseMenu(context, course, pos),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      // The empty state carries the create action until a course exists.
      floatingActionButton: none
          ? null
          : FloatingActionButton.extended(
              heroTag: 'courses-add',
              onPressed: app.connected ? _create : null,
              icon: const Icon(Icons.add_rounded),
              label: Text(l10n.localCourseCreate),
            ),
      body: body,
    );
  }
}
