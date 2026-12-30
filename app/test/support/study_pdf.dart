import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:flutter/material.dart';

import 'study_canvas.dart';

StudyCard pdf() => StudyCard(
  id: 'pdf',
  type: 'pdfdoc',
  layer: 'main',
  rect: const Rect.fromLTWH(40, 180, 600, 472),
  title: '操作系统课件.pdf',
  page: 2,
  pageCount: 3,
  pageAspect: 1.5,
  source: 'study-assets/book/source.pdf',
  path: 'study-assets/book/page-2.png',
);
Map page(int n) => {
  'file': 'study-assets/book/page-$n.png',
  'width': 1200,
  'height': 800,
  'text': 'Page $n',
  'boxes': <dynamic>[],
};

class PDFApi extends FixtureApi {
  PDFApi(super.doc);
  int? fail;
  @override
  Future<dynamic> studyPDFPage(String id, String source, int number) async {
    if (number == fail) throw StateError('temporary renderer failure');
    return page(number);
  }
}
