import 'package:flutter/material.dart';

import '../../theme/tokens.dart';
import '../../l10n/l10n.dart';
import 'fabric_context.dart';
import 'fabric_parser.dart';
import 'tier0_widgets.dart';

class FabricRegistry extends StatelessWidget {
  const FabricRegistry(this.host, this.block, this.markdown, {super.key});
  final UiFabricContext host;
  final FabricBlock block;
  final FabricText markdown;
  @override
  Widget build(BuildContext context) {
    if (block.kind == 'actions' && !host.chat) return const SizedBox.shrink();
    host.store.bind(host.scopeId, block);
    return IgnorePointer(
      ignoring: !host.interactive,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: StatefulBuilder(
          builder: (context, update) {
            final view = FabricBinding(
              host,
              block,
              markdown,
              () => update(() {}),
            );
            if (block.tier0) return fabricTier0(context, view);
            return ExpansionTile(
              title: Text(
                block.title.isEmpty ? l10n.fabricDetails : block.title,
              ),
              children: [SelectableText(block.body)],
            );
          },
        ),
      ),
    );
  }
}
