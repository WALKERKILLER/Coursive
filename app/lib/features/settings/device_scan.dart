import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:qr_code_scanner_plus/qr_code_scanner_plus.dart';

import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';

/// Reads a pairing code with the camera. Frames stay in the camera view.
class DeviceScan extends StatefulWidget {
  const DeviceScan({super.key});

  static bool get available =>
      !kIsWeb && const {TargetPlatform.android, TargetPlatform.iOS}.contains(defaultTargetPlatform);

  static Future<String?> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<String>(builder: (_) => const DeviceScan()));

  /// Whether [code] can pair a device, so other codes in view are passed over.
  static bool pairs(String? code) =>
      code != null && (code.startsWith('coursive://pair?') || code.startsWith('{') && code.contains('tls_pin'));

  @override
  State<DeviceScan> createState() => _DeviceScanState();
}

class _DeviceScanState extends State<DeviceScan> {
  final _view = GlobalKey(debugLabel: 'pairing code');
  StreamSubscription<Barcode>? _codes;
  bool _denied = false, _other = false;

  void _created(QRViewController controller) {
    _codes = controller.scannedDataStream.listen((barcode) {
      if (!mounted) return;
      if (DeviceScan.pairs(barcode.code)) {
        unawaited(_codes?.cancel());
        Navigator.pop(context, barcode.code);
      } else if (!_other) {
        setState(() => _other = true);
      }
    });
  }

  @override
  void dispose() {
    unawaited(_codes?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(l10n.devicesScan)),
    body: Column(
      children: [
        Expanded(
          child: _denied
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(Space.xl),
                    child: Text(l10n.devicesCameraDenied, textAlign: TextAlign.center),
                  ),
                )
              : QRView(
                  key: _view,
                  onQRViewCreated: _created,
                  formatsAllowed: const [BarcodeFormat.qrcode],
                  onPermissionSet: (_, granted) {
                    if (mounted && !granted) setState(() => _denied = true);
                  },
                  overlay: QrScannerOverlayShape(
                    borderColor: Theme.of(context).colorScheme.primary,
                    borderRadius: Corners.lg,
                    borderWidth: 6,
                    cutOutSize: (MediaQuery.sizeOf(context).shortestSide * 0.7).clamp(200, 360).toDouble(),
                  ),
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(Space.xl),
            child: Text(_other ? l10n.devicesOtherCode : l10n.devicesScanHint, textAlign: TextAlign.center),
          ),
        ),
      ],
    ),
  );
}
