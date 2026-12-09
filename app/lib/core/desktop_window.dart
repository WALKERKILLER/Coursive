import 'dart:io';
import 'dart:ui';

import 'package:window_manager/window_manager.dart';

import 'mobile_platform.dart';

export 'package:window_manager/window_manager.dart' show DragToMoveArea, WindowListener;

abstract final class DesktopWindow {
  static Future<void> initialize() async {
    if (!MobilePlatform.desktop) return;
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1320, 860),
        minimumSize: Size(380, 560),
        title: 'Coursive',
        center: true,
      ),
      focus,
    );
  }

  static Future<void> focus() async {
    if (!MobilePlatform.desktop) return;
    await windowManager.show();
    await windowManager.focus();
  }

  static void addListener(WindowListener listener) {
    if (MobilePlatform.desktop) windowManager.addListener(listener);
  }

  static void removeListener(WindowListener listener) {
    if (MobilePlatform.desktop) windowManager.removeListener(listener);
  }

  static Future<void> fullscreen(bool value) async {
    if (MobilePlatform.desktop) await windowManager.setFullScreen(value);
  }

  static Future<void> canvasTitleBar(bool hidden) async {
    if (Platform.isMacOS) {
      await windowManager.setTitleBarStyle(
        hidden ? TitleBarStyle.hidden : TitleBarStyle.normal,
      );
    }
  }
}
