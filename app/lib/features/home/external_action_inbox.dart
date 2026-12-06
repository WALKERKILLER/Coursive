import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../l10n/app_localizations.dart';
import 'canvas_start.dart';

/// Surfaces pending requests even when the app started without a canvas.
class ExternalActionInbox with WidgetsBindingObserver {
  ExternalActionInbox(this.app, this.context) {
    WidgetsBinding.instance.addObserver(this);
    _events = app.events
        .where((event) => event['type'] == 'desk_action')
        .listen((_) => refresh());
    app.addListener(_connectionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _connectionChanged());
  }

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
        if (_shown != null && !requests.any((r) => r['request_id'] == _shown)) {
          _banner?.close();
          _shown = null;
          _banner = null;
        }
        if (_shown == null && requests.isNotEmpty) _show(requests.first as Map);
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
    final messenger = ScaffoldMessenger.of(context);
    final l = AppLocalizations.of(context);
    try {
      final result = await app.api.post('/api/desk-actions/$id/$action') as Map;
      if (_closed || !context.mounted) return;
      _banner?.close();
      _shown = null;
      _banner = null;
      if (action == 'accept') {
        if (result['open'] == true) {
          unawaited(
            openCanvasSummary(context, {
              'id': result['canvas_id'],
              'title': result['title'] ?? '',
            }),
          );
        }
        messenger.showSnackBar(
          SnackBar(
            content: Text(l.bridgeConfirmed),
            action: SnackBarAction(
              label: l.commonUndo,
              onPressed: () async {
                try {
                  final undo =
                      await app.api.post('/api/desk-actions/$id/undo') as Map;
                  if (_closed || !context.mounted || undo['undone'] != true)
                    return;
                  final target = undo['restore_canvas'];
                  if (target is String && target.isNotEmpty) {
                    unawaited(openCanvasSummary(context, {'id': target}));
                  } else if (undo.containsKey('restore_canvas')) {
                    Navigator.of(
                      context,
                      rootNavigator: true,
                    ).popUntil((r) => r.isFirst);
                  }
                } catch (e) {
                  if (!_closed)
                    messenger.showSnackBar(SnackBar(content: Text('$e')));
                }
              },
            ),
          ),
        );
      }
      await refresh();
    } catch (e) {
      if (!_closed) messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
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
