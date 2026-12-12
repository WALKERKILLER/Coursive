
import 'package:coursive/features/study_canvas/canvas_camera_motion.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/study_canvas.dart' as fixture;
import 'support/study_ink.dart' show sheet;

void main() {
  testWidgets(
    'mixed wheel, modifier and trackpad input publishes once with a stable focus',
    (t) async {
      final key = await fixture.open(t, fixture.FixtureApi(sheet().json()));
      final d = key.currentState!.document!;
      var frames = 0;
      key.currentState!.cameraUpdates.addListener(() => frames++);
      const focus = Offset(740.25, 438.75);
      final position =
          t.getTopLeft(find.byKey(const ValueKey('study-input'))) + focus;
      Future<void> wheel(Offset delta) => t.sendEventToBinding(
        PointerScrollEvent(
          position: position,
          scrollDelta: delta,
          kind: PointerDeviceKind.mouse,
        ),
      );
      for (var i = 0; i < 24; i++) {
        await wheel(const Offset(.125, .25));
      }
      expect(d.camera, const Offset(-3, -6));
      final world = (focus - d.camera) / d.zoom;
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      for (var i = 0; i < 100; i++) {
        await wheel(const Offset(0, -1.5));
      }
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(d.zoom, greaterThan(1.3));
      expect((world * d.zoom + d.camera - focus).distance, lessThan(.001));
      final trackpad = await t.createGesture(kind: PointerDeviceKind.trackpad);
      await trackpad.panZoomStart(position);
      for (var i = 1; i <= 10; i++) {
        await trackpad.panZoomUpdate(
          position,
          scale: 1 + i * .01,
          pan: Offset(i * .5, -i * .5),
        );
      }
      await trackpad.panZoomEnd();
      expect(frames, 0);
      await t.pump();
      expect(frames, 1);
      expect(
        (world * d.zoom + d.camera - focus - const Offset(5, -5)).distance,
        lessThan(.001),
      );
      final end = d.camera;
      await t.pump(const Duration(milliseconds: 200));
      expect(d.camera, end);
      await fixture.close(t);
    },
  );

  testWidgets(
    'only raw Android pans glide, any new input brakes and dispose cancels pending work',
    (t) async {
      for (final platform in [
        TargetPlatform.iOS,
        TargetPlatform.macOS,
        TargetPlatform.android,
      ]) {
        final d = sheet();
        var frames = 0;
        final camera = CameraController(t, () => frames++);
        camera.beginPan(const PointerDownEvent(), platform);
        for (var i = 1; i < 9; i++) {
          camera.sample(
            PointerMoveEvent(
              position: Offset(i * 10.0, 0),
              timeStamp: Duration(milliseconds: i * 10),
            ),
          );
        }
        camera.endPan(
          d,
          const PointerUpEvent(timeStamp: Duration(milliseconds: 82)),
          reduceMotion: false,
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 16));
        if (platform == TargetPlatform.android) {
          expect(d.camera.dx, greaterThan(10));
        } else {
          expect(d.camera, Offset.zero);
        }
        camera.zoomBy(d, const Offset(0, 0), 1.1);
        final stopped = d.camera;
        await t.pump(const Duration(milliseconds: 120));
        expect(d.camera, stopped);
        camera.position(d, Offset.zero);
        final before = frames;
        camera.dispose();
        await t.pump();
        expect(frames, before);
      }
    },
  );
}
