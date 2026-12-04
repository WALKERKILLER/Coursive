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
import '../library/library_page.dart';
import '../library/canvas_folder_browser.dart';

class MaterialsPage extends StatefulWidget {
  const MaterialsPage({super.key});
  @override
  State<MaterialsPage> createState() => _MaterialsPageState();
}

class _MaterialsPageState extends State<MaterialsPage> {
  var section = 0, query = '';
  String? courseId;
  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final courses = state.courses.where((c) => !c.hidden).toList();
    final course = courses.where((c) => c.id == courseId).firstOrNull ?? courses.firstOrNull;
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
        if (section != 2) Padding(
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
        SegmentedButton<int>(
          segments: [
            ButtonSegment(value: 0, label: Text(l10n.canvasSourcePacks)),
            ButtonSegment(value: 1, label: Text(l10n.canvasAllFiles)),
            ButtonSegment(value: 2,label: Text(l10n.folderRoot)),
          ],
          selected: {section},
          onSelectionChanged: (s) => setState(() => section = s.single),
        ),
        Expanded(
          child: section == 2
              ? course == null ? Center(child: Text(l10n.studyShelfNoCourse)) : Column(children:[
                  DropdownButton<String>(value: course.id,
                    items:[for (final c in courses) DropdownMenuItem(value:c.id,child:Text(c.title))],
                    onChanged:(id)=> setState(()=>courseId=id)),
                  Expanded(child:CanvasFolderBrowser(api:state.api,canvas:'course:${course.id}',libraryRoot:state.daemon.libraryRoot)),
                ])
              : query.isNotEmpty
              ? Column(
                  children: [
                    if (section == 0 && matches.isNotEmpty)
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
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      CoursePage(courseId: matches[i].id),
                                ),
                              ),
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
              : section == 1
              ? LibraryPage(query: query)
              : const CourseCollection(),
        ),
      ],
    );
  }
}
