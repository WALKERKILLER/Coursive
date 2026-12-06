import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../l10n/app_localizations.dart';
import 'canvas_start.dart';

/// Surfaces pending requests even when the app started without a canvas.
class ExternalActionInbox with WidgetsBindingObserver {
  ExternalActionInbox(
    this.app,
    this.context, {
    this.navigate = openCanvasSummary,
  }) {
    WidgetsBinding.instance.addObserver(this);
    _events = app.events
        .where((event) => event['type'] == 'desk_action')
        .listen((_) => refresh());
    app.addListener(_connectionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _connectionChanged());
  }

  final Future<void> Function(BuildContext, Map) navigate;
  String? _opening;
  final AppState app;
  final BuildContext context;
  late final StreamSubscription<Map<String, dynamic>> _events;
  bool _closed = false, _connected = false, _loading = false, _again = false;
  String? _shown;
  ScaffoldFeatureController<MaterialBanner, MaterialBannerClosedReason>?
  _banner;

  void _connectionChanged() {
    if (!app.connected) {
      _connected = false;
      return;
    }
    if (!_connected) {
      _connected = true;
      unawaited(refresh());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refresh());
  }

  Future<void> refresh() async {
    if (_closed || !app.connected || !context.mounted) return;
    if (_loading) {
      _again = true;
      return;
    }
    _loading = true;
    try {
      do {
        _again = false;
        final requests = await app.api.get('/api/desk-actions') as List;
        if (_closed || !context.mounted) return;
        final nav = requests
            .whereType<Map>()
            .where(
              (r) =>
                  r['action'] == 'create_canvas' ||
                  r['action'] == 'open_canvas',
            )
            .firstOrNull;
        if (nav == null) {
          _opening = null;
        } else if (nav['request_id'] != _opening &&
            nav['canvas_id'] is String) {
          _opening = nav['request_id'];
          unawaited(
            navigate(context, {
              'id': nav['canvas_id'],
              'title': (nav['input'] as Map?)?['title'] ?? '',
            }).catchError((Object error) {
              _opening = null;
              _error(error);
            }),
          );
        }
        final reviews = requests
            .whereType<Map>()
            .where(
              (r) =>
                  r['action'] != 'create_canvas' &&
                  r['action'] != 'open_canvas',
            )
            .toList();
        if (_shown != null && !reviews.any((r) => r['request_id'] == _shown)) {
          _banner?.close();
          _shown = null;
          _banner = null;
        }
        if (_shown == null && reviews.isNotEmpty) _show(reviews.first);
      } while (_again);
    } catch (error) {
      // Reconnect and the next action event retry the owner-only inbox.
      debugPrint('External action inbox unavailable: ${error.runtimeType}');
    } finally {
      _loading = false;
    }
  }

  void _show(Map request) {
    final l = AppLocalizations.of(context);
    final id = request['request_id'] as String;
    _shown = id;
    final messenger = ScaffoldMessenger.of(context);
    _banner = messenger.showMaterialBanner(
      MaterialBanner(
        leading: const Icon(Icons.desktop_windows_outlined),
        content: ExternalActionDetails(request: request),
        actions: [
          TextButton(
            onPressed: () => _decide(id, 'dismiss'),
            child: Text(l.commonIgnore),
          ),
          FilledButton(
            onPressed: () => _decide(id, 'accept'),
            child: Text(l.bridgeConfirm),
          ),
        ],
      ),
    );
  }

  Future<void> _decide(String id, String action) async {
    try {
      await app.api.post('/api/desk-actions/$id/$action');
      if (_closed || !context.mounted) return;
      _banner?.close();
      _shown = null;
      _banner = null;
      await refresh();
    } catch (error) {
      _error(error);
      await refresh();
    }
  }

  void _error(Object error) {
    if (_closed || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(content: Text('$error'), duration: const Duration(seconds: 2)),
    );
  }

  void dispose() {
    _closed = true;
    app.removeListener(_connectionChanged);
    _events.cancel();
    WidgetsBinding.instance.removeObserver(this);
  }
}

class ExternalActionDetails extends StatelessWidget {
  const ExternalActionDetails({super.key, required this.request});
  final Map request;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final input = request['input'] as Map;
    final name = request['action'];
    final label = name == 'create_canvas'
        ? l.bridgeCreate
        : name == 'open_canvas'
        ? l.bridgeOpen
        : '$name';
    return Text(
      [
        '${request['caller']} · $label',
        for (final k in ['title', 'course_id', 'canvas_id'])
          if (input[k] != null && input[k] != '') '${input[k]}',
        if (name == 'create_canvas' && input['open_in_app'] != false)
          l.bridgeAlsoOpen,
      ].join('\n'),
    );
  }
}
