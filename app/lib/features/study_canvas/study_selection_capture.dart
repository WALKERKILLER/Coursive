import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'study_attachment.dart';

class StudySelectionCapture {
  bool rendering = false;
  bool preparing = false;
  StudySelectionDrop? drag;
  final frames = <String, Uint8List>{};
  final boundary = GlobalKey();

  void finishRender() {
    frames.clear();
    rendering = false;
  }
}
