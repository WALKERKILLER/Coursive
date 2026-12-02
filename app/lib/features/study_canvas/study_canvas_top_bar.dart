import 'dart:io';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../theme/glass.dart';
import '../../theme/tokens.dart';

class StudyCanvasOpening extends StatelessWidget {
  const StudyCanvasOpening({
    super.key,
    this.error,
    required this.onBack,
    required this.onRetry,
  });
  final Object? error;
  final VoidCallback onBack, onRetry;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BackButton(onPressed: onBack),
          Expanded(
            child: Center(
              child: error == null
                  ? CircularProgressIndicator(semanticsLabel: l10n.studyOpening)
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(l10n.studyOpenError(error.toString())),
                        TextButton(
                          onPressed: onRetry,
                          child: Text(l10n.commonRetry),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class StudyCanvasTopBar extends StatelessWidget {
  const StudyCanvasTopBar({
    super.key,
    required this.width,
    required this.barKey,
    required this.navigationKey,
    required this.toolsKey,
    required this.navigationActions,
    required this.toolbarActions,
    required this.menu,
    this.assistant,
  });

  final double width;
  final Key barKey, navigationKey, toolsKey;
  final List<Widget> navigationActions, toolbarActions;
  final Widget menu;
  final Widget? assistant;

  static const double height = 36;
  static double get _inset => Platform.isMacOS ? 28 : Space.sm;
  static bool _stack(double width) => width < 900;
  static double bottomFor(double width) =>
      _inset + (_stack(width) ? 2 * height + Space.sm : height);

  /// Related buttons share one glass capsule, as iOS 26 toolbars group
  /// them; a lone action keeps its own circle. Fewer panes also means fewer
  /// backdrop blurs over a playing video.
  Widget _topButtons(String id, List<List<Widget>> groups, {Key? key}) =>
      SizedBox(
        key: key,
        height: height,
        child: Row(
          key: ValueKey('study-top-$id'),
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var g = 0; g < groups.length; g++) ...[
              if (g > 0) SizedBox(width: width < 360 ? Space.xs : Space.sm),
              GlassSurface(
                radius: Corners.full,
                padding: EdgeInsets.symmetric(
                  horizontal: groups[g].length > 1 ? Space.xxs : 0,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final a in groups[g])
                      SizedBox.square(
                        dimension: height,
                        child: Center(child: a),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    // Give the back action its own hit target.
    final navigation = _topButtons('navigation', [
      navigationActions.take(1).toList(),
      navigationActions.skip(1).toList(),
    ], key: navigationKey);
    final actions = Row(mainAxisSize: MainAxisSize.min, children: [
      ?assistant,
      _topButtons('actions', [[menu]]),
    ]);
    final tools = GlassSurface(
      key: toolsKey,
      radius: Corners.full,
      padding: const EdgeInsets.symmetric(horizontal: Space.xs),
      child: SizedBox(
        key: const ValueKey('study-top-tools'),
        height: height,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(mainAxisSize: MainAxisSize.min, children: toolbarActions),
        ),
      ),
    );
    return Positioned(
      top: _inset,
      left: Space.sm,
      right: Space.sm,
      child: SizedBox(
        key: barKey,
        child: _stack(width)
            ? Column(
                children: [
                  Row(children: [navigation, const Spacer(), actions]),
                  const SizedBox(height: Space.sm),
                  Align(alignment: Alignment.topCenter, child: tools),
                ],
              )
            : Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: navigation,
                    ),
                  ),
                  Expanded(flex: 3, child: Center(child: tools)),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: actions,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
