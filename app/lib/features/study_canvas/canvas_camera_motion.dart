import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../theme/tokens.dart';
import 'study_document.dart';

class CanvasCameraMotion {
  CanvasCameraMotion(this.vsync);
  final TickerProvider vsync;
  final revision = ValueNotifier(0);
  Size viewport = const Size(1000, 700);
  Rect? stage;
  double stageZoom = 0;
  int? _frame;
  late final fly = AnimationController(vsync: vsync, duration: Motion.long2)
    ..addListener(() => _flyStep?.call());
  void Function()? _flyStep;

  void queueFrame(VoidCallback update) {
    if (_frame != null) return;
    _frame = WidgetsBinding.instance.scheduleFrameCallback((_) {
      _frame = null;
      update();
    });
  }

  /// Moves the view to [camera] at [zoom] along one eased path. The point
  /// at the centre of the window travels in a straight line while the zoom
  /// changes geometrically, so the way there stays readable. Any touch,
  /// wheel or zoom stops it where it is.
  void flyTo(
    StudyDocument d,
    Offset camera,
    double zoom, {
    required bool reduceMotion,
    required bool Function() isCurrent,
    required VoidCallback changed,
  }) {
    fly.stop();
    if (reduceMotion ||
        ((d.camera - camera).distance < 1 && (d.zoom - zoom).abs() < .001)) {
      d
        ..zoom = zoom
        ..camera = camera;
      changed();
      return;
    }
    final centre = viewport.center(Offset.zero);
    final z0 = d.zoom, from = (centre - d.camera) / z0;
    final to = (centre - camera) / zoom;
    _flyStep = () {
      if (!isCurrent()) return fly.stop();
      if (fly.isCompleted) {
        d.zoom = zoom;
        d.camera = camera;
      } else {
        final t = Motion.emphasized.transform(fly.value);
        d.zoom = z0 * math.pow(zoom / z0, t);
        d.camera = centre - Offset.lerp(from, to, t)! * d.zoom;
      }
      changed();
    };
    fly.forward(from: 0);
  }

  void dispose() {
    fly.dispose();
    if (_frame case final frame?) {
      WidgetsBinding.instance.cancelFrameCallbackWithId(frame);
    }
    revision.dispose();
  }
}
