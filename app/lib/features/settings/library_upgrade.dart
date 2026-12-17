import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/android_bridge.dart';
import '../../core/app_state.dart';
import '../../l10n/l10n.dart';

String _stage(Object? stage) => switch (stage) {
  'files' => l10n.upgradeFiles,
  'canvases' => l10n.upgradeBoards,
  'verifying' || 'verified' || 'verify' => l10n.upgradeVerify,
  'quiescing' || 'draining' => l10n.upgradeQuiesce,
  'inventory' => l10n.upgradeInspect,
  'rolled_back' => l10n.upgradeFailed,
  _ => l10n.upgradeOpening,
};

class LibraryProgress extends StatelessWidget {
  const LibraryProgress({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final status = app.upgrade;
    final total = status['total'] as int? ?? 0;
    final done = status['done'] as int? ?? 0;
    final error = status['error'];
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _stage(status['stage']),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 12),
        if (error == null) ...[
          LinearProgressIndicator(value: total == 0 ? null : done / total),
          if (total > 0) Text('$done / $total'),
        ] else ...[
          SelectableText('$error'),
          if (status['state'] == 'failed')
            TextButton(
              onPressed: () async {
                try {
                  await app.api.importLibrary('');
                } catch (e) {
                  if (context.mounted) _notice(context, e);
                }
              },
              child: Text(l10n.upgradeRetry),
            ),
        ],
      ],
    );
    if (compact) return body;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: body,
          ),
        ),
      ),
    );
  }
}

void _notice(BuildContext context, Object e) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));

class LibraryUpgradeActions extends StatefulWidget {
  const LibraryUpgradeActions({super.key, this.onboarding = false});
  final bool onboarding;
  @override
  State<LibraryUpgradeActions> createState() => _LibraryUpgradeActionsState();
}

class _LibraryUpgradeActionsState extends State<LibraryUpgradeActions> {
  bool _working = false;
  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(title),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _run({bool clean = false}) async {
    if (_working) return;
    setState(() => _working = true);
    final app = context.read<AppState>();
    final client = app.api;
    String? staged;
    var started = false;
    try {
      if (clean) {
        if (await _confirm(l10n.upgradeClean, l10n.upgradeDeletePrompt)) {
          await client.cleanupLibraryBackup();
        }
        return;
      }
      String? source;
      if (Platform.isAndroid) {
        app.setImporting(true);
        source = staged = await AndroidBridge.pickLegacyLibrary();
      } else {
        source = await getDirectoryPath(confirmButtonText: l10n.upgradeImport);
      }
      if (source == null || !mounted) return;
      final report = await client.preflightLibrary(source);
      if (!mounted || app.api != client) return;
      if (!await _confirm(
        l10n.upgradeImport,
        '${l10n.upgradeItemCount(report['files'])}\n\n${l10n.upgradeConfirm}',
      )) {
        return;
      }
      if (!mounted || app.api != client) return;
      final op = await client.importLibrary(source);
      started = true;
      if (staged != null) {
        while (true) {
          await Future<void>.delayed(const Duration(seconds: 1));
          final state = await app.api.upgradeStatus();
          if (state['operationId'] != op['operationId'] ||
              state['state'] == 'active' ||
              state['state'] == 'failed') {
            break;
          }
        }
        started = false;
      }
    } catch (e) {
      if (mounted) _notice(context, e);
    } finally {
      if (Platform.isAndroid && !clean) {
        app.setImporting(false);
        if (staged != null && !started) {
          await AndroidBridge.releaseLegacyLibrary(staged);
        }
      }
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState?>();
    if (app == null || !app.connected || Platform.isIOS) {
      return const SizedBox.shrink();
    }
    final status = app.upgrade;
    final running = status['state'] == 'upgrading' || app.frozen;
    final busy = _working || running || status['state'] == 'cleaning';
    final action = TextButton.icon(
      icon: const Icon(Icons.drive_folder_upload_outlined),
      label: Text(_working ? l10n.upgradeInspect : l10n.upgradeImport),
      onPressed: busy ? null : _run,
    );
    if (widget.onboarding && !running && status['error'] == null) return action;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          action,
          if (running || status['error'] != null)
            const LibraryProgress(compact: true),
          if (status['backup'] == true && !widget.onboarding)
            TextButton.icon(
              icon: const Icon(Icons.delete_outline),
              label: Text(l10n.upgradeClean),
              onPressed: busy ? null : () => _run(clean: true),
            ),
        ],
      ),
    );
  }
}
