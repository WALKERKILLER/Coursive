import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api.dart';
import '../../core/app_state.dart';
import '../../core/contracts.g.dart';
import '../../core/format.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/states.dart';
import 'device_invite.dart';
import 'device_relay.dart';
import 'device_scan.dart';
import 'settings_common.dart';
import 'sync_switch.dart';

// The learner's devices: pairing, what each one may do, and its state.
// Contract: docs/specs/0060-device-links.md

/// Asks before the library of another device replaces this one's.
Future<bool> confirmJoin(BuildContext context, String message) async =>
    context.mounted &&
    await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l10n.syncAdopt),
            content: Text(message),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l10n.commonCancel)),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(l10n.syncAdopt)),
            ],
          ),
        ) ==
        true;

class DevicesPage extends StatefulWidget {
  const DevicesPage({super.key, this.api, this.events, this.scan});

  /// For tests; default to the app's daemon connection and the camera.
  final ApiCall? api;
  final Stream<Map<String, dynamic>>? events;
  final Future<String?> Function(BuildContext context)? scan;

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  final _devices = ValueNotifier<Devices?>(null);
  Map<String, dynamic> _sync = {};

  /// How many changed items wait for the offline device this one syncs with.
  int _unsent = 0;

  /// Who still uses the token that devices shared before pairing existed.
  SharedToken? _old;
  Object? _error;
  bool _busy = false;

  /// The device whose library is being joined, and the latest attempt.
  String? _joining;
  int _attempt = 0;

  /// Set while this page waits for the other device to accept.
  bool _expecting = false;
  StreamSubscription<Map<String, dynamic>>? _events;

  ApiCall get _call => widget.api ?? context.read<AppState>().api.call;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _events = (widget.events ?? context.read<AppState>().events).listen((event) {
      if (!mounted) return;
      switch (event['type']) {
        case 'devices_changed' || 'sync_changed' || 'sync_done' || DaemonEvent.resync:
          unawaited(_load());
        case 'sync_progress':
          setState(() => _sync = {..._sync, 'running': true, 'progress': event['data']});
      }
    });
  }

  @override
  void dispose() {
    _attempt++;
    unawaited(_events?.cancel());
    _devices.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final (devices, sync) = await (_call('GET', '/api/devices'), _call('GET', '/api/sync')).wait;
      if (!mounted) return;
      _show(Devices.fromJson(devices as Map), (sync as Map).cast());
      unawaited(_countUnsent());
      unawaited(_loadOld());
    } on ParallelWaitError<Object?, (AsyncError?, AsyncError?)> catch (e) {
      final error = e.errors.$1?.error ?? e.errors.$2?.error;
      if (mounted) setState(() => _error = error);
    }
  }

  Future<void> _countUnsent() async {
    var items = 0;
    if (_devices.value!.paired.any((d) => d.id == _sync['peer'] && d.state == 'offline')) {
      try {
        items = Unsent.fromJson(await _call('GET', '/api/sync/unsent') as Map).items;
      } on Object {
        // The page still says that the device is offline.
      }
    }
    if (mounted && items != _unsent) setState(() => _unsent = items);
  }

  Future<void> _loadOld() async {
    SharedToken? old;
    if (_sync['embedded'] == true) {
      try {
        old = SharedToken.fromJson(await _call('GET', '/api/devices/shared-token') as Map);
      } on Object {
        return;
      }
    }
    if (mounted) setState(() => _old = old);
  }

  Future<void> _retireOld() async {
    final names = [for (final client in _old!.clients) _oldName(client)];
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(l10n.devicesOldRetireTitle),
        content: Text(
          names.isEmpty
              ? l10n.devicesOldRetireBody
              : l10n.devicesOldRetireNamed(names.join(l10n.localeName == 'zh' ? '、' : ', ')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(l10n.devicesOldRetire)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final old = SharedToken.fromJson(await _call('DELETE', '/api/devices/shared-token') as Map);
      if (!mounted) return;
      setState(() => _old = old);
      showToast(context, l10n.devicesOldRetired);
    } catch (e) {
      if (mounted) showToast(context, errorText(e), kind: ToastKind.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _show(Devices devices, [Map<String, dynamic>? sync]) {
    setState(() {
      _devices.value = devices;
      _sync = sync ?? _sync;
      _error = null;
    });
    final joining = devices.joining;
    if (_expecting && joining != null && joining.state != 'connecting' && joining.state != 'waiting') {
      _expecting = false;
      final host = devices.paired.where((d) => d.id == joining.id).firstOrNull;
      if (joining.state == 'accepted' && host != null && host.offers.sync) unawaited(_syncWith(host));
    }
  }

  /// Runs one request that answers with the devices.
  Future<bool> _do(String method, String path, [Object? body]) async {
    setState(() => _busy = true);
    try {
      final devices = Devices.fromJson(await _call(method, path, body) as Map);
      if (mounted) _show(devices);
      return true;
    } catch (e) {
      if (mounted) showToast(context, errorText(e), kind: ToastKind.error);
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _use(String? code) async {
    final text = code?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    // Codes from versions before devices had their own identity.
    if (text.startsWith('{')) return _connect({'kind': 'cloud', 'pair': text, 'auto': true}, '');
    _expecting = true;
    if (!await _do('POST', '/api/devices/join', JoinDevice(link: text).toJson())) _expecting = false;
  }

  Future<void> _enter() async {
    var code = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.syncJoin),
        content: TextField(
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          minLines: 1,
          maxLines: 4,
          decoration: InputDecoration(helperText: l10n.devicesEnterHint, helperMaxLines: 3),
          onChanged: (value) => code = value,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(l10n.devicesConnect)),
        ],
      ),
    );
    if (ok == true) await _use(code);
  }

  Future<void> _invite() => showDialog<void>(
    context: context,
    builder: (_) => DeviceInviteDialog(
      call: _call,
      devices: _devices,
      answer: (id, {required accept, required share}) => _answer(id, accept: accept, share: share),
    ),
  );

  Future<bool> _answer(String id, {required bool accept, bool share = false}) => _do(
    'POST',
    '/api/devices/requests/$id',
    AnswerDevice(
      accept: accept,
      grants: Grants(sync: share, presence: true, approve: false, run: false),
    ).toJson(),
  );

  Future<void> _syncWith(LinkedDevice host) async {
    final current = _sync['embedded'] == true
        ? _devices.value!.self.name
        : '${_sync['peer_name'] ?? _sync['url'] ?? _sync['local_folder'] ?? ''}';
    // The same computer, until now reached with the shared token.
    final same = _sync['tls_pin'] == host.id;
    if (_sync['configured'] == true && !same) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.devicesReplaceTitle(host.name)),
          content: Text(l10n.devicesReplaceBody(current, host.name)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l10n.commonCancel)),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(l10n.devicesReplace)),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    await _connect({'kind': 'cloud', 'peer': host.id, 'auto': true}, host.id);
  }

  Future<void> _connect(Map<String, Object?> settings, String id) async {
    final attempt = ++_attempt;
    setState(() => _joining = id);
    try {
      final status = await switchSync(
        _call,
        settings,
        active: () => mounted && attempt == _attempt,
        confirm: (message) => confirmJoin(context, message),
        patient: true,
      );
      if (status != null && mounted) {
        setState(() => _sync = status);
        await _call('POST', '/api/sync/run');
      }
    } catch (e) {
      if (mounted && attempt == _attempt) showToast(context, errorText(e), kind: ToastKind.error);
    } finally {
      if (mounted && attempt == _attempt) {
        setState(() => _joining = null);
        unawaited(_load());
      }
    }
  }

  Future<void> _remove(LinkedDevice device) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.devicesRemoveTitle(device.name)),
        content: Text(l10n.devicesRemoveBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(l10n.commonRemove)),
        ],
      ),
    );
    if (ok == true && mounted) await _do('DELETE', '/api/devices/${device.id}');
  }

  @override
  Widget build(BuildContext context) {
    final devices = _devices.value;
    if (devices == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.devicesTitle)),
        body: _error != null ? ErrorState(error: _error!, onRetry: _load) : const CenteredLoader(),
      );
    }
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final camera = widget.scan != null || DeviceScan.available;
    return SettingsSubpage(
      title: l10n.devicesTitle,
      children: [
        Text(l10n.devicesIntro, style: muted?.copyWith(height: 1.6)),
        const SizedBox(height: Space.sm),
        Text(l10n.devicesSelf(devices.self.name), style: muted),
        const SizedBox(height: Space.lg),
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            if (devices.canInvite)
              FilledButton.icon(
                onPressed: _busy ? null : _invite,
                icon: const Icon(Icons.qr_code_2_rounded),
                label: Text(l10n.devicesAdd),
              ),
            if (camera)
              FilledButton.icon(
                onPressed: _busy ? null : () async => _use(await (widget.scan ?? DeviceScan.open)(context)),
                icon: const Icon(Icons.qr_code_scanner_rounded),
                label: Text(l10n.devicesScan),
              ),
            OutlinedButton.icon(
              onPressed: _busy ? null : _enter,
              icon: const Icon(Icons.keyboard_rounded),
              label: Text(l10n.syncJoin),
            ),
          ],
        ),
        if (devices.joining case final joining? when joining.state != 'accepted')
          _JoinNotice(
            joining: joining,
            close: () {
              _expecting = false;
              unawaited(_do('DELETE', '/api/devices/join'));
            },
          ),
        if (_joining == '') _Working(text: l10n.commonConnecting),
        for (final request in devices.requests)
          Padding(
            padding: const EdgeInsets.only(top: Space.lg),
            child: Material(
              color: theme.colorScheme.surfaceContainerHigh,
              borderRadius: Corners.all(Corners.xl),
              child: Padding(
                padding: const EdgeInsets.all(Space.xl),
                child: DeviceRequest(
                  device: request,
                  answer: ({required accept, required share}) => _answer(request.id, accept: accept, share: share),
                ),
              ),
            ),
          ),
        if (devices.paired.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: Space.xl),
            child: Text(devices.canInvite ? l10n.devicesNoneComputer : l10n.devicesNonePhone, style: muted),
          )
        else
          SettingsGroup(
            title: l10n.devicesPaired,
            icon: Icons.devices_rounded,
            padding: const EdgeInsets.symmetric(vertical: Space.sm),
            children: [
              for (final device in devices.paired)
                _DeviceTile(
                  key: ValueKey(device.id),
                  device: device,
                  sync: _sync,
                  unsent: _unsent,
                  canShare: devices.canInvite && _sync['peer'] != device.id,
                  canRun: devices.canInvite,
                  joining: _joining == device.id,
                  enabled: !_busy,
                  syncNow: () => _syncWith(device),
                  retry: () => _call('POST', '/api/sync/run').ignore(),
                  claim: () => _do('POST', '/api/devices/claim'),
                  allow: ({sync, presence, approve, run}) => _do(
                    'PATCH',
                    '/api/devices/${device.id}',
                    Grants(
                      sync: sync ?? device.grants.sync,
                      presence: presence ?? device.grants.presence,
                      approve: approve ?? device.grants.approve,
                      run: run ?? device.grants.run,
                    ).toJson(),
                  ),
                  remove: () => _remove(device),
                ),
            ],
          ),
        if (devices.canInvite) DeviceRelay(call: _call, relay: devices.relay, changed: _show),
        if (_old case final old? when old.active)
          SettingsGroup(
            title: l10n.devicesOldTitle,
            icon: Icons.history_rounded,
            children: [
              Text(l10n.devicesOldBody, style: muted?.copyWith(height: 1.6)),
              const SizedBox(height: Space.md),
              if (old.clients.isEmpty)
                Text(l10n.devicesOldNone(_ago(old.since)))
              else
                for (final client in old.clients)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: Space.xs),
                    child: Text(l10n.devicesOldSeen(_oldName(client), _ago(client.lastSeen))),
                  ),
              const SizedBox(height: Space.md),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton(onPressed: _busy ? null : _retireOld, child: Text(l10n.devicesOldRetire)),
              ),
            ],
          ),
      ],
    );
  }
}

String _ago(int at) => fmtRelative(DateTime.fromMillisecondsSinceEpoch(at));

String _oldName(TokenClient client) => switch (client) {
  TokenClient(:final name) when name.isNotEmpty => name,
  TokenClient(address: '127.0.0.1' || '::1') => l10n.devicesOldUsb,
  _ => client.address,
};

class _Working extends StatelessWidget {
  const _Working({required this.text, this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Space.lg),
    child: Row(
      children: [
        const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
        const SizedBox(width: Space.md),
        Expanded(child: Text(text)),
        ?action,
      ],
    ),
  );
}

/// What became of the code this device used.
class _JoinNotice extends StatelessWidget {
  const _JoinNotice({required this.joining, required this.close});
  final Joining joining;
  final VoidCallback close;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return switch (joining.state) {
      'connecting' => _Working(
        text: l10n.commonConnecting,
        action: TextButton(onPressed: close, child: Text(l10n.commonCancel)),
      ),
      'waiting' => _Working(
        text: l10n.devicesWaiting,
        action: TextButton(onPressed: close, child: Text(l10n.commonCancel)),
      ),
      _ => Padding(
        padding: const EdgeInsets.only(top: Space.lg),
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, size: 20, color: cs.error),
            const SizedBox(width: Space.md),
            Expanded(
              child: Text(
                joining.state == 'declined' ? l10n.devicesDeclined : errorText(ApiError(0, joining.error)),
                style: TextStyle(color: cs.error),
              ),
            ),
            TextButton(onPressed: close, child: Text(l10n.commonClose)),
          ],
        ),
      ),
    };
  }
}

IconData deviceIcon(String platform) => switch (platform) {
  'android' => Icons.phone_android_rounded,
  'ios' => Icons.tablet_mac_rounded,
  'darwin' => Icons.laptop_mac_rounded,
  _ => Icons.computer_rounded,
};

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({
    super.key,
    required this.device,
    required this.sync,
    required this.unsent,
    required this.canShare,
    required this.canRun,
    required this.joining,
    required this.enabled,
    required this.syncNow,
    required this.retry,
    required this.claim,
    required this.allow,
    required this.remove,
  });

  final LinkedDevice device;
  final Map<String, dynamic> sync;
  final int unsent;

  /// Whether this computer can be the one that [device] syncs with.
  final bool canShare;

  /// Whether this computer can work for [device].
  final bool canRun;
  final bool joining, enabled;
  final VoidCallback syncNow, retry, claim, remove;
  final void Function({bool? sync, bool? presence, bool? approve, bool? run}) allow;

  /// One state, whether it needs attention, and at most one action for it.
  (String, bool, (String, VoidCallback)?) _state() {
    if (joining) return (l10n.devicesJoining, false, null);
    if (device.state == 'removed') return (l10n.devicesRemovedHere, true, null);
    if (device.state == 'replaced') return (l10n.devicesCopied, true, (l10n.devicesUseCopy, claim));
    final last = _ago(device.lastSeen);
    final seen = l10n.devicesOffline(last);
    final online = device.state == 'online';
    if (sync['peer'] == device.id) {
      final result = (sync['last'] as Map?) ?? const {};
      if (sync['running'] == true) {
        final progress = (sync['progress'] as Map?) ?? const {};
        final left = (progress['total'] as num? ?? 0).toInt() - (progress['done'] as num? ?? 0).toInt();
        return (left > 0 ? l10n.devicesSyncingLeft(left) : l10n.commonSyncing, false, null);
      }
      if (!online) return (unsent > 0 ? l10n.devicesOfflineUnsent(unsent, last) : seen, false, null);
      final error = '${result['error'] ?? ''}';
      if (error.isNotEmpty) return (errorText(ApiError(0, error)), true, (l10n.commonRetry, retry));
      if (result['phase'] == 'waiting' || result['partial'] == true) return (l10n.syncWaitingObjects, false, null);
      final at = (result['at'] as num?)?.toInt() ?? 0;
      if (at == 0) return (l10n.commonSyncing, false, null);
      return (l10n.devicesUpToDate(fmtRelative(DateTime.fromMillisecondsSinceEpoch(at))), false, null);
    }
    if (device.offers.sync) return (l10n.devicesNotJoined, false, (l10n.devicesJoin, syncNow));
    if (!online) return (seen, false, null);
    return (device.grants.sync ? l10n.devicesShared : l10n.devicesNotShared, false, null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final (state, attention, action) = _state();
    final small = theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final online = device.state == 'online';
    return ExpansionTile(
      shape: const Border(),
      collapsedShape: const Border(),
      tilePadding: const EdgeInsets.symmetric(horizontal: Space.xl),
      childrenPadding: const EdgeInsets.fromLTRB(Space.xl, 0, Space.xl, Space.lg),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      leading: Icon(deviceIcon(device.platform), color: attention ? cs.error : cs.primary),
      title: Text(device.name.isEmpty ? l10n.devicesUnnamed : device.name, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(state, style: attention ? TextStyle(color: cs.error) : null),
          if (action case (final label, final run))
            Padding(
              padding: const EdgeInsets.only(top: Space.sm),
              child: FilledButton.tonal(onPressed: enabled ? run : null, child: Text(label)),
            ),
        ],
      ),
      children: [
        if (canShare)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.devicesShare),
            subtitle: Text(l10n.devicesShareHint),
            value: device.grants.sync,
            onChanged: enabled ? (on) => allow(sync: on) : null,
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.devicesPresence),
          subtitle: Text(l10n.devicesPresenceHint),
          value: device.grants.presence,
          onChanged: enabled ? (on) => allow(presence: on) : null,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.devicesApprove),
          subtitle: Text(l10n.devicesApproveHint),
          value: device.grants.approve,
          onChanged: enabled ? (on) => allow(approve: on) : null,
        ),
        if (canRun)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.devicesRun),
            subtitle: Text(l10n.devicesRunHint),
            value: device.grants.run,
            onChanged: enabled ? (on) => allow(run: on) : null,
          ),
        if (device.addresses.isNotEmpty) Text(l10n.devicesAddresses(device.addresses.join('  ')), style: small),
        if (online && device.relayed) Text(l10n.devicesRelayed, style: small),
        SelectableText(l10n.devicesFingerprint(device.id), style: small),
        const SizedBox(height: Space.sm),
        TextButton.icon(
          onPressed: enabled ? remove : null,
          style: TextButton.styleFrom(foregroundColor: cs.error),
          icon: const Icon(Icons.link_off_rounded),
          label: Text(l10n.devicesRemove),
        ),
      ],
    );
  }
}
