import 'package:coursive/core/chat_core.dart';
import 'package:coursive/core/models.dart';
import 'package:coursive/core/shell_navigation.dart';
import 'package:coursive/features/assistant/assistant_controller.dart';
import 'package:coursive/features/assistant/assistant_panel.dart';
import 'package:coursive/features/assistant/assistant_presentation.dart';
import 'package:coursive/features/home/home_page.dart';
import 'package:coursive/features/schedule/schedule_page.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:coursive/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/shell_fixture.dart';

void main() {
  for (final width in [360.0, 1280.0]) {
    testWidgets('activity leaves the home origin fixed and routes at $width', (
      t,
    ) async {
      final (_, a) = await pump(t, const AppShell());
      t.view.physicalSize = Size(width, 900);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      final origin = t.getTopLeft(find.byType(HomePage));
      final pill = find.byKey(const ValueKey('background-activity'));
      expect(pill, findsNothing);
      final app = a.app;
      app.jobs['j'] = Job({'id': 'j', 'state': 'running'});
      app.syncing = true;
      app.parsing = 2;
      // Notify the provider just as the daemon's progress events do.
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      app.notifyListeners();
      await t.pump();
      for (final ms in [100, 300]) {
        await t.pump(Duration(milliseconds: ms));
        expect(t.getTopLeft(find.byType(HomePage)), origin);
      }
      expect(find.text('4 · ${l10n.activityRunning}'), findsOneWidget);
      await t.tap(pill);
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text(l10n.backgroundSyncing), findsOneWidget);
      expect(find.text(l10n.spaceOCR), findsOneWidget);
      await t.tap(find.text(l10n.activityDownloading));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(ShellNav.current, Tabs.downloads);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'schedule import and segments clear the assistant at every breakpoint',
    (t) async {
      await pump(t, const SchedulePage());
      for (final width in [
        360,
        400,
        599,
        600,
        680,
        759,
        760,
        840,
        1024,
        1280,
        1440,
      ]) {
        t.view.physicalSize = Size(width.toDouble(), 900);
        await t.pump();
        final segment = t.getRect(find.byType(SegmentedButton<bool>));
        final menu = t.getRect(find.byTooltip(l10n.scheduleImport));
        expect(menu.overlaps(segment), isFalse);
        expect(
          segment.right,
          lessThanOrEqualTo(width - (width >= 600 ? 104 : 0)),
        );
        expect(t.takeException(), isNull, reason: 'width $width');
      }
    },
  );

  const panel = AssistantPanel(AssistantPlacement.docked);
  testWidgets(
    'an unconnected assistant suggests study tasks without downloads',
    (t) async {
      await pump(t, panel);
      expect(find.text(l10n.suggestMaterialSummary), findsOneWidget);
      expect(find.text(l10n.suggestCanvasQuiz), findsOneWidget);
      expect(find.text(l10n.suggestStudyPlan), findsOneWidget);
      expect(find.textContaining(RegExp('下载|录像|录播')), findsNothing);
    },
  );

  testWidgets(
    'one row keeps versions, edit, retry and copy together and handles a rejected switch',
    (t) async {
      final (api, a) = await pump(t, panel);
      api.rejectBranch = true;
      api.responses['/agent/sessions/current'] = {'messages': []};
      a.sessionId = 'current';
      a.core.store.restore({
        'path': [
          {
            'id': 'q',
            'versions': ['a', 'b'],
            'version': 0,
          },
        ],
      });
      final reply = ChatMessage.assistant()
        ..blocks.add(ChatBlock.text('Answer'));
      a.messages = [ChatMessage.user('Question')..turnId = 'q', reply];
      a.notifyListeners();
      await t.pump();
      final bar = find.byType(SharedChatView);
      expect(bar, findsOneWidget);
      expect(find.text(l10n.chatBatch), findsNothing);
      final controls = [
        l10n.commonCopy,
        l10n.chatEdit,
        l10n.commonRegenerate,
        l10n.chatPrevious,
        l10n.chatNext,
      ].map((s) => find.descendant(of: bar, matching: find.byTooltip(s)));
      expect(controls.map((f) => t.getCenter(f).dy).toSet(), hasLength(1));
      expect(find.text('1/2'), findsOneWidget);
      for (var n = 1; n <= 2; n++) {
        reply.blocks.add(
          ChatBlock.tool(id: 'p$n', name: 'edit')
            ..details = {
              'proposal': {
                'id': 'p$n',
                'state': 'pending',
                'undoable': true,
                'title': 'Suggestion $n',
              },
            },
        );
        a.notifyListeners();
        await t.pump();
        expect(
          find.descendant(of: bar, matching: find.text(l10n.chatBatch)),
          n == 1 ? findsNothing : findsOneWidget,
        );
      }
      await t.tap(controls.last);
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text(l10n.chatBranchFailed), findsOneWidget);
      expect(find.textContaining('Exception:'), findsNothing);
    },
  );
}
