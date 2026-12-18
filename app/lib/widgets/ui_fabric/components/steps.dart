import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/tokens.dart';
import '../fabric_context.dart';
import '../fabric_parser.dart';

Widget fabricSteps(FabricBinding view) {
  final steps = view.block.items;
  if (steps.isEmpty) return Text(view.block.body);
  final open = (view.read('steps') ?? '').padRight(steps.length, '0').split('');
  final count = open.take(steps.length).where((v) => v == '1').length;
  final all = count == steps.length;
  final ask = view.host.onAskFollowup;
  Widget step(int i) {
    final parts = fabricCells(steps[i], table: false);
    final title = parts.removeAt(0).trim();
    final active = open[i] == '1';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () {
            open[i] = active ? '0' : '1';
            view.set('steps', open.join());
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.sm),
            child: Row(
              children: [
                Text('${i + 1}.  '),
                Expanded(child: view.markdown(title)),
                Icon(
                  active
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                ),
              ],
            ),
          ),
        ),
        if (active) ...[
          if (parts.isNotEmpty) view.markdown(parts.join('|').trim()),
          if (view.block.closed && (ask != null || view.host.onAskStep != null))
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                icon: const Icon(Icons.help_outline_rounded, size: 18),
                onPressed: () {
                  if (ask != null) {
                    ask(steps[i]);
                  } else {
                    view.host.onAskStep!(view.block, i);
                  }
                },
                label: Text(l10n.fabricAskStep),
              ),
            ),
        ],
      ],
    );
  }

  return Column(
    children: [
      Row(
        children: [
          Text('$count / ${steps.length}'),
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: () =>
                    view.set('steps', (all ? '0' : '1') * steps.length),
                child: Text(all ? l10n.fabricCollapse : l10n.fabricExpand),
              ),
            ),
          ),
        ],
      ),
      LinearProgressIndicator(value: count / steps.length),
      for (var i = 0; i < steps.length; i++) step(i),
    ],
  );
}
