import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../widgets/states.dart';
import 'assistant_controller.dart';

/// The embedded assistant surface supplied above the root navigator.
class AssistantSheet {
  const AssistantSheet(this.builder);

  final WidgetBuilder builder;
}

/// Shows the assistant over the current screen on the root navigator.
Future<void> showAssistantSheet(BuildContext context) {
  final sheet = context.read<AssistantSheet>();
  return showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 720),
    builder: (context) =>
        FractionallySizedBox(heightFactor: 0.85, child: sheet.builder(context)),
  );
}

/// Sends [prompt] to the assistant and shows it in a sheet over the current
/// screen, so the student keeps their place.
Future<void> askInSheet(BuildContext context, String prompt) async {
  final a = context.read<AssistantController>();
  if (!a.ready || a.busy) {
    showSnack(
      context,
      a.busy ? l10n.quizAssistantBusy : l10n.quizAssistantNotReady,
    );
    return;
  }
  unawaited(a.send(prompt));
  await showAssistantSheet(context);
}
