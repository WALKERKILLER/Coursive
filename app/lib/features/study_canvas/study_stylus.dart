part of 'study_canvas.dart';

extension _StudyStylus on StudyCanvasState {

  void _trackStylusPresence(PointerEvent e) {
    if (e.kind != PointerDeviceKind.stylus &&
        e.kind != PointerDeviceKind.invertedStylus) {
      return;
    }
    if (e is PointerHoverEvent) return;
    if (e is PointerUpEvent || e is PointerCancelEvent) {
      _contacts.stylusPointers.remove(e.pointer);
      return;
    }
    if (e is! PointerDownEvent) return;
    _contacts.stylusPointers.add(e.pointer);
    _finishTransform();
    _contacts.claimStylus();
    if (_contacts.pdfPinching) _update(() => _contacts.pdfPinching = false);
    _contacts.cancelCardHold();
    _contacts.panCamera = null;
    _contacts.pinchDistance = _contacts.pinchZoom = null;
    _contacts.pinchWorld = null;
    _grip.draggedCard = null;
    _contacts.start = _contacts.last = null;
  }

  Future<void> _startStylus() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    // Probe first: EventChannel reports a missing native plugin globally.
    try {
      await const MethodChannel('coursive/stylus').invokeMethod('status');
    } on MissingPluginException catch (_) {
      return;
    } on PlatformException catch (_) {
      return;
    }
    if (!mounted) return;
    _stylusEvents = const EventChannel('coursive/stylus/events')
        .receiveBroadcastStream()
        .listen(_stylusEvent, onError: (_) {});
    unawaited(_configureStylus());
  }

  Future<void> _configureStylus() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await const MethodChannel('coursive/stylus').invokeMethod('configure', {
        'prediction': _palette.predictionEnabled,
        'buttons': _palette.penButtons,
      });
    } on MissingPluginException catch (_) {
      // Older desktop/test shells still support ordinary pressure input.
    } on PlatformException catch (_) {}
  }

  void _stylusEvent(dynamic value) {
    if (!mounted || value is! Map) return;
    if (value['type'] == 'clear') {
      _stroke.clearPrediction();
      return;
    }
    if (ModalRoute.of(context)?.isCurrent == false ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) {
      return;
    }
    if (value['type'] == 'toggleEraser') {
      // A button pressed while drawing must not change a stroke's tool halfway.
      if (!_palette.penButtons || _contacts.pointers.isNotEmpty || document == null) return;
      if (_palette.tool == StudyTool.eraser) {
        _pickPen(_palette.presetIndex);
      } else {
        _chooseTool(StudyTool.eraser);
      }
      unawaited(HapticFeedback.selectionClick());
      return;
    }
    if (value['type'] != 'prediction' ||
        !_palette.predictionEnabled ||
        _stroke.drawingPointer == null ||
        _stroke.shape != null ||
        _stroke.points.isEmpty ||
        _stroke.lastRealStylusTime != value['time'] ||
        !_palette.isInk) {
      return;
    }
    final box = _inputSurface.currentContext?.findRenderObject() as RenderBox?;
    final x = value['x'], y = value['y'], samples = value['points'];
    if (box == null || x is! num || y is! num || samples is! List) return;
    final actual = Offset(x.toDouble(), y.toDouble());
    if ((actual - _stroke.lastRealStylusPosition).distance > 3) return;
    final preview = <InkPoint>[];
    for (final sample in samples.take(8)) {
      if (sample is! List ||
          sample.length != 3 ||
          sample.any((v) => v is! num || !v.isFinite)) {
        continue;
      }
      final p = Offset(
        (sample[0] as num).toDouble(),
        (sample[1] as num).toDouble(),
      );
      if ((p - actual).distance > 48) continue;
      preview.add(
        InkPoint(
          _world(box.globalToLocal(p)),
          (sample[2] as num).toDouble().clamp(.05, 1),
        ),
      );
    }
    _stroke.clearPrediction();
    _stroke.predicted = preview;
    if (preview.isNotEmpty) _stroke.acceptedPredictions++;
    _stroke.live.value++;
    // A stopped pen cannot leave a predicted hook on screen indefinitely.
    _stroke.predictionExpiry = Timer(const Duration(milliseconds: 48), () {
      if (mounted) _stroke.clearPrediction();
    });
  }

  Future<void> _stylusSettings() async {
    Map status = {};
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        status =
            await const MethodChannel('coursive/stylus')
                .invokeMapMethod('status') ??
            {};
      } on MissingPluginException catch (_) {
      } on PlatformException catch (_) {}
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, change) => AlertDialog(
          title: const Text('手写笔'),
          content: SizedBox(
            width: 330,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (defaultTargetPlatform == TargetPlatform.android) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('笔迹预测'),
                    subtitle: const Text('只改善笔尖预览，保存真实笔迹'),
                    value: _palette.predictionEnabled,
                    onChanged: (v) {
                      change(() => _palette.predictionEnabled = v);
                      _stroke.clearPrediction();
                      unawaited(_configureStylus());
                      unawaited(_saveBrushSettings());
                    },
                  ),
                  Text(
                    '预测引擎：${switch (status['backend']) {
                      'huawei' => '华为 Pencil Engine（无结果时回退 AndroidX）',
                      'androidx' => 'AndroidX',
                      _ => '未启用',
                    }}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  Text(
                    '本页接收 ${_stroke.acceptedPredictions} 帧；引擎输出 ${status['previewFrames'] ?? 0} 帧（华为 ${status['vendorFrames'] ?? 0} / AndroidX ${status['fallbackFrames'] ?? 0}）；按钮 ${status['buttonEvents'] ?? 0} 次',
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('笔按钮切换橡皮'),
                  subtitle: const Text('悬空按键切换；按住侧键落笔临时擦除。需要设备上报标准笔按钮事件。'),
                  value: _palette.penButtons,
                  onChanged: (v) {
                    change(() => _palette.penButtons = v);
                    unawaited(_configureStylus());
                    unawaited(_saveBrushSettings());
                  },
                ),
                const Text(
                  'M-Pencil 双击和轻捏尚未验证；本设置不代表设备支持这些手势。',
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    );
  }
}
