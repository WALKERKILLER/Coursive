import 'dart:ui';

import 'study_document.dart';

/// Only the mounted canvas owns native pictures. A stroke's immutable sample
/// identity and paper tone determine its picture; the camera never does.
/// Replaced strokes cannot hit stale entries, including undo and redo.
class CanvasInkPictures {
  CanvasInkPictures({this.maxPictures = 4096, this.maxPoints = 262144});
  final int maxPictures, maxPoints;
  final _entries = <(StudyStroke, bool), Picture>{};
  int _points = 0;
  int get length => _entries.length;
  int get points => _points;

  void paint(Canvas c, StudyStroke stroke, bool dark) {
    final key = (stroke, dark);
    var picture = _entries.remove(key);
    if (picture == null) {
      final count = stroke.points.length;
      // An oversize legacy highlighter must still draw in one pass.
      if (count > maxPoints || maxPictures < 1) {
        stroke.paint(c, dark: dark);
        return;
      }
      while (_entries.length >= maxPictures || _points + count > maxPoints) {
        final oldest = _entries.keys.first;
        _points -= oldest.$1.points.length;
        _entries.remove(oldest)!.dispose();
      }
      final recorder = PictureRecorder();
      stroke.paint(Canvas(recorder), dark: dark);
      picture = recorder.endRecording();
      _points += count;
    }
    _entries[key] = picture;
    c.drawPicture(picture);
  }

  void clear() {
    for (final picture in _entries.values) {
      picture.dispose();
    }
    _entries.clear();
    _points = 0;
  }
}
