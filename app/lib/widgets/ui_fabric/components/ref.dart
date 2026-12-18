import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/tokens.dart';
import '../fabric_chrome.dart';
import '../fabric_context.dart';

/// IDs are lookup keys in the caller's capability set. There is no global
/// lookup, network request or plugin activation on a miss.
Widget fabricRef(BuildContext context, FabricBinding view) {
  if (view.block.reference case (final kind, final id)) {
    final resolved = view.host.resolveRef?.call(kind, id);
    if (resolved != null) return resolved;
  }
  final theme = Theme.of(context);
  final muted = theme.colorScheme.onSurfaceVariant;
  return Container(
    padding: const EdgeInsets.symmetric(
      horizontal: Space.md,
      vertical: Space.sm + Space.xxs,
    ),
    decoration: fabricSurface(context, radius: Corners.md, tint: .6),
    child: Row(
      children: [
        Icon(Icons.link_off_rounded, size: 18, color: muted),
        const SizedBox(width: Space.sm),
        Expanded(
          child: Text(
            l10n.fabricMissing,
            style: theme.textTheme.bodyMedium?.copyWith(color: muted),
          ),
        ),
      ],
    ),
  );
}
