part of 'study_canvas.dart';

class _StudyConnectionGesture {
  List<StudyAnchor>? linkStart;
  Rect? linkStartBounds;
  ({
    int pointer,
    StudyDocument document,
    StudyCard card,
    StudyCardEdge edge,
    Offset down,
    ({StudyConnection link, bool fromEnd})? reconnect,
  })?
  drag;
  _ConnectionPress? press;
  String? editing;
  _EdgePanel? panel;
  final tip = ValueNotifier<Offset?>(null);
  String? get draggingConnectionId =>
      tip.value == null ? null : drag?.reconnect?.link.id;

  bool clearDrag() {
    final repaint = draggingConnectionId != null;
    drag = null;
    tip.value = null;
    return repaint;
  }
}
