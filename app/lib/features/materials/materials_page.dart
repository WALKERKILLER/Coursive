import 'package:flutter/material.dart';
import 'unified_search.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/ui_slots.dart';
import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../courses/course_page.dart';
import '../courses/course_card.dart';
import '../courses/courses_page.dart';
import '../library/library_page.dart';

class MaterialsPage extends StatefulWidget {
  const MaterialsPage({super.key});
  @override
  State<MaterialsPage> createState() => _MaterialsPageState();
}

class _MaterialsPageState extends State<MaterialsPage> {
  var files = false, query = '';
  @override
  Widget build(BuildContext context) {
    final courses = context
        .watch<AppState>()
        .courses
        .where((c) => !c.hidden)
        .toList();
    final terms =
        courses
            .where((c) => !c.isLocal && c.term.isNotEmpty)
            .map((c) => c.term)
            .toList()
          ..sort();
    final recent = DateTime.now().subtract(const Duration(days: 30));
    final active = <Course>[], archive = <String, List<Course>>{};
    for (final c in courses) {
      if (!('${c.title} ${c.teacher}'.toLowerCase()).contains(
        query.toLowerCase(),
      )) {
        continue;
      }
      if (c.isLocal ||
          c.pinned ||
          c.term == terms.lastOrNull ||
          DateTime.tryParse(c.lastLearnAt)?.isAfter(recent) == true) {
        active.add(c);
      } else {
        (archive[c.term] ??= []).add(c);
      }
    }
    Widget row(Course c) => Padding(
      padding: const EdgeInsets.symmetric(
        vertical: Space.xs,
        horizontal: Space.md,
      ),
      child: CourseCard(
        course: c,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => CoursePage(courseId: c.id)),
        ),
      ),
    );
    return Column(
      children: [
        const UiSlotOutlet(target:'pack.sources'),
        Padding(
          padding: const EdgeInsets.all(Space.md),
          child: Row(
            children: [
              Expanded(
                child: SearchBar(
                  leading: const Icon(Icons.search),
                  hintText: l10n.catalogSearchHint,
                  onChanged: (v) => setState(() => query = v.trim()),
                ),
              ),
              IconButton(
                tooltip: l10n.commonCourses,
                icon: const Icon(Icons.tune),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const CoursesPage()),
                ),
              ),
            ],
          ),
        ),
        SegmentedButton<bool>(
          segments: [
            ButtonSegment(value: false, label: Text(l10n.canvasSourcePacks)),
            ButtonSegment(value: true, label: Text(l10n.canvasAllFiles)),
          ],
          selected: {files},
          onSelectionChanged: (s) => setState(() => files = s.single),
        ),
        Expanded(
          child: query.isNotEmpty ? Column(children:[
              if(!files && (active.isNotEmpty || archive.isNotEmpty))
                SizedBox(height:116,child:ListView(scrollDirection:Axis.horizontal,children:[
                  for(final c in [...active,...archive.values.expand((items)=>items)]) SizedBox(width:270,child:row(c)),
                ])),
              Expanded(child:UnifiedResults(api:context.read<AppState>().api,query:query)),
            ]) : files
              ? LibraryPage(query: query)
              : ListView(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.paddingOf(context).bottom,
                  ),
                  children: [
                    for (final c in active) row(c),
                    if (archive.isNotEmpty)
                      ExpansionTile(
                        title: Text(l10n.canvasArchiveTerms),
                        children: [
                          for (final term
                              in archive.keys.toList()
                                ..sort((a, b) => b.compareTo(a)))
                            ExpansionTile(
                              title: Text(term),
                              children: [
                                for (final c in archive[term]!) row(c),
                              ],
                            ),
                        ],
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}
