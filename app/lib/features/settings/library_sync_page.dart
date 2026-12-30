import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api.dart';
import '../../core/app_state.dart';
import '../../core/format.dart';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';

import '../../core/android_bridge.dart';
import '../../core/mobile_platform.dart';
import '../../theme/tokens.dart';
import '../../widgets/states.dart';
import 'devices_page.dart';
import 'settings_common.dart';
import 'sync_switch.dart';
import '../../l10n/l10n.dart';

// Sync between devices through a WebDAV folder.
// Contract: docs/specs/0014-data-sync-and-backup.md

Map<String, dynamic> _map(Object? v) => v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};

class _Preset {
  const _Preset(this.name, this.url, this.hint, {this.userLabel, this.passLabel});
  final String name, url, hint;
  final String? userLabel, passLabel;
}

final _presets = [
  _Preset(
    l10n.webdavJianguoyun,
    'https://dav.jianguoyun.com/dav/',
    l10n.webdavJianguoyunHint,
    userLabel: l10n.webdavJianguoyunUser,
  ),
  _Preset('Nextcloud', 'https://', l10n.webdavNextcloudHint),
  _Preset('AList', 'http://', l10n.webdavAlistHint, passLabel: l10n.commonPassword),
  _Preset(l10n.commonOther, 'https://', l10n.webdavOtherHint, passLabel: l10n.commonPassword),
];

/// One line for the sync status, also used by the settings tile.
String webdavSummary(Map<String, dynamic> st) {
  if (st['configured'] != true) return l10n.webdavSubtitle;
  if (_map(st['switching'])['state'] == 'checking') return l10n.commonConnecting;
  if (st['running'] == true) return l10n.commonSyncing;
  final last = _map(st['last']);
  final err = '${last['error'] ?? ''}';
  if (err.isNotEmpty) return errorText(ApiError(0, err), fallback: l10n.syncCheckConnection);
  if (last['phase'] == 'waiting') return l10n.syncWaitingObjects;
  final host = st['peer'] != null
      ? '${st['peer_name'] ?? ''}'
      : st['kind'] == 'folder'
      ? '${st['local_folder'] ?? ''}'
      : Uri.tryParse('${st['url'] ?? ''}')?.host ?? '';
  final at = (last['at'] as num?)?.toInt() ?? 0;
  final when = at == 0
      ? l10n.webdavNeverSynced
      : l10n.webdavSyncedAgo(fmtRelative(DateTime.fromMillisecondsSinceEpoch(at)));
  return '$host · $when${st['auto'] == true ? l10n.commonAutoSuffix : ''}';
}

/// Both sync modes edit the same remote account. The page owns its values
/// and decides which of them to send when saving.
class WebDavAccountFields extends StatefulWidget {
  const WebDavAccountFields({
    super.key,
    required this.url,
    required this.user,
    required this.password,
    required this.folder,
    required this.hasSavedPassword,
    required this.onChanged,
    this.urlHint,
    this.userLabel,
    this.passwordLabel,
  });
  final TextEditingController url, user, password, folder;
  final bool hasSavedPassword;
  final VoidCallback onChanged;
  final String? urlHint, userLabel, passwordLabel;

  @override
  State<WebDavAccountFields> createState() => _WebDavAccountFieldsState();
}

class _WebDavAccountFieldsState extends State<WebDavAccountFields> {
  bool _obscure = true;

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    TextInputType? keyboard,
    bool isPassword = false,
  }) {
    return TextField(
      controller: controller,
      keyboardType: keyboard,
      obscureText: isPassword && _obscure,
      autocorrect: false,
      enableSuggestions: !isPassword,
      onChanged: (_) => widget.onChanged(),
      decoration: InputDecoration(
        labelText: label,
        helperText: hint,
        border: const OutlineInputBorder(),
        suffixIcon: isPassword
            ? IconButton(
                tooltip: _obscure ? l10n.commonShow : l10n.commonHide,
                icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                onPressed: () => setState(() => _obscure = !_obscure),
              )
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Space.md,
    children: [
      _field(widget.url, l10n.webdavServer, hint: widget.urlHint, keyboard: TextInputType.url),
      _field(widget.user, widget.userLabel ?? l10n.webdavAccount),
      _field(
        widget.password,
        widget.passwordLabel ?? l10n.webdavAppPassword,
        isPassword: true,
        hint: widget.hasSavedPassword ? l10n.webdavKeepPassword : l10n.webdavPasswordSealed,
      ),
      _field(widget.folder, l10n.webdavFolder, hint: l10n.webdavFolderHelper),
    ],
  );
}

class LibrarySyncPage extends StatefulWidget {
  const LibrarySyncPage({super.key, this.api, this.events});

  /// For tests; default to the app's daemon connection.
  final ApiCall? api;
  final Stream<Map<String, dynamic>>? events;

  @override
  State<LibrarySyncPage> createState() => _LibrarySyncPageState();
}

class _LibrarySyncPageState extends State<LibrarySyncPage> {
  Map<String, dynamic>? _status;
  final _progress = ValueNotifier<Map<String, Object?>>(const {});
  Map<String, dynamic>? get _st => _status;
  set _st(Map<String, dynamic>? status) {
    _status = status;
    _progress.value = _map(status?['progress']);
  }

  Object? _error;
  String? _formError;
  bool _busy = false, _editing = false, _auto = true, _media = false;
  String _method = 'webdav';
  bool get _useFolder => _method == 'folder';
  bool get _cloud => _method == 'cloud';
  int? _switchGeneration;
  int _attempt = 0;

  void _openDevices() => Navigator.of(context)
      .push(
        MaterialPageRoute<void>(
          builder: (_) => DevicesPage(api: widget.api, events: widget.events),
        ),
      )
      .then((_) => _load());

  Future<void> _cancelSwitch() async {
    final generation = _switchGeneration;
    if (generation == null) return;
    try {
      final status = _map(await _call('PUT', '/api/sync', {'cancel_switch': generation}));
      if (!mounted || _switchGeneration != generation) return;
      if (_map(status['switching'])['state'] != 'cancelled') return;
      _attempt++;
      setState(() {
        _switchGeneration = null;
        _busy = false;
        _st = status;
      });
    } catch (error) {
      if (mounted) setState(() => _formError = errorText(error));
    }
  }

  Future<Map<String, dynamic>?> _switch(int attempt, Map<String, dynamic> settings) => switchSync(
    _call,
    settings,
    active: () => mounted && attempt == _attempt,
    confirm: (message) => confirmJoin(context, message),
    checking: (generation) {
      if (mounted) setState(() => _switchGeneration = generation);
    },
  );

  String _localFolder = '';
  Map<String, dynamic> _bridge = {};
  Future<void> _pickFolder() async {
    try {
      final Map<String, dynamic>? picked;
      if (MobilePlatform.embedded) {
        picked = await MobilePlatform.pickFolder();
      } else if (defaultTargetPlatform == TargetPlatform.android) {
        picked = await AndroidBridge.pickSyncFolder(_st?['local_folder'] as String?);
      } else {
        final dir = await getDirectoryPath();
        picked = dir == null ? null : {'local_folder': dir};
      }
      final selected = picked;
      if (mounted && selected != null) {
        setState(() {
          _bridge = selected;
          _localFolder = _bridge['local_folder'] as String;
          _formError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _formError = errorText(e));
    }
  }

  int _preset = 0;
  final _pin = TextEditingController();
  final _url = TextEditingController(text: _presets.first.url);
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _folder = TextEditingController(text: 'Coursive');
  StreamSubscription? _sub;

  ApiCall get _call => widget.api ?? context.read<AppState>().api.call;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = (widget.events ?? context.read<AppState>().events).listen((e) {
      if (!mounted) return;
      switch (e['type']) {
        case 'sync_progress':
          if (_st?['running'] != true) {
            setState(() => _st = {...?_st, 'running': true, 'progress': e['data']});
          } else {
            _progress.value = _map(e['data']);
          }
        case 'sync_done' || 'sync_changed' || DaemonEvent.resync:
          _load();
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _progress.dispose();
    for (final c in [_url, _user, _pass, _folder, _pin]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final st = _map(await _call('GET', '/api/sync'));
      if (st['folderVersion'] != null && st['folderVersion'] != 5) {
        throw FormatException(l10n.upgradeFailed);
      }
      if (mounted) {
        setState(() {
          _st = st;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<bool> _do(String method, String path, [Object? body]) async {
    setState(() => _busy = true);
    try {
      final st = _map(await _call(method, path, body));
      if (mounted) setState(() => _st = st);
      return true;
    } catch (e) {
      if (mounted) showToast(context, errorText(e), kind: ToastKind.error);
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _edit() {
    final st = _st ?? {};
    final url = '${st['url'] ?? ''}';
    setState(() {
      _editing = true;
      _formError = null;
      _url.text = url;
      _pin.text = '${st['tls_pin'] ?? ''}';
      _user.text = '${st['user'] ?? ''}';
      _pass.clear();
      _folder.text = '${st['folder'] ?? 'Coursive'}';
      _auto = st['auto'] == true;
      _media = st['video'] == true;
      _method = '${st['kind'] ?? 'webdav'}';
      _localFolder = '${st['local_folder'] ?? ''}';
      _bridge = {};
      final i = _presets.indexWhere((p) => p.url.length > 8 && url.startsWith(p.url));
      _preset = i < 0 ? _presets.length - 1 : i;
    });
  }

  Future<void> _save() async {
    final previous = _st;
    final attempt = ++_attempt;
    setState(() {
      _busy = true;
      _formError = null;
    });
    final keepPass =
        (previous?['kind'] ?? 'webdav') == _method &&
        previous?['has_password'] == true &&
        _url.text.trim() == previous?['url'] &&
        _user.text.trim() == previous?['user'] &&
        _pass.text.isEmpty;
    try {
      if (_useFolder && _localFolder.startsWith('content:') && _bridge.isEmpty) {
        final grant = await AndroidBridge.syncFolderBridge(_localFolder);
        if (grant == null) throw StateError(l10n.syncSelectFolder);
        _bridge = grant;
      }
      final st = await _switch(attempt, {
        'kind': _method,
        if (_useFolder) ...{
          'local_folder': _localFolder,
          ..._bridge,
        } else ...{
          'url': _url.text.trim(),
          if (_cloud) 'tls_pin': _pin.text.trim(),
          'user': _user.text.trim(),
          if (!keepPass) 'password': _pass.text,
          'folder': _folder.text.trim(),
        },
        'auto': _auto,
        'video': _media,
      });
      if (st == null || !mounted) return;
      _pass.clear();
      // A changed destination needs its initial exchange.
      final first =
          previous?['configured'] != true ||
          (previous?['kind'] ?? 'webdav') != (st['kind'] ?? 'webdav') ||
          previous?['local_folder'] != st['local_folder'] ||
          previous?['url'] != st['url'] ||
          previous?['folder'] != st['folder'] ||
          previous?['user'] != st['user'];
      setState(() {
        _st = st;
        _editing = false;
      });
      if (first) unawaited(_do('POST', '/api/sync/run'));
    } catch (e) {
      if (mounted && attempt == _attempt) setState(() => _formError = errorText(e));
    } finally {
      if (mounted && attempt == _attempt) {
        setState(() {
          _busy = false;
          _switchGeneration = null;
        });
      }
    }
  }

  Future<void> _disconnect() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l10n.webdavStopTitle),
        content: Text(l10n.webdavStopBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(l10n.webdavStop)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final attempt = ++_attempt;
    setState(() => _busy = true);
    try {
      final st = await _switch(attempt, {'kind': 'off'});
      if (mounted && st != null) setState(() => _st = st);
    } catch (error) {
      if (mounted) showToast(context, errorText(error), kind: ToastKind.error);
    } finally {
      if (mounted && attempt == _attempt) {
        setState(() {
          _busy = false;
          _switchGeneration = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = _st;
    if (st == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.webdavTitle)),
        body: _error != null ? ErrorState(error: _error!, onRetry: _load) : const CenteredLoader(),
      );
    }
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final on = st['configured'] == true;
    final host = st['peer'] != null
        ? '${st['peer_name'] ?? ''}'
        : st['kind'] == 'folder'
        ? '${st['local_folder'] ?? ''}'
        : Uri.tryParse('${st['url'] ?? ''}')?.host ?? '';
    return SettingsSubpage(
      title: l10n.webdavTitle,
      children: [
        IntegrationHeader(
          mark: Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(Corners.lg)),
            child: Icon(Icons.cloud_sync_rounded, size: 30, color: cs.onPrimaryContainer),
          ),
          on: on,
          status: on ? l10n.webdavConnectedTo(host) : l10n.commonNotSet,
          body: l10n.webdavBody,
        ),
        SettingsGroup(
          title: l10n.devicesTitle,
          icon: Icons.devices_rounded,
          padding: const EdgeInsets.symmetric(vertical: Space.sm),
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: Space.xl),
              title: Text(l10n.devicesPairTile),
              subtitle: Text(l10n.devicesPairHint),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _busy ? null : _openDevices,
            ),
          ],
        ),
        if (!on || _editing) _form(context, on) else ..._connected(context, st),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.xs, Space.lg, Space.xs, 0),
          child: Text(
            _useFolder ? l10n.folderSyncPrivacy : l10n.webdavPrivacy,
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ),
      ],
    );
  }

  Widget _form(BuildContext context, bool on) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final preset = _presets[_preset];
    final hasPass =
        (_st?['kind'] ?? 'webdav') == _method &&
        _st?['has_password'] == true &&
        _st?['url'] == _url.text.trim() &&
        _st?['user'] == _user.text.trim();
    final ready = _useFolder
        ? _localFolder.isNotEmpty
        : (Uri.tryParse(_url.text.trim())?.host.isNotEmpty == true &&
              (!_cloud && _preset == _presets.length - 1 ||
                  (_user.text.trim().isNotEmpty && (_pass.text.isNotEmpty || hasPass))));
    return SettingsGroup(
      title: on ? l10n.webdavEditAccount : l10n.webdavConnect,
      children: [
        const SizedBox(height: Space.xs),
        SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'folder', label: Text(l10n.syncFolder)),
            const ButtonSegment(value: 'webdav', label: Text('WebDAV')),
            ButtonSegment(value: 'cloud', label: Text(l10n.syncCloud)),
          ],
          selected: {_method},
          onSelectionChanged: _busy
              ? null
              : (v) => setState(() {
                  _pass.clear();
                  _method = v.single;
                  _formError = null;
                  if (!_useFolder && _method != (_st?['kind'] ?? 'webdav')) {
                    _url.clear();
                    _user.clear();
                    _folder.clear();
                  }
                }),
        ),
        if (_useFolder)
          ListTile(
            leading: const Icon(Icons.folder_open),
            title: Text(l10n.syncSelectFolder),
            subtitle: _localFolder.isEmpty ? null : Text(_localFolder),
            onTap: _busy ? null : _pickFolder,
          )
        else ...[
          if (_cloud)
            _Notice(icon: Icons.cloud_outlined, text: l10n.syncCloudDescription)
          else ...[
            Wrap(
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                for (final (i, p) in _presets.indexed)
                  ChoiceChip(
                    label: Text(p.name),
                    selected: _preset == i,
                    onSelected: _busy
                        ? null
                        : (_) => setState(() {
                            _preset = i;
                            _url.text = p.url;
                            _formError = null;
                          }),
                  ),
              ],
            ),
            const SizedBox(height: Space.md),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, size: 18, color: cs.onSurfaceVariant),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: Text(preset.hint, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                ),
              ],
            ),
            const SizedBox(height: Space.lg),
          ],
          WebDavAccountFields(
            url: _url,
            user: _user,
            password: _pass,
            folder: _folder,
            userLabel: _cloud ? l10n.webdavAccount : preset.userLabel,
            passwordLabel: _cloud ? l10n.syncCloudToken : preset.passLabel,
            hasSavedPassword: on && hasPass,
            onChanged: () => setState(() => _formError = null),
          ),
          const SizedBox(height: Space.sm),
        ],
        if (_cloud)
          TextField(
            controller: _pin,
            decoration: InputDecoration(labelText: l10n.syncPin),
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.commonAutoSync),
          subtitle: Text(l10n.webdavAutoHint),
          value: _auto,
          onChanged: _busy ? null : (v) => setState(() => _auto = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.webdavMedia),
          subtitle: Text(l10n.webdavMediaHint),
          value: _media,
          onChanged: _busy ? null : (v) => setState(() => _media = v),
        ),
        if (_formError != null)
          Padding(
            padding: const EdgeInsets.only(top: Space.sm),
            child: Text(_formError!, style: tt.bodyMedium?.copyWith(color: cs.error)),
          ),
        const SizedBox(height: Space.lg),
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            FilledButton.icon(
              onPressed: _busy || !ready ? null : _save,
              icon: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5))
                  : const Icon(Icons.cloud_done_outlined),
              label: Text(_busy ? l10n.commonConnecting : (on ? l10n.commonSave : l10n.webdavConnectAndSync)),
            ),
            if (_switchGeneration != null)
              TextButton(onPressed: _cancelSwitch, child: Text(l10n.commonCancel))
            else if (on)
              TextButton(
                onPressed: _busy ? null : () => setState(() => _editing = false),
                child: Text(l10n.commonCancel),
              ),
          ],
        ),
      ],
    );
  }

  List<Widget> _connected(BuildContext context, Map<String, dynamic> st) {
    final cs = Theme.of(context).colorScheme;
    final running = st['running'] == true;
    final last = _map(st['last']);
    final errors = jsonList(last['errors']).map((e) => '$e').toList();
    final at = (last['at'] as num?)?.toInt() ?? 0;
    return [
      SettingsGroup(
        title: l10n.commonSync,
        children: [
          if (st['backup_only'] == true) _Notice(icon: Icons.backup_outlined, text: l10n.syncBackupOnly),
          if (st['scope_confirmation_pending'] == true)
            _Notice(icon: Icons.pause_circle_outline, text: l10n.syncConfirmFullScope),
          Text(l10n.syncRecoveryGuide),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.commonAutoSync),
            subtitle: Text(l10n.webdavAutoHint),
            value: st['auto'] == true,
            onChanged: _busy ? null : (v) => _do('POST', '/api/sync/auto', {'auto': v}),
          ),
          const SizedBox(height: Space.sm),
          AnimatedSize(
            duration: Motion.durationOf(context, Motion.medium2),
            curve: Motion.emphasized,
            alignment: Alignment.topCenter,
            child: running
                ? ValueListenableBuilder<Map<String, Object?>>(
                    valueListenable: _progress,
                    builder: (_, progress, _) => _SyncProgress(progress),
                  )
                : at == 0
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(bottom: Space.lg),
                    child: _LastSync(last: last),
                  ),
          ),
          if (!running && errors.isNotEmpty)
            _Notice(
              icon: Icons.error_outline_rounded,
              text: l10n.webdavErrors(errors.length, l10n.syncCheckConnection),
              error: true,
            ),
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              FilledButton.icon(
                onPressed: running || _busy ? null : () => _do('POST', '/api/sync/run'),
                icon: const Icon(Icons.sync_rounded),
                label: Text(at == 0 ? l10n.commonStartSync : l10n.commonSyncNow),
              ),
            ],
          ),
        ],
      ),
      SettingsGroup(
        title: l10n.webdavAccount,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.dns_outlined),
            title: Text(
              st['peer'] != null
                  ? '${st['peer_name'] ?? ''}'
                  : st['kind'] == 'folder'
                  ? l10n.syncFolder
                  : st['kind'] == 'cloud'
                  ? l10n.syncCloud
                  : '${st['user'] ?? ''}',
            ),
            subtitle: Text(
              st['peer'] != null
                  ? l10n.devicesTitle
                  : st['kind'] == 'folder'
                  ? '${st['local_folder']}'
                  : '${st['url'] ?? ''}${st['folder'] ?? ''}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.movie_outlined),
            title: Text(l10n.webdavMediaTitle),
            subtitle: Text(st['video'] == true ? l10n.webdavMediaOn : l10n.webdavMediaOff),
          ),
          const SizedBox(height: Space.sm),
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              // A paired device has no address or account to edit.
              if (st['peer'] == null) OutlinedButton(onPressed: _busy ? null : _edit, child: Text(l10n.commonModify)),
              TextButton(
                onPressed: _busy ? null : _disconnect,
                style: TextButton.styleFrom(foregroundColor: cs.error),
                child: Text(l10n.webdavStop),
              ),
            ],
          ),
        ],
      ),
    ];
  }
}

class _LastSync extends StatelessWidget {
  const _LastSync({required this.last});
  final Map<String, dynamic> last;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    int n(String k) => (last[k] as num?)?.toInt() ?? 0;
    final error = '${last['error'] ?? ''}';
    final at = DateTime.fromMillisecondsSinceEpoch(n('at'));
    final counts = [
      if (n('uploaded') > 0) l10n.syncUploaded(n('uploaded')),
      if (n('downloaded') > 0) l10n.commonDownloadSize(n('downloaded')),
      if (n('deleted') > 0) l10n.syncDeleted(n('deleted')),
      if (n('bytes') > 0) fmtBytes(n('bytes')),
    ];
    final partial = last['partial'] == true;
    final text = switch (last['phase']) {
      'waiting' => l10n.syncWaitingObjects,
      'indexing' => l10n.syncIndexingChanges,
      'complete' => [l10n.syncRoundComplete, ...counts].join(' · '),
      _ => partial ? l10n.syncNotFinished : (counts.isEmpty ? l10n.syncInSync : counts.join(' · ')),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          error.isEmpty && !partial
              ? Icons.check_circle_outline_rounded
              : (partial ? Icons.pause_circle_outline_rounded : Icons.error_outline_rounded),
          size: 20,
          color: error.isEmpty && !partial ? cs.primary : (partial ? cs.tertiary : cs.error),
        ),
        const SizedBox(width: Space.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.commonLastSynced(fmtRelative(at)), style: tt.bodyMedium),
              Text(
                error.isNotEmpty ? errorText(ApiError(0, error), fallback: l10n.syncCheckConnection) : text,
                style: tt.bodySmall?.copyWith(
                  color: error.isEmpty ? cs.onSurfaceVariant : (partial ? cs.tertiary : cs.error),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SyncProgress extends StatelessWidget {
  const _SyncProgress(this.progress);

  final Map<String, Object?> progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    int count(Object? value) => value is num && value.isFinite ? value.toInt() : 0;
    final done = count(progress['done']);
    final total = count(progress['total']);
    final phase = switch (progress['phase']) {
      'installed' => l10n.syncInstallingVerified,
      'indexing' => l10n.syncIndexingChanges,
      'waiting' => l10n.syncWaitingObjects,
      _ => '${progress['step'] ?? l10n.webdavSyncing}',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LinearProgressIndicator(
            value: total > 0 ? (done / total).clamp(0, 1) : null,
            borderRadius: BorderRadius.circular(Corners.full),
          ),
          const SizedBox(height: Space.sm),
          Text(
            [
              phase,
              if (total > 0) '$done / $total',
              if (progress['bytes'] case final num bytes when bytes.isFinite && bytes > 0) fmtBytes(bytes),
            ].join(' · '),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, this.error = false});
  final IconData icon;
  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.md),
      child: Material(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(Corners.lg),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.sm, Space.md),
          child: Row(
            children: [
              Icon(icon, size: 20, color: error ? cs.error : cs.tertiary),
              const SizedBox(width: Space.md),
              Expanded(child: Text(text, style: tt.bodyMedium)),
            ],
          ),
        ),
      ),
    );
  }
}
