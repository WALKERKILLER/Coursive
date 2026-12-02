import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import '../../theme/tokens.dart';
import 'study_document.dart';
import 'study_viewport.dart';

class StudyCanvasCamera {
  final revision = ValueNotifier(0);

  /// Carries the view to a new place instead of cutting to it; see [flyTo].
  late final fly = AnimationController(vsync: vsync, duration: Motion.long2)
    ..addListener(() => flyStep?.call());
  void Function()? flyStep;
  final visibility = StudyViewport();
  Size size = const Size(1000, 700);

  StudyCanvasCamera(this.vsync);
  final TickerProvider vsync;

  /// Moves the view to [camera] at [zoom] along one eased path. The point
  /// at the centre of the window travels in a straight line while the zoom
  /// changes geometrically, so the way there stays readable. Any touch,
  /// wheel or zoom stops it where it is.
  void flyTo(
    StudyDocument d,
    Offset camera,
    double zoom, {
    required bool reduceMotion,
    required bool Function(StudyDocument) isCurrent,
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
    final centre = size.center(Offset.zero);
    final z0 = d.zoom, from = (centre - d.camera) / z0;
    final to = (centre - camera) / zoom;
    flyStep = () {
      if (!isCurrent(d)) return fly.stop();
      final t = Motion.emphasized.transform(fly.value);
      d.zoom = z0 * math.pow(zoom / z0, t);
      d.camera = centre - Offset.lerp(from, to, t)! * d.zoom;
      changed();
    };
    fly.forward(from: 0);
  }

  void dispose() {
    fly.dispose();
    revision.dispose();
  }
}
