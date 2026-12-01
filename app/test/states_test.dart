import 'package:coursive/l10n/l10n.dart';
import 'package:coursive/widgets/states.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'a retry inside a long sliver stays reachable by scrolling the list',
    (t) async {
      final list = ScrollController();
      addTearDown(list.dispose);
      var retried = false;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomScrollView(
              controller: list,
              slivers: [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: ErrorState(
                    error: List.filled(50, 'offline').join('\n'),
                    onRetry: () => retried = true,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      final retry = find.text(l10n.commonRetry);
      expect(retry.hitTestable(), findsNothing);
      await t.drag(find.byType(CustomScrollView), const Offset(0, -280));
      await t.pumpAndSettle();
      expect(list.offset, greaterThan(0));
      await t.dragUntilVisible(
        retry.hitTestable(),
        find.byType(CustomScrollView),
        const Offset(0, -280),
      );
      await t.pumpAndSettle();
      await t.tap(retry);
      expect(retried, isTrue);
      expect(t.takeException(), isNull);
    },
  );
}
