import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/app_state.dart';
import '../../core/ui_views.dart';
import '../../l10n/l10n.dart';
import 'bot_ops.dart';

/// Runs the commands an assistant sends to this window and reports what
/// happened (docs/specs/0061-capability-gateway.md).
class UiCommandInbox {
  UiCommandInbox(this.app, this.views, this.context) {
    _events = app.events.where((e) => e['type'] == 'ui_command').listen((e) {
      if (e['data'] case final Map data) unawaited(_receive(data));
    });
  }

  final AppState app;
  final UiViews views;
  final BuildContext context;
  late final StreamSubscription<Map<String, dynamic>> _events;
  final _seen = <String>{};

  Future<void> _receive(Map data) async {
    final id = data['id'], op = data['op'], deadline = data['deadline_ms'];
    if (data['view'] != views.id || id is! String || op is! Map || deadline is! int) return;
    // A reconnected stream replays events. The caller of an old one has gone.
    if (DateTime.now().millisecondsSinceEpoch >= deadline || !_seen.add(id)) return;
    if (_seen.length > 256) _seen.remove(_seen.first);
    OpOutcome outcome;
    if (!context.mounted) {
      return;
    } else if (views.screen.busy) {
      outcome = (state: 'stale', reason: l10n.assistantLearnerBusy);
    } else {
      try {
        outcome = await BotOps.run(context, op.cast<String, dynamic>());
      } catch (_) {
        outcome = (state: 'failed', reason: l10n.commonFailed);
      }
    }
    // The page appears with the next frame; the answer includes its new view.
    await WidgetsBinding.instance.endOfFrame.timeout(const Duration(seconds: 1), onTimeout: () {});
    await views.flush();
    try {
      await app.api.post('/api/ui/commands/${Uri.encodeComponent(id)}/ack', {'view': views.id, ...outcome.json});
    } catch (_) {
      // Without this report the assistant reads the outcome as unknown.
    }
  }

  void dispose() => unawaited(_events.cancel());
}

extension on OpOutcome {
  Map<String, String> get json => {'state': state, if (reason.isNotEmpty) 'reason': reason};
}
