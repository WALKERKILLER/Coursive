import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coursive/features/library/catalog_browser.dart';

void main() {
  testWidgets(
    'course, category and format filters intersect and open exact item',
    (t) async {
      final items = <Map<String, dynamic>>[
        {
          'course_id': 'os',
          'course': '操作系统',
          'name': 'Lab 4.pdf',
          'path': 'os/Lab 4.pdf',
          'category': 'lab',
          'file_type': 'pdf',
          'bytes': 30,
        },
        {
          'course_id': 'os',
          'course': '操作系统',
          'name': 'Lab 4.docx',
          'path': 'os/Lab 4.docx',
          'category': 'lab',
          'file_type': 'docx',
          'bytes': 40,
        },
        {
          'course_id': 'os',
          'course': '操作系统',
          'name': '第一章.pdf',
          'path': 'os/第一章.pdf',
          'category': 'courseware',
          'file_type': 'pdf',
          'bytes': 50,
        },
        {
          'course_id': 'math',
          'course': '数学',
          'name': 'Lab 1.pdf',
          'path': 'math/Lab 1.pdf',
          'category': 'lab',
          'file_type': 'pdf',
          'bytes': 60,
        },
      ];
      Map<String, dynamic>? opened;
      String course = '';
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (c, set) => CatalogBrowser(
                  items: items,
                  query: '',
                  courseId: course,
                  onCourse: (v) => set(() => course = v),
                  onOpen: (v) => opened = v,
                ),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byType(DropdownButtonFormField<String>).at(0));
      await t.pumpAndSettle();
      await t.tap(find.text('操作系统').last);
      await t.pumpAndSettle();
      await t.tap(find.byType(DropdownButtonFormField<String>).at(1));
      await t.pumpAndSettle();
      await t.tap(find.text('Lab / 实验 (2)').last);
      await t.pumpAndSettle();
      await t.tap(find.byType(DropdownButtonFormField<String>).at(2));
      await t.pumpAndSettle();
      await t.tap(find.text('PDF').last);
      await t.pumpAndSettle();
      expect(find.text('Lab 4.pdf'), findsOneWidget);
      expect(find.text('Lab 4.docx'), findsNothing);
      expect(find.text('第一章.pdf'), findsNothing);
      expect(find.text('Lab 1.pdf'), findsNothing);
      await t.tap(find.text('Lab 4.pdf'));
      expect(opened?['path'], 'os/Lab 4.pdf');
    },
  );
}
