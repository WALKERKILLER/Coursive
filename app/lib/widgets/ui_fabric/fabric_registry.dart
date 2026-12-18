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

class FabricRegistry extends StatefulWidget {
  const FabricRegistry(this.host, this.block, this.markdown, {super.key});
  final UiFabricContext host;
  final FabricBlock block;
  final FabricText markdown;
  @override
  State<FabricRegistry> createState() => _RegistryState();
}

class _RegistryState extends State<FabricRegistry> {
  UiFabricContext get host => widget.host;
  FabricBlock get block => widget.block;
  FabricText get markdown => widget.markdown;
  bool raw = false, expanded = false;

  @override
  void didUpdateWidget(FabricRegistry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.host.scopeId != host.scopeId ||
        (oldWidget.block.hash != block.hash && oldWidget.block.closed)) {
      raw = expanded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (block.kind == 'actions' && (!host.allows('actions') || !block.closed)) {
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
    final content = FabricGate(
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
            if (block.kind == 'actions' && !block.fallback) {
              return fabricActions(view);
            }
            return _component(context, view);
          },
        ),
      ),
    );
    // These controls synthesize labels or reorder the original rows.
    // They must not participate in the enclosing prose selection registrar.
    return !host.chat && (!block.tier0 || block.kind == 'table')
        ? SelectionContainer.disabled(child: content)
        : content;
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
    final cs = theme.colorScheme;
    final fallback = block.fallback || !host.allows(kind);
    final heavy = !fallback && (kind == 'plot' || kind == 'flow');
    final compact = heavy && host.surface == UiFabricSurface.aside;
    final summary = heavy && host.overview;
    final reveal = (!compact && !fallback) || expanded;
    final pin = host.onPinBlock;
    final ref = block.reference;
    final resolved = ref == null || fallback
        ? null
        : host.resolveRef?.call(ref.$1, ref.$2);
    final pinnable =
        !fallback &&
        block.closed &&
        kind != 'actions' &&
        (kind != 'ref' || resolved != null);
    final title = fallback ? block.fallbackTitle : block.title;
    final hasTitle = title.isNotEmpty && title != host.displayedTitle;
    final dark = theme.brightness == Brightness.dark;
    final base = dark ? cs.surfaceContainerHighest : cs.surfaceContainerLow;
    final fill = Color.alphaBlend(
      cs.primary.withValues(alpha: dark ? .055 : .025),
      base,
    );
    return Material(
      color: fill,
      shape: RoundedRectangleBorder(
        borderRadius: Corners.all(Corners.lg),
        side: BorderSide(
          color: cs.outlineVariant.withValues(alpha: dark ? .65 : .48),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.lg,
          Space.sm,
          Space.lg,
          Space.lg,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: DefaultTextStyle(
                    style: theme.textTheme.titleSmall!.copyWith(
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                    child: !hasTitle
                        ? Text(label)
                        : fallback
                        ? Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          )
                        : view.markdown(title),
                  ),
                ),
                if (!summary) ...[
                  if (compact || fallback)
                    IconButton(
                      tooltip: reveal ? l10n.fabricCollapse : l10n.fabricExpand,
                      icon: Icon(
                        reveal
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                      ),
                      onPressed: () => setState(() => expanded = !expanded),
                    ),
                  if (!fallback)
                    IconButton(
                      tooltip: l10n.fabricSource,
                      isSelected: raw,
                      icon: const Icon(Icons.code_rounded, size: 20),
                      onPressed: () => setState(() => raw = !raw),
                    ),
                  if (pin != null && pinnable)
                    IconButton(
                      tooltip: l10n.fabricPin,
                      icon: const Icon(Icons.push_pin_rounded, size: 18),
                      onPressed: () => pin(block, view.state),
                    ),
                ],
              ],
            ),
            if (!block.closed)
              const LinearProgressIndicator(minHeight: Space.xxs),
            if (!summary && (raw || reveal)) ...[
              const SizedBox(height: Space.sm),
              if (raw || fallback)
                SelectableText(
                  raw ? block.source : block.body,
                  style: theme.textTheme.bodySmall,
                )
              else if (block.fields.isNotEmpty || kind == 'ref')
                switch (kind) {
                  'steps' => fabricSteps(view),
                  'cards' => FabricCards(view),
                  'flow' => FabricFlow(view),
                  'ref' => resolved ?? missingFabricRef(context),
                  'formula' || 'plot' => FabricFormula(view),
                  'check' => fabricCheck(context, view),
                  'compare' => fabricCompare(context, view),
                  _ => Text(block.body),
                },
            ],
          ],
        ),
      ),
    );
  }
}
