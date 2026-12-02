part of 'study_canvas.dart';

extension _StudyShapeInteraction on StudyCanvasState {

  void _watchShape(PointerEvent event) {
    if (!_palette.presets[_palette.presetIndex].shapeAssist ||
        _contacts.cardHoldTimer != null ||
        _eraser.pressureTimer != null ||
        _stroke.shape != null ||
        !_palette.isInk) {
      _stroke.cancelShapeHold();
      return;
    }
    if (_stroke.shapeHoldOrigin != null &&
        (event.localPosition - _stroke.shapeHoldOrigin!).distance <= 6) {
      return;
    }
    _stroke.cancelShapeHold();
    _stroke.shapeHoldOrigin = event.localPosition;
    final pointer = event.pointer;
    _stroke.shapeTimer = Timer(const Duration(milliseconds: 700), () {
      _stroke.shapeTimer = null;
      if (!mounted ||
          _stroke.drawingPointer != pointer ||
          _eraser.pressureTimer != null ||
          ModalRoute.of(context)?.isCurrent == false ||
          _stroke.points.length < 3) {
        return;
      }
      final shape = recognizeStudyShape([
        for (final p in _stroke.points) p.p,
      ], zoom: document!.zoom);
      final local = _contacts.pointers[pointer];
      if (shape == null || local == null) return;
      _stroke.clearPrediction();
      _stroke.shape = shape;
      _stroke.shapeHandle = _world(local);
      final pressure =
          _stroke.points.fold<double>(0, (a, b) => a + b.pressure) / _stroke.points.length;
      _stroke.shapePreview = [for (final p in shape.points) InkPoint(p, pressure)];
      _stroke.clearPrefix();
      _stroke.live.value++;
    });
  }

  void _adjustShape(Offset point) {
    // Ignore sensor jitter before the user deliberately adjusts the fitted shape.
    final points = (point - _stroke.shapeHandle!).distance * document!.zoom <= 6
        ? _stroke.shape!.points
        : _stroke.shape!.adjust(_stroke.shapeHandle!, point);
    final pressure = _stroke.shapePreview!.first.pressure;
    _stroke.shapePreview = [for (final p in points) InkPoint(p, pressure)];
    _stroke.live.value++;
  }

  void _commitShape(int firstNew) {
    if (_stroke.shapePreview == null) return;
    final d = document!, original = document!.strokes.last;
    // The first checkpoint restores the actual freehand input; a second undo
    // removes that physical stroke. No shape-only fields enter the sync format.
    d.checkpoint();
    d.strokes.removeRange(firstNew, d.strokes.length);
    d.strokes.addAll(
      StudyDocument.chunks(
        StudyStroke(
          id: original.gesture,
          gesture: original.gesture,
          layer: original.layer,
          points: _stroke.shapePreview!,
          color: original.color,
          width: original.width,
          brush: original.brush,
          tool: original.tool,
          anchor: original.anchor,
          page: original.page,
        ),
      ),
    );
    d.changed();
  }
}
