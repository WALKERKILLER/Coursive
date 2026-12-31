import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';

import '../../core/api.dart';
import '../../core/contracts.g.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/states.dart';
import 'settings_common.dart';

/// Shows a code for another device, then that device's request.
class DeviceInviteDialog extends StatefulWidget {
  const DeviceInviteDialog({super.key, required this.call, required this.devices, required this.answer});
  final ApiCall call;
  final ValueListenable<Devices?> devices;
  final Future<bool> Function(String id, {required bool accept, required bool share}) answer;

  @override
  State<DeviceInviteDialog> createState() => _DeviceInviteDialogState();
}

class _DeviceInviteDialogState extends State<DeviceInviteDialog> {
  Invitation? _invitation;
  Object? _error;
  bool _usb = false, _expired = false;
  Timer? _expiry;

  @override
  void initState() {
    super.initState();
    unawaited(_create());
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  Future<void> _create({bool usb = false}) async {
    _expiry?.cancel();
    setState(() {
      _usb = usb;
      _invitation = null;
      _error = null;
      _expired = false;
    });
    try {
      final invitation = Invitation.fromJson(
        await widget.call('POST', '/api/devices/invitations', InviteDevice(usb: usb).toJson()) as Map,
      );
      if (!mounted || _usb != usb) return;
      setState(() => _invitation = invitation);
      final left = DateTime.fromMillisecondsSinceEpoch(invitation.expiresAt).difference(DateTime.now());
      _expiry = Timer(left, () {
        if (mounted) setState(() => _expired = true);
      });
    } catch (e) {
      if (mounted && _usb == usb) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.devices,
    builder: (context, devices, _) {
      final request = devices?.requests.firstOrNull;
      return AlertDialog(
        scrollable: true,
        shape: RoundedSuperellipseBorder(borderRadius: Corners.all(Corners.xl)),
        title: request == null ? Text(l10n.devicesAdd) : null,
        content: SizedBox(
          width: 384,
          child: request == null
              ? _code(context)
              : DeviceRequest(
                  key: ValueKey(request.id),
                  device: request,
                  answer: ({required accept, required share}) async {
                    final done = await widget.answer(request.id, accept: accept, share: share);
                    if (done && context.mounted) Navigator.pop(context);
                    return done;
                  },
                ),
        ),
        actions: request == null
            ? [TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonClose))]
            : null,
      );
    },
  );

  Widget _code(BuildContext context) {
    final invitation = _invitation;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSteps([
          _usb
              ? l10n.devicesInviteUsb
              : widget.devices.value?.relay?.state == 'ready'
              ? l10n.devicesInviteOnline
              : l10n.devicesInviteNetwork,
          l10n.devicesInviteScan,
        ]),
        const SizedBox(height: Space.md),
        Center(
          child: SizedBox.square(
            dimension: 224,
            child: _error != null
                ? Center(child: Text(errorText(_error!), textAlign: TextAlign.center))
                : _expired
                ? Center(
                    child: FilledButton.tonal(
                      onPressed: () => _create(usb: _usb),
                      child: Text(l10n.devicesNewCode),
                    ),
                  )
                : invitation == null
                ? const CenteredLoader()
                : Semantics(
                    label: l10n.devicesCode,
                    child: ColoredBox(
                      color: Colors.white,
                      child: CustomPaint(painter: _CodePainter(invitation.link)),
                    ),
                  ),
          ),
        ),
        const SizedBox(height: Space.md),
        Text(l10n.devicesInviteLife, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: Space.sm),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: Space.sm,
          children: [
            TextButton.icon(
              onPressed: invitation == null || _expired
                  ? null
                  : () async {
                      await Clipboard.setData(ClipboardData(text: invitation.link));
                      if (context.mounted) showToast(context, l10n.commonCopied, kind: ToastKind.success);
                    },
              icon: const Icon(Icons.copy_rounded),
              label: Text(l10n.devicesCopyCode),
            ),
            TextButton.icon(
              onPressed: () => _create(usb: !_usb),
              icon: Icon(_usb ? Icons.wifi_rounded : Icons.usb_rounded),
              label: Text(_usb ? l10n.devicesUseNetwork : l10n.devicesUseUsb),
            ),
          ],
        ),
      ],
    );
  }
}

/// A device that used a code and waits for this computer's owner.
class DeviceRequest extends StatefulWidget {
  const DeviceRequest({super.key, required this.device, required this.answer});
  final Device device;
  final Future<bool> Function({required bool accept, required bool share}) answer;

  @override
  State<DeviceRequest> createState() => _DeviceRequestState();
}

class _DeviceRequestState extends State<DeviceRequest> {
  bool _share = true, _busy = false;

  Future<void> _answer(bool accept) async {
    setState(() => _busy = true);
    await widget.answer(accept: accept, share: _share);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        l10n.devicesRequest(widget.device.name.isEmpty ? l10n.devicesUnnamed : widget.device.name),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: Space.sm),
      Text(l10n.devicesRequestHint),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(l10n.devicesShare),
        subtitle: Text(l10n.devicesShareHint),
        value: _share,
        onChanged: _busy ? null : (on) => setState(() => _share = on),
      ),
      const SizedBox(height: Space.md),
      OverflowBar(
        alignment: MainAxisAlignment.end,
        spacing: Space.sm,
        children: [
          TextButton(onPressed: _busy ? null : () => _answer(false), child: Text(l10n.devicesDecline)),
          FilledButton(onPressed: _busy ? null : () => _answer(true), child: Text(l10n.devicesAccept)),
        ],
      ),
    ],
  );
}

class _CodePainter extends CustomPainter {
  _CodePainter(this.code) : image = QrImage(QrCode.fromData(data: code, errorCorrectLevel: QrErrorCorrectLevel.M));
  final String code;
  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..isAntiAlias = false
      ..color = Colors.black;
    final step = size.shortestSide / (image.moduleCount + 8);
    for (var y = 0; y < image.moduleCount; y++) {
      for (var x = 0; x < image.moduleCount; x++) {
        if (image.isDark(y, x)) canvas.drawRect(Rect.fromLTWH((x + 4) * step, (y + 4) * step, step, step), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_CodePainter oldDelegate) => oldDelegate.code != code;
}
