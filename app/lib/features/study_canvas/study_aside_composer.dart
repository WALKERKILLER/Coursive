import 'package:flutter/widgets.dart';

import 'study_attachment.dart';

class StudyAsideComposer {
  bool open = false;
  bool sending = false;
  bool allowImages = false;
  String? error;
  final input = TextEditingController();

  /// The screenshot previewed in the quick composer once 「看图」 is on.
  StudySnapshot? snapshot;
  bool capturing = false;

  void sent() {
    input.clear();
    open = false;
    allowImages = false;
    snapshot = null;
  }
}
