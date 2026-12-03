import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

const canvasCardHoldDelay = Duration(milliseconds: 600);

/// Marks picture contacts for the canvas's shared pan, pinch and hold router.
/// Playback controls stay outside this surface and retain their own gestures.
class VideoCardHoldScope extends InheritedWidget {
  const VideoCardHoldScope({
    super.key,
    required this.onSurfaceDown,
    required this.onSurfaceEnd,
    this.onControlDown,
    this.writing = false,
    required super.child,
  });
  final bool writing;
  final ValueChanged<PointerDownEvent> onSurfaceDown;
  final ValueChanged<PointerDownEvent>? onControlDown;
  final ValueChanged<PointerEvent> onSurfaceEnd;

  static VideoCardHoldScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VideoCardHoldScope>();

  @override
  bool updateShouldNotify(VideoCardHoldScope oldWidget) =>
      writing != oldWidget.writing ||
      onControlDown != oldWidget.onControlDown ||
      onSurfaceDown != oldWidget.onSurfaceDown ||
      onSurfaceEnd != oldWidget.onSurfaceEnd;
}

class VideoCardControls extends StatelessWidget {
  const VideoCardControls({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final scope = VideoCardHoldScope.maybeOf(context);
    if (scope == null) return child;
    return Listener(
      onPointerDown: scope.onControlDown,
      onPointerUp: scope.onSurfaceEnd,
      onPointerCancel: scope.onSurfaceEnd,
      child: child,
    );
  }
}

/// The picture and playback controls own separate hit regions in both the
/// poster and active player. The canvas routes drags, pinches and card holds.
class VideoCardHoldRegion extends StatelessWidget {
  const VideoCardHoldRegion({super.key, required this.child});
  final Widget child;

  static const _devices = {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
  };

  @override
  Widget build(BuildContext context) {
    final scope = VideoCardHoldScope.maybeOf(context);
    if (scope == null) return child;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: scope.onSurfaceDown,
      onPointerUp: scope.onSurfaceEnd,
      onPointerCancel: scope.onSurfaceEnd,
      // Claim a drag or hold so its release cannot also play the recording.
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: {
          PanGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<PanGestureRecognizer>(
                () => PanGestureRecognizer(supportedDevices: _devices),
                (pan) => pan.onStart = (_) {},
              ),
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                  duration: canvasCardHoldDelay,
                  supportedDevices: _devices,
                ),
                (hold) => hold.onLongPressStart = (_) {},
              ),
        },
        child: child,
      ),
    );
  }
}
