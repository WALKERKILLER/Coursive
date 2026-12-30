import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';

/// Visual identity of a schedule kind, built from color-scheme roles.
class KindStyle {
  const KindStyle(this.label, this.icon, this.container, this.onContainer, this.accent);
  final String label;
  final IconData icon;
  final Color container, onContainer, accent;

  static const kinds = ['homework', 'exam', 'activity', 'deadline', 'task'];

  static KindStyle of(BuildContext context, String kind) {
    final cs = Theme.of(context).colorScheme;
    return switch (kind) {
      'homework' => KindStyle(
        l10n.commonAssignments,
        Icons.edit_note_rounded,
        cs.primaryContainer,
        cs.onPrimaryContainer,
        cs.primary,
      ),
      'exam' => KindStyle(
        l10n.scheduleKindExam,
        Icons.quiz_outlined,
        cs.tertiaryContainer,
        cs.onTertiaryContainer,
        cs.tertiary,
      ),
      'activity' => KindStyle(
        l10n.scheduleKindEvent,
        Icons.groups_2_outlined,
        cs.secondaryContainer,
        cs.onSecondaryContainer,
        cs.secondary,
      ),
      'deadline' => KindStyle(
        l10n.scheduleKindDeadline,
        Icons.flag_outlined,
        cs.errorContainer,
        cs.onErrorContainer,
        cs.error,
      ),
      _ => KindStyle(
        l10n.scheduleTodos,
        Icons.task_alt_rounded,
        cs.surfaceContainerHighest,
        cs.onSurfaceVariant,
        cs.outline,
      ),
    };
  }
}
