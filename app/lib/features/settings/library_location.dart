import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../../core/api.dart' show errorText;
import '../../core/app_state.dart';
import '../../core/daemon_service.dart';
import '../../core/format.dart';
import '../../core/open_path.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/pickers.dart';
import '../../widgets/states.dart';
import '../../widgets/wavy_progress.dart';

/// The daemon counts copied megabytes.
String _copied(Object? megabytes) => fmtBytes((megabytes as num? ?? 0).toInt() << 20);

double? _fraction(Map<String, dynamic> status) {
  final total = (status['total'] as num? ?? 0).toInt(), done = (status['done'] as num? ?? 0).toInt();
  return total > 0 && status['stage'] == 'copying' ? (done / total).clamp(0.0, 1.0) : null;
}

/// Where the library lives on this device, and the way to move it.
class LibraryLocationTile extends StatefulWidget {
  const LibraryLocationTile({super.key, this.pick = pickDirectory});
  final Future<String?> Function(BuildContext context, {String? initial, String? title}) pick;

  @override
  State<LibraryLocationTile> createState() => _LibraryLocationTileState();
}

class _LibraryLocationTileState extends State<LibraryLocationTile> {
  Map<String, dynamic>? _place;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final place = await context.read<AppState>().api.libraryLocation();
      if (mounted) setState(() => _place = place);
    } catch (_) {
      // Moving stays unavailable until the connection returns.
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showToast(context, errorText(e), kind: ToastKind.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _move(String current) async {
    final api = context.read<AppState>().api;
    final folder = await widget.pick(context, initial: p.dirname(current), title: l10n.libraryMovePick);
    if (folder == null || !mounted) return;
    await _run(() async {
      final plan = await api.checkLibraryMove(folder);
      if (!mounted) return;
      final size = fmtBytes(plan['needed'] as num? ?? 0);
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.libraryMoveConfirmTitle),
          content: Text(
            [
              l10n.libraryMoveTo('${plan['folder']}'),
              plan['same_volume'] == true
                  ? l10n.libraryMoveSame(size)
                  : l10n.libraryMoveCopy(size, fmtBytes(plan['free'] as num? ?? 0)),
              l10n.libraryMoveCloud,
            ].join('\n\n'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l10n.commonCancel)),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(l10n.libraryMoveStart)),
          ],
        ),
      );
      if (ok == true) await api.moveLibrary(folder);
    });
  }

  Future<void> _forget() => _run(() async {
    final place = await context.read<AppState>().api.forgetPreviousLibrary();
    if (mounted) setState(() => _place = place);
  });

  @override
  Widget build(BuildContext context) {
    final root = context.watch<DaemonService>().libraryRoot;
    final status = context.watch<AppState>().upgrade;
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final quiet = tt.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final place = _place;
    final active = status['state'] == null || status['state'] == 'active';
    final moving = status['kind'] == 'move' && !active;
    final failed = status['kind'] == 'move' && active && status['error'] != null;
    final previous = '${place?['previous'] ?? ''}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.commonLocation),
          subtitle: Text(root),
          trailing: canOpenFolders
              ? IconButton(
                  tooltip: l10n.commonOpen,
                  onPressed: () => openPath(root),
                  icon: const Icon(Icons.open_in_new_rounded),
                )
              : null,
        ),
        if (place?['fixed'] == true)
          Text(l10n.libraryLocationFixed, style: quiet)
        else if (moving) ...[
          WavyProgress(value: _fraction(status), semanticsLabel: l10n.libraryMoveTitle),
          const SizedBox(height: Space.sm),
          Text(l10n.libraryMoveCopying(_copied(status['done']), _copied(status['total'])), style: quiet),
        ] else
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.tonal(
              onPressed: place == null || _busy || !active ? null : () => _move(root),
              child: Text(l10n.libraryMoveAction),
            ),
          ),
        if (failed) ...[
          const SizedBox(height: Space.sm),
          Text(l10n.libraryMoveFailed, style: tt.bodySmall?.copyWith(color: cs.error)),
        ],
        if (previous.isNotEmpty) ...[
          const SizedBox(height: Space.sm),
          Text(l10n.libraryMovePrevious(previous), style: quiet),
          Wrap(
            spacing: Space.sm,
            children: [
              if (canOpenFolders) TextButton(onPressed: () => openPath(previous), child: Text(l10n.commonOpen)),
              TextButton(onPressed: _busy ? null : _forget, child: Text(l10n.libraryMoveForget)),
            ],
          ),
        ],
        const SizedBox(height: Space.md),
      ],
    );
  }
}

/// Shown over the frozen app while the library changes folders.
class LibraryMovePanel extends StatelessWidget {
  const LibraryMovePanel({super.key, required this.status});
  final Map<String, dynamic> status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final stage = switch (status['stage']) {
      'copying' => l10n.libraryMoveStageCopy,
      'verifying' => l10n.libraryMoveStageVerify,
      'opening' => l10n.upgradeOpening,
      _ => l10n.upgradeQuiesce,
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.drive_file_move_outline, size: 48, color: cs.primary),
        const SizedBox(height: Space.xl),
        Text(
          l10n.libraryMoveTitle,
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall?.copyWith(color: cs.onSurface),
        ),
        const SizedBox(height: Space.sm),
        Text(
          l10n.libraryMoveHint,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: Space.xl),
        WavyProgress(value: _fraction(status), semanticsLabel: stage),
        const SizedBox(height: Space.sm),
        Semantics(
          liveRegion: true,
          child: Text(stage, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ),
      ],
    );
  }
}

/// Shown at start when the chosen library folder is not there.
class LibraryMissingPanel extends StatefulWidget {
  const LibraryMissingPanel({super.key, required this.folder, this.onRetry, this.onDefault});
  final String folder;
  final Future<Object?> Function()? onRetry, onDefault;

  @override
  State<LibraryMissingPanel> createState() => _LibraryMissingPanelState();
}

class _LibraryMissingPanelState extends State<LibraryMissingPanel> {
  bool _busy = false;

  Future<void> _run(Future<Object?> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showToast(context, errorText(e), kind: ToastKind.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _useDefault() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.libraryMissingDefault),
        content: Text(l10n.libraryMissingDefaultBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(l10n.libraryMissingDefault)),
        ],
      ),
    );
    if (ok == true && mounted) await _run(widget.onDefault!);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.folder_off_outlined, size: 48, color: cs.error),
        const SizedBox(height: Space.xl),
        Text(
          l10n.libraryMissingTitle,
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall?.copyWith(color: cs.onSurface),
        ),
        const SizedBox(height: Space.sm),
        SelectableText(
          l10n.libraryMissingBody(widget.folder),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: Space.xl),
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          alignment: WrapAlignment.center,
          children: [
            if (widget.onDefault != null)
              TextButton(onPressed: _busy ? null : _useDefault, child: Text(l10n.libraryMissingDefault)),
            if (widget.onRetry != null)
              FilledButton(onPressed: _busy ? null : () => _run(widget.onRetry!), child: Text(l10n.commonRetry)),
          ],
        ),
      ],
    );
  }
}
