import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_state.dart';
import '../../core/api.dart';
import '../../core/contracts.g.dart' show LinkedDevice;
import '../../theme/tokens.dart';
import '../../widgets/states.dart';
import '../../l10n/l10n.dart';
import '../downloads/remote_work.dart';
import '../settings/devices_page.dart' show deviceIcon;

final _kinds = [
  ('video', Icons.movie_outlined, l10n.assetVideo, l10n.downloadVideoHint),
  ('slides', Icons.slideshow_outlined, l10n.assetSlides, l10n.downloadSlidesHint),
  ('transcript', Icons.subject_rounded, l10n.assetAsr, l10n.downloadAsrHint),
];

/// Lets the user pick what to fetch for one or more lectures; [kinds]
/// preselects the options (else the last choice).
Future<void> showDownloadSheet(
  BuildContext context,
  List<String> lectureIds, {
  String? title,
  List<String> kinds = const [],
}) async {
  final sp = await SharedPreferences.getInstance();
  if (!context.mounted) return;
  final suggested = kinds.where((k) => _kinds.any((e) => e.$1 == k)).toList();
  final saved = suggested.isNotEmpty ? suggested : sp.getStringList('download.kinds') ?? ['video', 'slides'];
  var deleteVideo = false;
  final api = context.read<AppState>().api;
  final devices = await workDevices(api.call);
  if (!context.mounted) return;
  try {
    final st = await api.get('/api/settings');
    if (st is! Map) throw FormatException(l10n.commonTryAgain);
    deleteVideo = st['transcript.delete_video'] == true;
  } catch (error) {
    // A failed settings read must not suppress the media deletion warning.
    if (context.mounted) showToast(context, errorText(error), kind: ToastKind.error);
    return;
  }
  if (!context.mounted) return;
  final choice = await showModalBottomSheet<(LinkedDevice?, List<String>)>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => DownloadSheet(
      count: lectureIds.length,
      title: title,
      initial: saved.toSet(),
      deleteVideo: deleteVideo,
      devices: devices,
    ),
  );
  if (choice == null || !context.mounted) return;
  final (device, picked) = choice;
  if (picked.isEmpty) return;
  if (device != null) {
    try {
      await askForDownloads(api.call, device.id, lectureIds, picked);
      if (context.mounted) {
        showToast(
          context,
          device.state == 'online' ? l10n.remoteWorkAsked(device.name) : l10n.remoteWorkAskedLater(device.name),
          kind: ToastKind.success,
        );
      }
    } catch (e) {
      if (context.mounted) showToast(context, l10n.downloadQueueFailed(errorText(e)), kind: ToastKind.error);
    }
    return;
  }
  final app = context.read<AppState>();
  await sp.setStringList('download.kinds', picked);
  try {
    final jobs = await app.enqueue(lectureIds, picked);
    if (context.mounted) showToast(context, l10n.downloadQueued(jobs.length), kind: ToastKind.success);
  } catch (e) {
    if (context.mounted) showToast(context, l10n.downloadQueueFailed(errorText(e)), kind: ToastKind.error);
  }
}

/// Starts a transcription here, or lets the learner choose the device if
/// another one takes work.
Future<void> startTranscript(BuildContext context, String lectureId, {required String queued}) async {
  final app = context.read<AppState>();
  final devices = await workDevices(app.api.call);
  if (!context.mounted) return;
  if (devices.isNotEmpty) return showDownloadSheet(context, [lectureId], kinds: ['transcript']);
  await app.enqueue([lectureId], ['transcript']);
  if (context.mounted) showToast(context, queued);
}

@visibleForTesting
class DownloadSheet extends StatefulWidget {
  const DownloadSheet({
    super.key,
    required this.count,
    required this.initial,
    this.title,
    this.deleteVideo = false,
    this.devices = const [],
  });
  final int count;
  final bool deleteVideo;
  final String? title;
  final Set<String> initial;

  /// Other devices that can do this work.
  final List<LinkedDevice> devices;
  @override
  State<DownloadSheet> createState() => _DownloadSheetState();
}

class _DownloadSheetState extends State<DownloadSheet> {
  late final Set<String> _sel = {...widget.initial};

  /// Null is this device.
  LinkedDevice? _device;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final ffmpeg = context.select<AppState, bool>((a) => a.health['ffmpeg'] == true);
    final device = _device;
    // Options that cannot run show as off and are not sent.
    bool offered(String k) => device == null ? k != 'transcript' || ffmpeg : remoteKinds.contains(k);
    final picked = [
      for (final (k, _, _, _) in _kinds)
        if (_sel.contains(k) && offered(k)) k,
    ];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Space.xl, 0, Space.xl, Space.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.count == 1 ? (widget.title ?? l10n.downloadThisLecture) : l10n.downloadLectures(widget.count),
              style: tt.headlineSmall,
            ),
            const SizedBox(height: Space.xs),
            Text(
              device == null ? l10n.downloadSavedToLibrary : l10n.remoteWorkSaved,
              style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            if (widget.devices.isNotEmpty) ...[
              const SizedBox(height: Space.md),
              Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                children: [
                  for (final d in [null, ...widget.devices])
                    ChoiceChip(
                      avatar: Icon(d == null ? Icons.download_for_offline_outlined : deviceIcon(d.platform), size: 18),
                      label: Text(
                        d == null
                            ? l10n.remoteWorkHere
                            : d.state == 'online'
                            ? l10n.remoteWorkOn(d.name)
                            : l10n.remoteWorkOnOffline(d.name),
                      ),
                      showCheckmark: false,
                      selected: d?.id == device?.id,
                      onSelected: (_) => setState(() => _device = d),
                    ),
                ],
              ),
            ],
            const SizedBox(height: Space.lg),
            for (final (k, icon, label, hint) in _kinds)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.xs),
                child: _Option(
                  icon: icon,
                  label: label,
                  hint: switch (k) {
                    'video' when device != null => l10n.remoteWorkNoVideo,
                    'transcript' when device != null => l10n.remoteWorkAsrHint,
                    'transcript' when !ffmpeg => l10n.downloadNeedsFfmpeg,
                    _ => hint,
                  },
                  selected: _sel.contains(k),
                  enabled: offered(k),
                  onTap: () => setState(() => _sel.contains(k) ? _sel.remove(k) : _sel.add(k)),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.xs, Space.xs, Space.xs, 0),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 18, color: cs.onSurfaceVariant),
                  const SizedBox(width: Space.sm),
                  Expanded(
                    child: Text(l10n.downloadNoCourseware, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ),
                ],
              ),
            ),
            AnimatedSize(
              duration: Motion.durationOf(context, Motion.medium2),
              curve: Motion.emphasized,
              alignment: Alignment.topCenter,
              child: widget.deleteVideo && device == null && _sel.contains('transcript') && ffmpeg
                  ? Padding(
                      padding: const EdgeInsets.only(top: Space.sm),
                      child: Row(
                        children: [
                          Icon(Icons.auto_delete_outlined, size: 18, color: cs.tertiary),
                          const SizedBox(width: Space.sm),
                          Expanded(
                            child: Text(
                              _sel.contains('video')
                                  ? l10n.downloadDeleteVideoAfterAsr
                                  : l10n.downloadDeleteLocalVideoAfterAsr,
                              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
            const SizedBox(height: Space.lg),
            FilledButton.icon(
              onPressed: picked.isEmpty ? null : () => Navigator.pop(context, (device, picked)),
              icon: Icon(device == null ? Icons.download_rounded : Icons.send_rounded),
              label: Text(
                picked.isEmpty
                    ? l10n.downloadChooseContent
                    : device == null
                    ? l10n.downloadStart
                    : l10n.remoteWorkAsk(device.name),
              ),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            ),
          ],
        ),
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.icon,
    required this.label,
    required this.hint,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });
  final IconData icon;
  final String label, hint;
  final bool selected, enabled;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final on = selected && enabled;
    return AnimatedContainer(
      duration: Motion.durationOf(context, Motion.medium1),
      curve: Motion.emphasized,
      decoration: BoxDecoration(
        color: on ? cs.secondaryContainer : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(on ? Corners.xl : Corners.lg),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(Corners.lg),
          onTap: enabled ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.md),
            child: Opacity(
              opacity: enabled ? 1 : 0.5,
              child: Row(
                children: [
                  Icon(icon, color: on ? cs.onSecondaryContainer : cs.onSurfaceVariant),
                  const SizedBox(width: Space.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(label, style: tt.titleSmall?.copyWith(color: on ? cs.onSecondaryContainer : cs.onSurface)),
                        Text(
                          hint,
                          style: tt.bodySmall?.copyWith(
                            color: on ? cs.onSecondaryContainer.withValues(alpha: 0.8) : cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedSwitcher(
                    duration: Motion.durationOf(context, Motion.short4),
                    transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                    child: on
                        ? Icon(Icons.check_circle_rounded, key: const ValueKey(1), color: cs.primary)
                        : Icon(Icons.circle_outlined, key: const ValueKey(0), color: cs.outline),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
