import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

abstract final class MobilePlatform {
  static const iosChannel = MethodChannel('coursive/ios');
  static const _android = MethodChannel('coursive/android');
  static bool get embedded =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  static bool get mobile => embedded || Platform.isAndroid;
  static bool get desktop =>
      !kIsWeb && (Platform.isLinux || Platform.isMacOS || Platform.isWindows);

  static Future<T?> pdfNotes<T>(
    String op,
    String source,
    String output, {
    int? page,
    Map? edit,
    required int requestId,
  }) => (embedded ? iosChannel : _android).invokeMethod<T>('pdfNotes', {
    'op': op,
    'source': source,
    'output': output,
    'page': page,
    'edit': edit,
    'requestId': requestId,
  });

  static Future<void> cancelPDFNotes(int id) =>
      (embedded ? iosChannel : _android).invokeMethod<void>('cancelPDFNotes', {
        'requestId': id,
      });

  static Future<Map<String, dynamic>?> pickFolder() =>
      iosChannel.invokeMapMethod<String, dynamic>('pickSyncFolder');

  static Future<bool> share(String path) async =>
      await iosChannel.invokeMethod<bool>('share', path) ?? false;
}
