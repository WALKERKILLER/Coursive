import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coursive/features/player/pdf_dock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class TestPDF extends Fake implements DockPDF {
  @override
  final bool canExpand = true;
  @override
  final Directory cache = Directory.systemTemp.createTempSync(
    "coursive-test-reader-",
  );
  @override
  Future<void> close() => cache.delete(recursive: true);
  @override
  final String source = 'slides.pdf', output = 'slides · 批注版.pdf';
  @override
  String revision = '';
  @override
  final sizes = List.generate(4, (_) => const Size(600, 500));
  @override
  final int baseMargin = 0;
  @override
  int margin = 0, savedMargin = 0, savedCount = 0;
  @override
  final strokes = <DockStroke>[];
  @override
  bool get dirty => savedCount != strokes.length;
  @override
  Future<void> save() async {
    saves++;
    savedCount = strokes.length;
    revision = 'updated';
  }

  int saves = 0;
  final rendered = <int>[];
  @override
  Future<Uint8List> render(int page) async {
    rendered.add(page);
    return base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAADklEQVR4nGP4DwYMEAoAU7oL9ZisIGcAAAAASUVORK5CYII=',
    );
  }
}
