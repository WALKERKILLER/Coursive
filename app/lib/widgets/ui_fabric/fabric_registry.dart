import 'package:flutter/material.dart';

import '../../theme/tokens.dart';
import '../../l10n/l10n.dart';
import 'fabric_context.dart';
import 'fabric_gate.dart';
import 'fabric_parser.dart';
import 'tier0_widgets.dart';
import 'components/steps.dart';
import 'components/check.dart';
import 'components/compare.dart';
import 'components/actions.dart';
import 'components/formula.dart';
import 'components/cards.dart';
import 'components/flow.dart';
import 'components/ref.dart';

class FabricRegistry extends StatelessWidget {
  const FabricRegistry(this.host, this.block, this.markdown, {super.key});
  final UiFabricContext host;
  final FabricBlock block;
  final FabricText markdown;
  @override
  Widget build(BuildContext context) {
    if (block.kind == 'actions' && (!host.chat || !block.closed)) {
      return const SizedBox.shrink();
    }
    host.store.bind(host.scopeId, block);
    final changes = host.viewport;
    if (changes == null) return _build(context);
    // Pan and zoom tick on every frame. Rebuild the expensive subtree only
    // when crossing a visibility or interaction boundary.
    var policy = (host.interactive, host.overview);
    var child = _build(context);
    return ListenableBuilder(
      listenable: changes,
      builder: (context, _) {
        final next = (host.interactive, host.overview);
        if (policy != next) {
          policy = next;
          child = _build(context);
        }
        return child;
      },
    );
  }

  Widget _build(BuildContext context) {
    return FabricGate(
      host: host,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: StatefulBuilder(
          builder: (context, update) {
            final view = FabricBinding(
              host,
              block,
              // Completed lines can expand while streaming. Embedded links
              // become live only once the block is final.
              block.closed
                  ? markdown
                  : (field) => ExcludeFocus(
                      child: IgnorePointer(child: markdown(field)),
                    ),
              () => update(() {}),
            );
            if (block.tier0) return fabricTier0(context, view);
            if (block.fallback || !host.allows(block.kind)) {
              return ExpansionTile(
                title: Text(l10n.fabricDetails),
                children: [SelectableText(block.body)],
              );
            }
            return _component(context, view);
          },
        ),
      ),
    );
  }

  Widget _component(BuildContext context, FabricBinding view) {
    final theme = Theme.of(context);
    final kind = block.kind;
    final label = switch (kind) {
      'formula' => l10n.fabricFormula,
      'plot' => l10n.fabricPlot,
      'cards' => l10n.fabricCards,
      'flow' => l10n.fabricFlow,
      'steps' => l10n.fabricSteps,
      'check' => l10n.fabricCheck,
      'compare' => l10n.fabricCompare,
      'actions' => l10n.fabricActions,
      _ => l10n.fabricDetails,
    };
    final heavy = kind == 'plot' || kind == 'flow';
    final compact = heavy && host.surface == UiFabricSurface.aside;
    final summary = heavy && host.overview;
    final reveal = !compact || view.flag('expanded');
    final raw = view.flag('raw');
    final pin = host.onPinBlock;
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: Corners.all(Corners.md),
      child: Padding(
        padding: const EdgeInsets.all(Space.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child:
                      block.title.isEmpty || block.title == host.displayedTitle
                      ? Text(label, style: theme.textTheme.titleSmall)
                      : markdown(block.title),
                ),
                if (!summary) ...[
                  if (compact)
                    IconButton(
                      tooltip: l10n.fabricExpand,
                      icon: Icon(
                        reveal ? Icons.expand_less : Icons.expand_more,
                      ),
                      onPressed: () => view.toggle('expanded'),
                    ),
                  IconButton(
                    tooltip: l10n.fabricSource,
                    icon: const Icon(Icons.code, size: 18),
                    onPressed: () => view.toggle('raw'),
                  ),
                  if (pin != null && block.closed && kind != 'actions')
                    IconButton(
                      tooltip: l10n.fabricPin,
                      icon: const Icon(Icons.push_pin_outlined, size: 18),
                      onPressed: () => pin(block, view.state),
                    ),
                ],
              ],
            ),
            if (!block.closed)
              const LinearProgressIndicator(minHeight: Space.xxs),
            if (!summary && raw)
              SelectableText(block.source)
            else if (!summary && reveal && block.fields.isNotEmpty)
              switch (kind) {
                'steps' => fabricSteps(view),
                'cards' => FabricCards(view),
                'flow' => FabricFlow(view),
                'ref' => fabricRef(context, view),
                'formula' || 'plot' => FabricFormula(view),
                'check' => fabricCheck(context, view),
                'compare' => fabricCompare(context, view),
                'actions' => fabricActions(view),
                _ => Text(block.body),
              },
          ],
        ),
      ),
    );
  }
}
