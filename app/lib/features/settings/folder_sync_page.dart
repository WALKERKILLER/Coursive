import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api.dart';
import '../../core/format.dart';
import '../../core/android_bridge.dart';
import '../../core/app_state.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import 'settings_common.dart';
import 'webdav_page.dart' show WebDavAccountFields;

/// Course-scoped portable library carried by WebDAV or a shared folder.
/// Contract: docs/specs/0023-course-folder-sync.md.
class FolderSyncPage extends StatefulWidget {
  const FolderSyncPage({super.key, this.api});
  final ApiCall? api;
  @override
  State<FolderSyncPage> createState() => _FolderSyncPageState();
}

class _FolderSyncPageState extends State<FolderSyncPage> {
  Map<String, dynamic> _status = {}, _courses = {};
  final Set<String> _selected = {};
  final _url = TextEditingController(),
      _user = TextEditingController(),
      _pass = TextEditingController(),
      _folder = TextEditingController();
  bool _busy = false, _media = true, _video = false, _auto = true;
  bool _loaded = false;
  String _localFolder = '';
  Map<String, dynamic> _bridge = {};
  String? _error;
  Timer? _poll;
  ApiCall get _call => widget.api ?? context.read<AppState>().api.call;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    _folder.dispose();
    super.dispose();
  }

  Map<String, dynamic> _settings() => {
    'kind': 'folder',
    if (_localFolder.isNotEmpty) ...{
      'local_folder': _localFolder,
      ..._bridge,
    } else ...{
      'url': _url.text.trim(),
      'user': _user.text.trim(),
      if (_pass.text.isNotEmpty) 'password': _pass.text,
      'folder': _folder.text.trim(),
    },
    'course_ids': _selected.toList()..sort(),
    'media': _media,
    'video': _video,
    'auto': _auto,
  };

  Future<void> _load() async {
    try {
      final s = Map<String, dynamic>.from(
        await _call('GET', '/api/sync') as Map,
      );
      Map<String, dynamic>? bridge;
      String? restoreError;
      if (!_loaded &&
          defaultTargetPlatform == TargetPlatform.android &&
          '${s['local_folder'] ?? ''}'.startsWith('content:')) {
        try {
          bridge = await AndroidBridge.syncFolderBridge(
            s['local_folder'] as String,
          );
        } catch (e) {
          restoreError = '$e';
        }
      }
      if (!mounted) return;
      // The page polls while it is open; rebuild only when the daemon actually
      // reported something new so idle polling does not repaint the form.
      if (_status.isNotEmpty && jsonEncode(s) == jsonEncode(_status)) return;
      setState(() {
        _status = s;
        if (!_loaded) {
          _loaded = true;
          _error = restoreError;
          _localFolder = '${s['local_folder'] ?? ''}';
          if (bridge != null) _bridge = bridge;
          _url.text = '${s['url'] ?? ''}';
          _user.text = '${s['user'] ?? ''}';
          _folder.text = '${s['folder'] ?? ''}';
          _media = s['configured'] != true || s['media'] == true;
          _video = s['kind'] == 'folder' && s['configured'] == true &&
              (s['video'] as bool? ?? _media);
          _auto = s['configured'] != true || s['auto'] == true;
          if (s['kind'] == 'folder') {
            _selected.addAll((s['course_ids'] as List? ?? []).cast<String>());
          }
        }
      });
      if (_courses.isEmpty && _selected.isNotEmpty && restoreError == null) {
        await _preview();
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Map? _usage;
  int _previewRequest = 0;

  Future<Map<String, dynamic>> _preview() async {
    final request = ++_previewRequest;
    final p = Map<String, dynamic>.from(
      await _call('POST', '/api/sync/folder/preview', _settings()) as Map,
    );
    if (mounted && request == _previewRequest) {
      setState(() {
        _usage = p;
        _courses = Map<String, dynamic>.from(p['courses'] as Map? ?? {});
      });
    }
    return p;
  }

  Future<void> _refreshCourses() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _preview();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A stored password is reused when the field is left empty, so only a first
  /// connection has to type it.
  bool get _ready => _localFolder.isNotEmpty
      ? _selected.isNotEmpty &&
            (!_localFolder.startsWith('content:') || _bridge.isNotEmpty)
      : _url.text.trim().length > 8 &&
            _user.text.trim().isNotEmpty &&
            (_pass.text.isNotEmpty ||
                (_status['has_password'] == true &&
                    _status['kind'] == 'folder')) &&
            _selected.isNotEmpty;

  Future<void> _chooseLocalFolder() async {
    try {
      Map<String, dynamic> bridge = {};
      String? folder;
      if (defaultTargetPlatform == TargetPlatform.android) {
        final chosen = await AndroidBridge.pickSyncFolder(
          _status['local_folder'] as String?,
        );
        if (chosen == null) return;
        bridge = chosen;
        folder = '${chosen['local_folder']}';
      } else {
        folder = await getDirectoryPath();
      }
      if (folder == null || !mounted) return;
      setState(() {
        _localFolder = folder!;
        _bridge = bridge;
        _error = null;
      });
      await _refreshCourses();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  String _mediaSummary(bool audio, bool video) => [
    audio ? l10n.folderAudioIncluded : l10n.folderAudioExcluded,
    video ? l10n.folderVideoIncluded : l10n.folderVideoExcluded,
  ].join('、');

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final preview = await _preview();
      if (!mounted) return;
      final mb = ((preview['bytes'] as num? ?? 0) / 1000000).toStringAsFixed(1);
      final remoteMb = ((preview['incoming_bytes'] as num? ?? 0) / 1000000)
          .toStringAsFixed(1);
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(l10n.folderSyncConfirmTitle),
          content: Text(
            '${l10n.folderSyncSelected(_selected.length)}\n\n'
            '${l10n.folderSyncPreview(preview['files'] ?? 0, mb, preview['incoming_files'] ?? 0, remoteMb)}\n\n'
            '${l10n.folderSyncPrivacy(_mediaSummary(_media, _video))}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(l10n.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(l10n.folderSyncConfirm),
            ),
          ],
        ),
      );
      if (ok != true) return;
      await _call('PUT', '/api/sync', _settings());
      _pass.clear();
      await _call('POST', '/api/sync/run');
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run() async {
    try {
      if (_status['kind'] == 'folder') await _call('POST', '/api/sync/run');
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _conflicts() async {
    try {
      final rows = await _call('GET', '/api/sync/folder/conflicts') as List;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(l10n.folderSyncConflicts),
          content: SizedBox(
            width: 620,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (rows.isEmpty) Text(l10n.folderSyncNoConflicts),
                  for (final row in rows)
                    ListTile(
                      title: Text('${row['path']}'),
                      subtitle: Text('${row['bytes']} B'),
                      onTap: () => _inspectConflict(
                        Map<String, dynamic>.from(row as Map),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(l10n.commonClose),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _inspectConflict(Map<String, dynamic> row) async {
    try {
      final detail =
          await _call('GET', '/api/sync/folder/conflicts/${row['id']}') as Map;
      if (!mounted) return;
      final action = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(l10n.folderSyncOtherCopy),
          content: SizedBox(
            width: 650,
            child: SingleChildScrollView(
              child: SelectableText(
                '${detail['body'] ?? l10n.folderSyncBinaryCopy}',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(l10n.folderSyncLater),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, 'keep'),
              child: Text(l10n.folderSyncKeepCurrent),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, 'restore'),
              child: Text(l10n.folderSyncUseThis),
            ),
          ],
        ),
      );
      if (action != null) {
        await _call('POST', '/api/sync/folder/conflicts/${row['id']}/resolve', {
          'action': action,
          'expected_hash': detail['current_hash'],
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final on = _status['configured'] == true && _status['kind'] == 'folder';
    // Runs and results of whole-library WebDAV sync belong to its own page.
    final last = on
        ? Map<String, dynamic>.from(_status['last'] as Map? ?? {})
        : <String, dynamic>{};
    final running = on && _status['running'] == true;
    final host = Uri.tryParse('${_status['url'] ?? ''}')?.host ?? '';
    if (!_loaded) {
      return SettingsSubpage(
        title: l10n.folderSyncTitle,
        children: [
          if (_error == null)
            const LinearProgressIndicator()
          else ...[
            Text(_error!),
            TextButton(onPressed: _load, child: Text(l10n.commonRetry)),
          ],
        ],
      );
    }
    return SettingsSubpage(
      title: l10n.folderSyncTitle,
      children: [
        IntegrationHeader(
          mark: Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: BorderRadius.circular(Corners.lg),
            ),
            child: Icon(
              Icons.folder_copy_outlined,
              size: 30,
              color: cs.onPrimaryContainer,
            ),
          ),
          title: l10n.folderSyncTitle,
          on: on,
          status: on && '${_status['local_folder'] ?? ''}'.isNotEmpty
              ? l10n.folderSyncLocalConnected
              : on && host.isNotEmpty
              ? l10n.webdavConnectedTo(host)
              : l10n.commonNotSet,
          body: on
              ? [
                  if ((_status['local_folder'] as String? ?? '').isNotEmpty)
                    _status['local_folder']
                  else
                    '${_status['url'] ?? ''}/${_status['folder'] ?? ''}',
                  _mediaSummary(_status['media'] == true, (_status['video'] ?? _status['media']) == true),
                ].join(' · ')
              : l10n.folderSyncBody,
        ),
        ListTile(
          leading: const Icon(Icons.folder_shared_outlined),
          title: Text(l10n.folderSyncLocalFolder),
          subtitle: Text(
            _localFolder.isEmpty ? l10n.folderSyncLocalHint : _localFolder,
          ),
          onTap: _busy ? null : _chooseLocalFolder,
          trailing: _localFolder.isEmpty
              ? null
              : TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _localFolder = '';
                          _bridge = {};
                          _error = null;
                        }),
                  child: Text(l10n.folderSyncUseWebDav),
                ),
        ),
        if (_localFolder.isEmpty)
          SettingsGroup(
            title: l10n.folderSyncAccount,
            icon: Icons.dns_outlined,
            children: [
              const SizedBox(height: Space.xs),
              WebDavAccountFields(
                url: _url,
                user: _user,
                password: _pass,
                folder: _folder,
                urlHint: l10n.folderSyncAccountHint,
                hasSavedPassword: on && _status['has_password'] == true,
                onChanged: () => setState(() => _error = null),
              ),
            ],
          ),
        SettingsGroup(
          title: l10n.folderSyncCourses,
          icon: Icons.menu_book_outlined,
          children: [
            if (_courses.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.sm),
                child: Text(
                  l10n.folderSyncNoCourses,
                  style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            if (_usage case final usage? when usage['local_video_bytes'] is num)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.folderLocalSpace),
                subtitle: Text(
                  l10n.folderSpaceBreakdown(
                    fmtBytes(usage['local_document_bytes'] as num? ?? 0),
                    fmtBytes(usage['local_video_bytes'] as num),
                    fmtBytes(usage['local_audio_bytes'] as num? ?? 0),
                  ),
                ),
              ),
            for (final entry in _courses.entries)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${entry.value}'),
                value: _selected.contains(entry.key),
                onChanged: _busy
                    ? null
                    : (v) {
                        setState(() {
                          if (v == true) {
                            _selected.add(entry.key);
                          } else {
                            _selected.remove(entry.key);
                          }
                        });
                        unawaited(_refreshCourses());
                      },
              ),
            const SizedBox(height: Space.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed:
                    _busy || (_localFolder.isEmpty && _url.text.trim().isEmpty)
                    ? null
                    : _refreshCourses,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(l10n.folderSyncRefresh),
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: l10n.folderSyncOptions,
          icon: Icons.tune_rounded,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.folderSyncVideo),
              subtitle: Text(l10n.folderSyncVideoHint),
              value: _video,
              onChanged: _busy ? null : (v) => setState(() => _video = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.folderSyncAudio),
              value: _media,
              onChanged: _busy ? null : (v) => setState(() => _media = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.commonAutoSync),
              subtitle: Text(l10n.folderSyncAutoHint),
              value: _auto,
              onChanged: _busy ? null : (v) => setState(() => _auto = v),
            ),
          ],
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: Space.md),
            child: Text(
              _error!,
              style: tt.bodyMedium?.copyWith(color: cs.error),
            ),
          ),
        if (last['error'] != null && '${last['error']}'.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: Space.md),
            child: Text(
              '${last['error']}',
              style: tt.bodyMedium?.copyWith(color: cs.error),
            ),
          ),
        if (running)
          const Padding(
            padding: EdgeInsets.only(top: Space.md),
            child: LinearProgressIndicator(),
          )
        else if (last['at'] != null)
          Padding(
            padding: const EdgeInsets.only(top: Space.md),
            child: Text(
              l10n.folderSyncLastRun(
                last['uploaded'] ?? 0,
                last['downloaded'] ?? 0,
                last['conflicts'] ?? 0,
              ),
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        const SizedBox(height: Space.lg),
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            FilledButton.icon(
              onPressed: _busy || !_ready ? null : _connect,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : const Icon(Icons.cloud_done_outlined),
              label: Text(l10n.folderSyncConnect),
            ),
            OutlinedButton.icon(
              onPressed: _busy || running || !on ? null : _run,
              icon: const Icon(Icons.sync_rounded),
              label: Text(l10n.folderSyncCheck),
            ),
            TextButton.icon(
              onPressed: _conflicts,
              icon: const Icon(Icons.call_split_rounded),
              label: Text(l10n.folderSyncConflicts),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.xs, Space.lg, Space.xs, 0),
          child: Text(
            l10n.webdavPrivacy,
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}
