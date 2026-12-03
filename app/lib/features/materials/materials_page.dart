import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/ui_slots.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/report_screen.dart';
import '../courses/local_course_dialog.dart';
import '../courses/course_collection.dart';
import '../../theme/prefs.dart';
import '../library/canvas_folders.dart';
import 'unified_search.dart';

class MaterialsPage extends StatefulWidget {
  const MaterialsPage({super.key});

  @override
  State<MaterialsPage> createState() => _MaterialsPageState();
}

class _MaterialsPageState extends State<MaterialsPage> {
  String _query = '';


  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final prefs = context.watch<UiPrefs>();
    final hidden = app.courses.where((course) => course.hidden).length;
    return ReportScreen(
      value: {'screen': l10n.screenLibrary},
      child: Column(
        children: [
          const UiSlotOutlet(target: 'pack.sources'),
          Padding(
            padding: const EdgeInsets.all(Space.md),
            child: Row(
              children: [
                Expanded(
                  child: SearchBar(
                    leading: const Icon(Icons.search),
                    hintText: l10n.catalogSearchHint,
                    onChanged: (text) => setState(() => _query = text.trim()),
                  ),
                ),
                if (hidden > 0)
                  IconButton(
                    tooltip: l10n.coursesShowHidden,
                    isSelected: prefs.courseShowHidden,
                    icon: const Icon(Icons.visibility_off_outlined),
                    onPressed: () => prefs.update((p) => p.courseShowHidden = !p.courseShowHidden),
                  ),
                const SizedBox(width: Space.sm),
                FilledButton.icon(
                  onPressed: () => startLocalCourse(context),
                  icon: const Icon(Icons.add),
                  label: Text(l10n.localCourseCreate),
                ),
              ],
            ),
          ),
          Expanded(
            child: _query.isEmpty
                ? SingleChildScrollView(
                    padding: const EdgeInsets.all(Space.md),
                    child: CanvasFolders(
                      api: app.api,
                      courses: app.courses
                          .where((course) => prefs.courseShowHidden || !course.hidden)
                          .toList(),
                      courseFolders: (open) => CourseCollection(openFolder: open),
                      libraryRoot: app.daemon.libraryRoot,
                    ),
                  )
                : UnifiedResults(
                    api: app.api,
                    query: _query,
                    courses: [
                      for (final course in app.courses)
                        if ((prefs.courseShowHidden || !course.hidden) &&
                            '${course.title} ${course.teacher}'
                                .toLowerCase()
                                .contains(_query.toLowerCase()))
                          course,
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
