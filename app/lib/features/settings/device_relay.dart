import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api.dart';
import '../../core/contracts.g.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/states.dart';
import 'settings_common.dart';

const _guide = 'https://github.com/WALKERKILLER/Coursive/blob/dev/docs/tutorials/self-hosted-relay.md';

String? _problem(String code) => switch (code) {
  'no-key' => l10n.devicesRelayNeedsKey,
  'key' => l10n.devicesRelayRefused,
  'address' => l10n.devicesRelayBadAddress,
  'not-a-relay' => l10n.devicesRelayUnknown,
  'unreachable' => l10n.devicesRelayUnreachable,
  _ => null,
};

String _explain(Object error) =>
    (error is ApiError && error.message.startsWith('relay: ') ? _problem(error.message.substring(7)) : null) ??
    errorText(error);

/// The relay through which devices on other networks reach this computer.
class DeviceRelay extends StatelessWidget {
  const DeviceRelay({super.key, required this.call, required this.relay, required this.changed});
  final ApiCall call;
  final Relay? relay;
  final void Function(Devices devices) changed;

  Future<void> _set(BuildContext context) async {
    final devices = await showDialog<Devices>(
      context: context,
      builder: (_) => _RelayDialog(call: call, saved: relay?.url ?? ''),
    );
    if (devices != null && context.mounted) changed(devices);
  }

  Future<void> _stop(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.devicesRelayStopTitle),
        content: Text(l10n.devicesRelayStopBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(l10n.devicesRelayStop)),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final devices = Devices.fromJson(await call('DELETE', '/api/devices/relay') as Map);
      if (context.mounted) changed(devices);
    } catch (e) {
      if (context.mounted) showToast(context, errorText(e), kind: ToastKind.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.6);
    final relay = this.relay;
    return SettingsGroup(
      title: l10n.devicesRelay,
      icon: Icons.public_rounded,
      children: [
        if (relay == null)
          Text(l10n.devicesRelayIntro, style: muted)
        else ...[
          SelectableText(relay.url),
          const SizedBox(height: Space.xs),
          switch (relay.state) {
            'ready' => Text(l10n.devicesRelayReady, style: muted),
            'failed' => Text(_problem(relay.problem) ?? l10n.commonConnectionFailed, style: TextStyle(color: cs.error)),
            _ => Text(l10n.commonConnecting, style: muted),
          },
        ],
        const SizedBox(height: Space.md),
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            OutlinedButton(
              onPressed: () => _set(context),
              child: Text(relay == null ? l10n.devicesRelayUse : l10n.devicesRelayChange),
            ),
            if (relay == null)
              TextButton(
                onPressed: () => launchUrl(Uri.parse(_guide), mode: LaunchMode.externalApplication),
                child: Text(l10n.devicesRelayGuide),
              )
            else
              TextButton(onPressed: () => _stop(context), child: Text(l10n.devicesRelayStop)),
          ],
        ),
      ],
    );
  }
}

/// Asks for the relay and stays open until this computer has connected to it.
class _RelayDialog extends StatefulWidget {
  const _RelayDialog({required this.call, required this.saved});
  final ApiCall call;
  final String saved;

  @override
  State<_RelayDialog> createState() => _RelayDialogState();
}

class _RelayDialogState extends State<_RelayDialog> {
  late final _url = TextEditingController(text: widget.saved);
  final _key = TextEditingController();
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_busy || _url.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final devices = Devices.fromJson(
        await widget.call('PUT', '/api/devices/relay', UseRelay(url: _url.text.trim(), key: _key.text.trim()).toJson())
            as Map,
      );
      if (mounted) Navigator.pop(context, devices);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(l10n.devicesRelayUse),
    content: SizedBox(
      width: 384,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _url,
            autofocus: true,
            autocorrect: false,
            enabled: !_busy,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(labelText: l10n.devicesRelayAddress, hintText: 'https://relay.example.com'),
          ),
          const SizedBox(height: Space.md),
          TextField(
            controller: _key,
            autocorrect: false,
            enableSuggestions: false,
            obscureText: true,
            enabled: !_busy,
            onSubmitted: (_) => _connect(),
            decoration: InputDecoration(
              labelText: l10n.devicesRelayKey,
              helperText: widget.saved.isEmpty ? l10n.devicesRelayKeyHint : l10n.devicesRelayKeyKeep,
              helperMaxLines: 2,
            ),
          ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: Space.md),
              child: Text(_explain(error), style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel)),
      FilledButton(
        onPressed: _busy ? null : _connect,
        child: Text(_busy ? l10n.commonConnecting : l10n.devicesConnect),
      ),
    ],
  );
}
