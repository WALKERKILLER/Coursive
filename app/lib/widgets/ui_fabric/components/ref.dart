import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/tokens.dart';
import '../fabric_context.dart';

/// IDs are lookup keys in the caller's capability set. There is no global
/// lookup, network request or plugin activation on a miss.
Widget fabricRef(BuildContext context, FabricBinding view) {
  final kind = view.block.value('kind'), id = view.block.value('id');
  if (view.block.closed &&
      const {'quiz', 'timeline', 'plugin'}.contains(kind) &&
      id.isNotEmpty &&
      id.length <= 160) {
    final resolved = view.host.resolveRef?.call(kind, id);
    if (resolved != null) return resolved;
  }
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: Space.sm),
    child: Text(
      l10n.fabricMissing,
      style: Theme.of(context).textTheme.bodySmall,
    ),
  );
}
