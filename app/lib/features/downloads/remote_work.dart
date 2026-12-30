import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/contracts.g.dart';
import '../../core/format.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/states.dart';

// Work that another device of the same owner runs for this one.
// Contract: docs/specs/0060-device-links.md

/// The kinds that another device can fetch, because their files are synced.
const remoteKinds = {'slides', 'transcript'};

/// The devices that take work from this one and that it can reach by itself.
Future<List<LinkedDevice>> workDevices(ApiCall call) async {
  try {
    final devices = Devices.fromJson(await call('GET', '/api/devices') as Map);
    return [
      for (final d in devices.paired)
        if (d.offers.run && (d.addresses.isNotEmpty || d.relay.isNotEmpty) && d.state != 'removed') d,
    ];
  } catch (_) {
    return const []; // This device can still do the work.
  }
}

Future<void> askForDownloads(ApiCall call, String device, List<String> lectures, Iterable<String> kinds) =>
    call('POST', '/api/devices/work', {
      'device_id': device,
      'capability': 'download.start',
      'args': [
        for (final lecture in lectures)
          for (final kind in kinds) {'lecture_id': lecture, 'kind': kind},
      ],
    });

/// This device's requests, kept up to date while someone listens.
class RemoteWork extends ChangeNotifier {
  RemoteWork(this.call, Stream<Map<String, dynamic>> events) {
    _events = events.listen((event) {
      if (event['type'] case 'device_work' || 'devices_changed' || DaemonEvent.resync) unawaited(refresh());
    });
    unawaited(refresh());
  }

  final ApiCall call;
  late final StreamSubscription<Map<String, dynamic>> _events;
  List<WorkItem> items = const [];
  int _load = 0;
  bool _disposed = false;

  static bool finished(WorkItem w) => const {'done', 'refused', 'failed', 'expired'}.contains(w.state);

  Future<void> refresh() async {
    final load = ++_load;
    try {
      final next = WorkList.fromJson(await call('GET', '/api/devices/work') as Map).work;
      if (_disposed || load != _load) return;
      items = next;
      notifyListeners();
    } catch (_) {
      // The last known list stays. The next event reads it again.
    }
  }

  Future<void> forget([WorkItem? item]) async {
    await call('DELETE', item == null ? '/api/devices/work' : '/api/devices/work/${item.id}');
    await refresh();
  }

  Future<void> retry(WorkItem item) async {
    await askForDownloads(call, item.deviceId, [item.lectureId], [item.kind]);
    await forget(item);
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_events.cancel());
    super.dispose();
  }
}

class RemoteWorkTile extends StatelessWidget {
  const RemoteWorkTile({super.key, required this.item, required this.work});
  final WorkItem item;
  final RemoteWork work;

  String get _device => item.deviceName.isEmpty ? l10n.devicesUnnamed : item.deviceName;

  String get _state {
    final reason = item.reason.isEmpty ? '' : errorText(ApiError(0, item.reason));
    return switch (item.state) {
      'waiting' => l10n.remoteWorkWaiting(_device, fmtUntil(DateTime.fromMillisecondsSinceEpoch(item.expiresAt))),
      'unknown' => l10n.remoteWorkUnknown(_device),
      'accepted' when reason.isNotEmpty => reason,
      'accepted' when item.progress > 0 => l10n.remoteWorkProgress(_device, (item.progress * 100).floor()),
      'accepted' => l10n.remoteWorkRunning(_device),
      'arriving' => l10n.remoteWorkArriving(_device),
      'done' => l10n.remoteWorkDone,
      'expired' => l10n.remoteWorkExpired(_device),
      _ => reason.isEmpty ? l10n.commonFailed : reason,
    };
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final done = item.state == 'done';
    final failed = RemoteWork.finished(item) && !done;
    final (box, ink) = done
        ? (cs.tertiaryContainer, cs.onTertiaryContainer)
        : failed
        ? (cs.errorContainer, cs.onErrorContainer)
        : (cs.secondaryContainer, cs.onSecondaryContainer);
    Future<void> act(Future<void> Function() run) async {
      try {
        await run();
      } catch (e) {
        if (context.mounted) showToast(context, errorText(e), kind: ToastKind.error);
      }
    }

    return Card(
      color: failed ? cs.errorContainer.withValues(alpha: 0.4) : cs.surfaceContainer,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.sm, Space.md),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: box, borderRadius: BorderRadius.circular(Corners.md)),
              child: Icon(
                done
                    ? Icons.download_done_rounded
                    : failed
                    ? Icons.error_outline_rounded
                    : item.kind == 'slides'
                    ? Icons.slideshow_outlined
                    : Icons.subject_rounded,
                color: ink,
              ),
            ),
            const SizedBox(width: Space.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title.isEmpty ? l10n.commonUntitled : item.title,
                    style: tt.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(kindLabels[item.kind] ?? item.kind, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  const SizedBox(height: Space.xs),
                  Text(
                    _state,
                    style: tt.bodySmall?.copyWith(
                      color: failed ? cs.error : cs.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            if (failed)
              IconButton(
                tooltip: l10n.commonRetry,
                onPressed: () => act(() => work.retry(item)),
                icon: const Icon(Icons.refresh_rounded),
              ),
            IconButton(
              tooltip: item.state == 'waiting' ? l10n.commonCancel : l10n.remoteWorkForget,
              onPressed: () => act(() => work.forget(item)),
              icon: Icon(item.state == 'waiting' ? Icons.close_rounded : Icons.playlist_remove_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

/// The list in Downloads. It takes no space without requests.
class RemoteWorkSection extends StatelessWidget {
  const RemoteWorkSection({super.key, required this.work, required this.pad});
  final RemoteWork work;
  final double pad;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: work,
    builder: (context, _) {
      final items = work.items;
      if (items.isEmpty) return const SliverToBoxAdapter();
      final theme = Theme.of(context);
      return SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: ContentWidth(
              child: Padding(
                padding: EdgeInsets.fromLTRB(pad, Space.lg, pad - Space.sm, Space.xs),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${l10n.remoteWorkSection} · ${items.length}',
                        style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ),
                    if (items.any(RemoteWork.finished))
                      TextButton.icon(
                        onPressed: () => unawaited(work.forget().catchError((_) {})),
                        icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                        label: Text(l10n.remoteWorkClear),
                      ),
                  ],
                ),
              ),
            ),
          ),
          SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, i) => ContentWidth(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: pad, vertical: 2),
                child: RemoteWorkTile(key: ValueKey(items[i].id), item: items[i], work: work),
              ),
            ),
          ),
        ],
      );
    },
  );
}
