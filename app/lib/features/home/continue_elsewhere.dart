import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api.dart';
import '../../core/app_state.dart';
import '../../core/contracts.g.dart';
import '../../core/format.dart';
import '../../core/study_reference.dart' show canvasRegionId;
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/states.dart';
import '../library/canvas_navigation.dart';
import '../player/player_page.dart';
import '../settings/devices_page.dart' show deviceIcon;

// Continues what the learner had open on another of their devices.
// Contract: docs/specs/0060-device-links.md

Future<void> _openPlace(BuildContext context, PlaceElsewhere place) async {
  final canvas = place.canvasId, region = place.viewport;
  if (canvas == null) {
    if (place.positionMs > 0) {
      seekOrOpenMs(context, place.lectureId!, place.positionMs);
    } else {
      await Navigator.of(
        context,
        rootNavigator: true,
      ).push(MaterialPageRoute<void>(builder: (_) => PlayerPage(lectureId: place.lectureId!)));
    }
    return;
  }
  final summary = await context.read<AppState>().api.canvasSummary(canvas);
  if (context.mounted) {
    await openCanvasSummary(context, summary, initialCardId: region == null ? null : canvasRegionId(region));
  }
}

class ContinueElsewhere extends StatefulWidget {
  const ContinueElsewhere({super.key, this.api, this.events, this.open = _openPlace});

  /// For tests; default to the app's daemon connection.
  final ApiCall? api;
  final Stream<Map<String, dynamic>>? events;
  final Future<void> Function(BuildContext context, PlaceElsewhere place) open;

  @override
  State<ContinueElsewhere> createState() => _ContinueElsewhereState();
}

class _ContinueElsewhereState extends State<ContinueElsewhere> with WidgetsBindingObserver {
  /// What the learner closed, until that device shows something else.
  static final _closed = <String>{};
  static String _key(PlaceElsewhere p) => '${p.deviceId} ${p.canvasId ?? p.lectureId}';

  List<PlaceElsewhere> _places = const [];
  bool _busy = false;
  int _load = 0;
  StreamSubscription<Map<String, dynamic>>? _events;

  ApiCall get _call => widget.api ?? context.read<AppState>().api.call;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _events = (widget.events ?? context.read<AppState>().events).listen((event) {
      if (event['type'] case 'places_changed' || 'devices_changed' || DaemonEvent.resync) unawaited(_refresh());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Coming back from a canvas makes this device the one used last.
    if (ModalRoute.isCurrentOf(context) ?? true) unawaited(_refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_events?.cancel());
    super.dispose();
  }

  Future<List<PlaceElsewhere>> _read() async =>
      PlacesElsewhere.fromJson(await _call('GET', '/api/devices/places') as Map).places;

  Future<void> _refresh() async {
    final load = ++_load;
    var places = const <PlaceElsewhere>[];
    try {
      places = await _read();
    } catch (_) {
      // An offer that cannot be checked is not worth an error on Home.
    }
    if (mounted && load == _load) setState(() => _places = places);
  }

  /// Reads the place again first, because the other device may have moved on.
  Future<void> _continue(PlaceElsewhere shown) async {
    setState(() => _busy = true);
    try {
      var place = _on(shown.deviceId, await _read()) ?? shown;
      if (!mounted) return;
      if (!place.arrived) {
        final ready = await showDialog<PlaceElsewhere>(
          context: context,
          builder: (_) => _Waiting(place: place, read: _read, call: _call, events: widget.events),
        );
        if (ready == null || !mounted) return;
        place = ready;
      }
      await widget.open(context, place);
    } catch (e) {
      if (mounted) showToast(context, errorText(e), kind: ToastKind.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final place = _places.where((p) => !_closed.contains(_key(p))).firstOrNull;
    return AnimatedSize(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : Motion.medium4,
      curve: Motion.emphasized,
      alignment: Alignment.topCenter,
      child: place == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(bottom: Space.lg),
              child: _PlaceCard(
                place: place,
                busy: _busy,
                onContinue: () => _continue(place),
                onClose: () => setState(() => _closed.add(_key(place))),
              ),
            ),
    );
  }
}

PlaceElsewhere? _on(String device, List<PlaceElsewhere> places) =>
    places.where((p) => p.deviceId == device).firstOrNull;

String _device(PlaceElsewhere p) => p.deviceName.isEmpty ? l10n.devicesUnnamed : p.deviceName;

class _PlaceCard extends StatelessWidget {
  const _PlaceCard({required this.place, required this.busy, required this.onContinue, required this.onClose});
  final PlaceElsewhere place;
  final bool busy;
  final VoidCallback onContinue, onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final ago = fmtRelative(DateTime.now().subtract(Duration(milliseconds: place.ageMs)));
    final text = Row(
      children: [
        Icon(deviceIcon(place.platform), color: cs.primary),
        const SizedBox(width: Space.lg),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                place.title.isEmpty ? l10n.continueUnknown : place.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium,
              ),
              Text(
                l10n.continueFrom(_device(place), ago),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
    final button = FilledButton.tonal(onPressed: busy ? null : onContinue, child: Text(l10n.continueHere));
    final close = IconButton(onPressed: onClose, tooltip: l10n.commonClose, icon: const Icon(Icons.close_rounded));
    return Material(
      color: cs.surfaceContainerHigh,
      borderRadius: Corners.all(Corners.xl),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.xl, Space.md, Space.sm, Space.md),
        child: LayoutBuilder(
          builder: (context, box) => box.maxWidth >= 480
              ? Row(
                  children: [
                    Expanded(child: text),
                    const SizedBox(width: Space.md),
                    button,
                    close,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(
                      children: [
                        Expanded(child: text),
                        close,
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: Space.sm, right: Space.md),
                      child: button,
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Waits for the version that the other device reported, and closes with the
/// place to open.
class _Waiting extends StatefulWidget {
  const _Waiting({required this.place, required this.read, required this.call, this.events});
  final PlaceElsewhere place;
  final Future<List<PlaceElsewhere>> Function() read;
  final ApiCall call;
  final Stream<Map<String, dynamic>>? events;

  @override
  State<_Waiting> createState() => _WaitingState();
}

class _WaitingState extends State<_Waiting> {
  late PlaceElsewhere _place = widget.place;
  late final Timer _poll;
  late final StreamSubscription<Map<String, dynamic>> _events;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    widget.call('POST', '/api/sync/run').ignore();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _check());
    _events = (widget.events ?? context.read<AppState>().events).listen((event) {
      if (event['type'] case 'sync_done' || 'places_changed') unawaited(_check());
    });
  }

  @override
  void dispose() {
    _poll.cancel();
    unawaited(_events.cancel());
    super.dispose();
  }

  Future<void> _check() async {
    if (_reading) return;
    _reading = true;
    try {
      final place = _on(_place.deviceId, await widget.read());
      if (!mounted || place == null) return;
      // Never closes a route that was opened above this dialog.
      if (place.arrived && (ModalRoute.of(context)?.isCurrent ?? false)) {
        Navigator.pop(context, place);
      } else {
        setState(() => _place = place);
      }
    } catch (_) {
      // The next check asks again.
    } finally {
      _reading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final here = _place.title.isNotEmpty;
    return AlertDialog(
      title: Text(l10n.continueWait(_device(_place))),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(here ? l10n.continueWaitBody : l10n.continueWaitNew),
          const SizedBox(height: Space.xl),
          const LinearProgressIndicator(),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel)),
        if (here) FilledButton.tonal(onPressed: () => Navigator.pop(context, _place), child: Text(l10n.continueLocal)),
      ],
    );
  }
}
