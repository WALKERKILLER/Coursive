import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/widgets.dart';

import 'mobile_platform.dart';

export 'package:desktop_drop/desktop_drop.dart' show DropItemFile, DesktopDrop;

/// iPad imports through the system document picker.
class PlatformDropTarget extends StatelessWidget {
  const PlatformDropTarget({
    super.key,
    required this.child,
    this.enable = true,
    this.onDragDone,
    this.onDragEntered,
    this.onDragExited,
  });

  final Widget child;
  final bool enable;
  final OnDragDoneCallback? onDragDone;
  final OnDragCallback<DropEventDetails>? onDragEntered, onDragExited;

  @override
  Widget build(BuildContext context) => MobilePlatform.embedded
      ? child
      : DropTarget(
          enable: enable,
          onDragDone: onDragDone,
          onDragEntered: onDragEntered,
          onDragExited: onDragExited,
          child: child,
        );
}
