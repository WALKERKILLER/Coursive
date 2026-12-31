import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../../core/android_bridge.dart';
import '../../core/api.dart' show errorText;
import '../../core/app_state.dart';
import '../../core/format.dart';
import '../../core/open_path.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/pickers.dart';
import '../../widgets/states.dart';

/// Where new recordings go on this device.
class RecordingFolderTile extends StatefulWidget {
  const RecordingFolderTile({super.key, this.volumes, this.pick = pickDirectory});

  /// Android's storage volumes. Its picker returns no path the daemon can use.
  final Future<List<AndroidVolume>> Function()? volumes;
  final Future<String?> Function(BuildContext context, {String? initial, String? title}) pick;

  @override
  State<RecordingFolderTile> createState() => _RecordingFolderTileState();
}

class _RecordingFolderTileState extends State<RecordingFolderTile> {
  Map<String, dynamic>? _place;
  bool _busy = false;

  String get _folder => '${_place?['folder'] ?? ''}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<AppState>().api.get('/api/locations/recordings') as Map;
      if (mounted) setState(() => _place = r.cast<String, dynamic>());
    } catch (_) {
      // The tile stays disabled until the connection returns.
    }
  }

  Future<void> _save(String folder) async {
    setState(() => _busy = true);
    try {
      final r = await context.read<AppState>().api.put('/api/locations/recordings', {'folder': folder}) as Map;
      if (!mounted) return;
      setState(() => _place = r.cast<String, dynamic>());
      showToast(context, l10n.recordingFolderSaved, kind: ToastKind.success);
    } catch (e) {
      if (mounted) showToast(context, errorText(e), kind: ToastKind.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choose() async {
    final volumes = widget.volumes;
    if (volumes == null) {
      final initial = _folder.isEmpty ? null : p.dirname(_folder);
      final picked = await widget.pick(context, initial: initial, title: l10n.recordingFolderTitle);
      if (picked != null && mounted) await _save(picked);
      return;
    }
    final options = await volumes();
    if (!mounted) return;
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.recordingFolderTitle),
        children: [
          _option(context, '', Icons.library_books_outlined, l10n.recordingFolderLibrary, null),
          for (final v in options)
            _option(
              context,
              v.path,
              v.removable ? Icons.sd_card_outlined : Icons.smartphone_rounded,
              v.name,
              l10n.recordingFolderFree(fmtBytes(v.free)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.xl, Space.md, Space.xl, Space.sm),
            child: Text(l10n.recordingFolderAndroidHint, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
    if (picked != null && mounted) await _save(picked);
  }

  Widget _option(BuildContext context, String path, IconData icon, String title, String? subtitle) {
    final selected = path.isEmpty ? _folder.isEmpty : p.isWithin(path, _folder);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: Space.xl),
      leading: Icon(icon),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: selected ? const Icon(Icons.check_rounded) : null,
      selected: selected,
      onTap: () => Navigator.pop(context, path),
    );
  }

  @override
  Widget build(BuildContext context) {
    final place = _place;
    if (place?['fixed'] == true) return const SizedBox.shrink();
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final missing = place != null && place['available'] != true;
    final enabled = place != null && !_busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.recordingFolderTitle),
          subtitle: Text(place == null ? '' : (_folder.isEmpty ? l10n.recordingFolderLibrary : _folder)),
          trailing: _folder.isNotEmpty && !missing && canOpenFolders
              ? IconButton(
                  tooltip: l10n.commonOpen,
                  onPressed: () => openPath(_folder),
                  icon: const Icon(Icons.open_in_new_rounded),
                )
              : null,
        ),
        if (missing) ...[
          Text(l10n.recordingFolderUnavailable, style: tt.bodySmall?.copyWith(color: cs.error)),
          const SizedBox(height: Space.sm),
        ],
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            FilledButton.tonal(onPressed: enabled ? _choose : null, child: Text(l10n.pickerChooseFolder)),
            if (_folder.isNotEmpty)
              TextButton(onPressed: enabled ? () => _save('') : null, child: Text(l10n.recordingFolderUseLibrary)),
          ],
        ),
        const SizedBox(height: Space.sm),
        Text(l10n.recordingFolderHint, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: Space.md),
      ],
    );
  }
}

/// The volumes this app start gave the workspace.
Future<List<AndroidVolume>> Function()? get deviceVolumes => !Platform.isAndroid
    ? null
    : () async => [
        for (final v in (await AndroidBridge.info())['volumes'] as List? ?? const []) AndroidVolume.from(v as Map),
      ];
