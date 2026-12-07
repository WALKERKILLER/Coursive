import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../l10n/app_localizations.dart';
import '../library/canvas_navigation.dart';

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
  String _requestKey(Map r) => '${r['request_id']}/${r['challenge'] ?? ''}';
  ScaffoldFeatureController<MaterialBanner, MaterialBannerClosedReason>?
  _banner;
  bool _deciding = false;

  void _clearBanner() {
    _banner?.close();
    _banner = null;
    _shown = null;
  }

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
                  r['approved'] == true &&
                  (r['action'] == 'create_canvas' ||
                      r['action'] == 'open_canvas'),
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
            .where((r) => r['approved'] != true)
            .toList();
        if (_shown != null && !reviews.any((r) => _requestKey(r) == _shown)) {
          _clearBanner();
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

  void _show(Map request, {bool collapsed = false, bool trusted = false}) {
    final l = AppLocalizations.of(context);
    final id = request['request_id'] as String;
    _shown = _requestKey(request);
    final cloud =
        request['challenge'] is String &&
        const {'provider', 'upload'}.contains(request['phase']);
    final canTrust =
        request['action'] == 'open_canvas' ||
        (request['action'] == 'create_canvas' &&
            request['input']?['open_in_app'] != false);
    Widget onPage(Widget child) => Builder(
      builder: (page) => ModalRoute.isCurrentOf(page) == true
          ? child
          : const SizedBox.shrink(),
    );
    void toggle() {
      _clearBanner();
      _show(request, collapsed: !collapsed, trusted: trusted);
    }

    _banner = ScaffoldMessenger.of(context).showMaterialBanner(
      MaterialBanner(
        content: onPage(
          collapsed
              ? Text(l.bridgeSessions)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExternalActionDetails(request: request),
                    if (canTrust && request['remember_canvas'] == true)
                      Text(l.deskTrustRememberReview),
                    if (canTrust)
                      StatefulBuilder(
                        builder: (context, update) => CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(l.bridgeTrustCanvas),
                          subtitle: Text(l.bridgeIdleHelp),
                          value: trusted,
                          onChanged: (value) =>
                              update(() => trusted = value == true),
                        ),
                      ),
                  ],
                ),
        ),
        actions: [
          if (collapsed)
            onPage(TextButton(onPressed: toggle, child: Text(l.commonView)))
          else ...[
            onPage(
              TextButton(onPressed: toggle, child: Text(l.folderSyncLater)),
            ),
            onPage(
              TextButton(
                onPressed: () => _decide(id, 'dismiss'),
                child: Text(l.commonIgnore),
              ),
            ),
            onPage(
              FilledButton(
                onPressed: () => cloud
                    ? _reviewCloud(request)
                    : _decide(id, 'accept', trust: trusted),
                child: Text(cloud ? l.bridgeCloudReview : l.bridgeConfirm),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _reviewCloud(Map request) async {
    final l = AppLocalizations.of(context);
    final provider = request['phase'] == 'provider';
    if (_deciding) return;
    _deciding = true;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(provider ? l.bridgeCloudProvider : l.bridgeCloudUpload),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(provider ? l.bridgeCloudHelp : l.bridgeUploadHelp),
            const SizedBox(height: 12),
            ExternalActionDetails(request: request),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(provider ? l.bridgeCloudProvider : l.bridgeCloudUpload),
          ),
        ],
      ),
    );
    _deciding = false;
    if (_closed || !context.mounted || _shown != _requestKey(request)) return;
    await _decide(
      request['request_id'],
      yes == true ? 'consent' : 'dismiss',
      challenge: yes == true ? request['challenge'] : null,
    );
  }

  Future<void> _decide(
    String id,
    String action, {
    String? challenge,
    bool trust = false,
  }) async {
    if (_deciding) return;
    _deciding = true;
    final shown = _shown;
    try {
      final result = await app.api.post(
        '/api/desk-actions/$id/$action',
        challenge != null
            ? {'challenge': challenge}
            : trust
            ? {'trust_canvas': true}
            : null,
      );
      if (_closed || !context.mounted) return;
      if (_shown == shown) _clearBanner();
      if (result case {'receipt': final Map receipt}) {
        if (receipt['undo_id'] case final String id) _offerScheduleUndo(id);
      }
      await refresh();
    } catch (error) {
      _error(error);
      await refresh();
    } finally {
      _deciding = false;
    }
  }

  Timer? _undoExpiry;
  ScaffoldFeatureController<MaterialBanner, MaterialBannerClosedReason>?
  _scheduleBanner;

  void _offerScheduleUndo(String id) {
    final l = AppLocalizations.of(context);
    _undoExpiry?.cancel();
    _scheduleBanner?.close();
    final banner = ScaffoldMessenger.of(context).showMaterialBanner(
      MaterialBanner(
        content: Text(l.bridgeScheduleAdded),
        actions: [
          TextButton(
            onPressed: () => _scheduleBanner?.close(),
            child: Text(l.commonClose),
          ),
          TextButton(
            onPressed: () async {
              _scheduleBanner?.close();
              try {
                await app.api.post('/api/desk-actions/$id/undo');
              } catch (error) {
                _error(error);
              }
            },
            child: Text(l.commonUndo),
          ),
        ],
      ),
    );
    _scheduleBanner = banner;
    _undoExpiry = Timer(const Duration(seconds: 6), () {
      if (!_closed && context.mounted && identical(banner, _scheduleBanner)) {
        banner.close();
      }
    });
    banner.closed.then((_) {
      if (identical(banner, _scheduleBanner)) _scheduleBanner = null;
    });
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
    _clearBanner();
    _undoExpiry?.cancel();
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
    final upload = request['upload_destination'] as String?;
    final host = upload == null
        ? null
        : Uri.tryParse(upload)?.host.toLowerCase();
    final warnUpload =
        host != null && host != 'mineru.net' && !host.endsWith('.mineru.net');
    final label = switch (name) {
      'create_canvas' => l.bridgeCreate,
      'open_canvas' => l.bridgeOpen,
      'request_lecture_download' => l.bridgeDownload,
      'propose_schedule' => l.bridgeSchedule,
      'request_material_prepare' => switch (input['action']) {
        'asr_full' => l.bridgeLocalFull,
        'asr_clip' => l.bridgeLocalClip,
        _ => l.bridgePrepare,
      },
      _ => '$name',
    };
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 180),
      child: SingleChildScrollView(
        child: Text(
          [
            '${request['caller']} · $label',
            for (final k in [
              'title',
              'course_id',
              'canvas_id',
              'target_subdir',
              'path',
              'due_date',
              'due_time',
              'detail',
              'action',
              'kind',
              'lecture_id',
            ])
              if (input[k] != null && input[k] != '') '${input[k]}',
            if (input['range_ms'] case final List range)
              '${range.join('–')} ms',
            if (input['lecture_ids'] case final List ids) ids.join(' · '),
            if (input['kinds'] case final List kinds) kinds.join(' · '),
            if (request['preparation'] case final Map p) ...[
              '${p['size']} B · SHA-256 ${p['sha256']}',
              if (p['provider'] != null)
                '${p['provider']} · ${p['destination']}',
              ?upload,
              if (warnUpload) l.bridgeDifferentUploadHost,
            ],
            for (final path in input['paths'] as List? ?? []) '$path',
            for (final op in input['ops'] as List? ?? [])
              [
                op['op'],
                op['path'],
                if (op['to'] != null) '→ ${op['to']}',
              ].join(' '),
            if (name == 'create_canvas')
              input['open_in_app'] == false
                  ? l.bridgeCreateOnly
                  : l.bridgeAlsoOpen,
          ].join('\n'),
        ),
      ),
    );
  }
}
