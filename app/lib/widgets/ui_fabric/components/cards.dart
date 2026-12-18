import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../theme/tokens.dart';
import '../../../l10n/l10n.dart';
import '../fabric_context.dart';
import '../fabric_parser.dart';

class FabricFlip extends StatelessWidget {
  const FabricFlip({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: reduced ? Motion.short2 : Motion.medium2,
      transitionBuilder: (child, animation) {
        if (reduced) return FadeTransition(opacity: animation, child: child);
        return AnimatedBuilder(
          animation: animation,
          child: child,
          builder: (_, face) {
            final angle = (1 - animation.value) * math.pi;
            return Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, .001)
                ..rotateY(angle),
              child: Opacity(
                opacity: animation.value < .5 ? 0 : 1,
                child: face,
              ),
            );
          },
        );
      },
      child: child,
    );
  }
}

class FabricCards extends StatefulWidget {
  const FabricCards(this.view, {super.key});
  final FabricBinding view;
  @override
  State<FabricCards> createState() => _CardsState();
}

class _CardsState extends State<FabricCards> {
  final _focus = FocusNode();
  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final cs = Theme.of(context).colorScheme;
    final items = view.block.items;
    if (items.isEmpty) return Text(view.block.body);
    final index = (int.tryParse(view.read('index') ?? '') ?? 0).clamp(
      0,
      items.length - 1,
    );
    final parts = fabricCells(items[index], table: false);
    final front = parts.removeAt(0);
    final back = view.flag('back') && parts.isNotEmpty;
    void move(int d) {
      _focus.requestFocus();
      if (index + d < 0 || index + d >= items.length) return;
      view.set('index', '${index + d}');
      view.set('back', '0');
    }

    return Focus(
      focusNode: _focus,
      onKeyEvent: (_, e) {
        if (e is! KeyDownEvent) return KeyEventResult.ignored;
        if (e.logicalKey == LogicalKeyboardKey.arrowLeft) {
          move(-1);
        } else if (e.logicalKey == LogicalKeyboardKey.arrowRight) {
          move(1);
        } else {
          return KeyEventResult.ignored;
        }
        return KeyEventResult.handled;
      },
      child: Column(
        children: [
          Semantics(
            button: true,
            label: l10n.fabricFlip,
            child: InkWell(
              onTap: parts.isEmpty
                  ? null
                  : () {
                      _focus.requestFocus();
                      view.toggle('back');
                    },
              child: FabricFlip(
                child: Container(
                  key: ValueKey((index, back)),
                  constraints: const BoxConstraints(minHeight: 120),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.all(Space.md),
                  decoration: BoxDecoration(
                    color: back
                        ? cs.tertiaryContainer
                        : cs.brightness == Brightness.dark
                        ? Color.alphaBlend(
                            cs.onSurface.withValues(alpha: .055),
                            cs.surfaceContainerHighest,
                          )
                        : cs.surfaceContainerLowest,
                    border: Border.all(color: cs.outlineVariant),
                    borderRadius: Corners.all(Corners.md),
                  ),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(
                      color: back ? cs.onTertiaryContainer : cs.onSurface,
                    ),
                    child: view.markdown(
                      (back ? parts.join('|') : front).trim(),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: l10n.fabricPrevious,
                icon: const Icon(Icons.chevron_left_rounded),
                onPressed: index == 0 ? null : () => move(-1),
              ),
              Text('${index + 1} / ${items.length}'),
              IconButton(
                tooltip: l10n.fabricNext,
                icon: const Icon(Icons.chevron_right_rounded),
                onPressed: index == items.length - 1 ? null : () => move(1),
              ),
            ],
          ),
          LinearProgressIndicator(value: (index + 1) / items.length),
        ],
      ),
    );
  }
}
