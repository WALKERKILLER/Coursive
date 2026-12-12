import 'dart:ui';

import 'study_document.dart';

/// Only the mounted canvas owns native pictures. A stroke's immutable sample
/// identity and paper tone determine its picture; the camera never does.
/// Replaced strokes cannot hit stale entries, including undo and redo.
class CanvasInkPictures {
  CanvasInkPictures({this.maxPictures = 4096, this.maxPoints = 262144});
  final int maxPictures, maxPoints;
  // A prefix may be a short view of a much larger in-flight list. A weak
  // identity token lets the sample buffer die independently of its picture.
  final _identity = Expando<Object>();
  final _entries = <(Object, bool), (Picture, int)>{};
  int _points = 0;
  int get length => _entries.length;
  int get points => _points;

  void paint(Canvas c, StudyStroke stroke, bool dark) {
    final key = (_identity[stroke] ??= Object(), dark);
    var entry = _entries.remove(key);
    if (entry == null) {
      final count = stroke.points.length;
      // An oversize legacy highlighter must still draw in one pass.
      if (count > maxPoints || maxPictures < 1) {
        stroke.paint(c, dark: dark);
        return;
      }
      while (_entries.length >= maxPictures || _points + count > maxPoints) {
        final (picture, samples) = _entries.remove(_entries.keys.first)!;
        _points -= samples;
        picture.dispose();
      }
      final recorder = PictureRecorder();
      stroke.paint(Canvas(recorder), dark: dark);
      entry = (recorder.endRecording(), count);
      _points += count;
    }
    _entries[key] = entry;
    c.drawPicture(entry.$1);
  }

  void clear() {
    for (final (picture, _) in _entries.values) {
      picture.dispose();
    }
    _entries.clear();
    _points = 0;
  }
}
