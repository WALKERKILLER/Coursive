part of 'study_canvas.dart';

// Pan and zoom belong to this device: a canvas reopens where it was left
// here, and other devices keep their own view.

extension _StudyViewport on StudyCanvasState {
  String get _viewportKey => 'study.viewport.v1:$_canvasId';

  Future<(Offset, double)?> _savedViewport() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(
        _viewportKey,
      );
      if (raw == null) return null;
      final v = jsonDecode(raw);
      if (v case {'x': num x, 'y': num y, 'z': num z}
          when x.isFinite && y.isFinite && z >= .05 && z <= 8) {
        return (Offset(x.toDouble(), y.toDouble()), z.toDouble());
      }
    } catch (_) {
      // A damaged preference only loses the remembered view.
    }
    return null;
  }

  void _scheduleViewportSave() {
    _viewportTimer?.cancel();
    _viewportTimer = Timer(const Duration(milliseconds: 800), () {
      _saveViewport();
      if (mounted && _externalAttached) unawaited(_touchExternalDesk());
    });
  }

  void _saveViewport() {
    _viewportTimer?.cancel();
    final d = document;
    if (d == null) return;
    // A soft keyboard's temporary lift is not part of the view.
    final camera = d.camera + Offset(0, d.keyboardLift);
    final value = jsonEncode({'x': camera.dx, 'y': camera.dy, 'z': d.zoom});
    final key = _viewportKey;
    unawaited(
      SharedPreferences.getInstance().then((p) => p.setString(key, value)),
    );
  }
}
