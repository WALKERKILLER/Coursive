import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/core/mobile_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'iPad starts the embedded daemon and opens the returned local library',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(MobilePlatform.iosChannel, (
        MethodCall call,
      ) async {
        calls.add(call.method);
        if (call.method == 'stop') return null;
        return {
          'port': 41523,
          'token': 'test-instance',
          'library': '/Documents/Coursive',
          'data': '/Application Support/coursive',
          'version': 'test',
        };
      });
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(MobilePlatform.iosChannel, null);
      });
      final daemon = DaemonService();
      await daemon.start();
      await daemon.ready;
      expect(daemon.baseUrl, 'http://127.0.0.1:41523');
      expect(daemon.token, 'test-instance');
      expect(daemon.libraryRoot, '/Documents/Coursive');
      expect(daemon.state, DaemonState.ready);
      daemon.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['start', 'stop']);
    },
  );
}
