import 'package:flutter/material.dart';

import 'unified_search.dart';

import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/ui_slots.dart';
import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../theme/prefs.dart';
import '../../theme/tokens.dart';
import '../courses/course_page.dart';
import '../courses/course_collection.dart';
import '../library/canvas_folder_browser.dart';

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
