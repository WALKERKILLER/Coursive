import 'package:coursive/core/api.dart';
import 'package:coursive/core/chat_core.dart';
import 'package:coursive/features/assistant/chat_session_adapter.dart';
import 'package:coursive/features/assistant/shared_chat_surface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _OfflineApi implements Api {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'switching layout retains message order and never restarts a live run',
    (tester) async {
      var stops = 0;
      final sends = <Map?>[];
      final turns = [
        {'id': 'question', 'state': 'done'},
        {'id': 'response', 'state': 'running'},
      ];
      final session = CanvasConversationAdapter(
        api: _OfflineApi(),
        thread: 'private',
        canvas: 'opaque',
        core: ChatCoreController(),
        turns: turns,
        busy: true,
        send: (_, retry) async {
          sends.add(retry);
        },
        cancel: () async {
          stops++;
        },
        remove: (_, _) async => true,
      );
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      const key = ValueKey('conversation');
      Widget surface(bool anchored) => MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 240,
              height: 112,
              child: ColoredBox(
                color: Colors.white,
                child: SharedChatSurface<Map>(
                  session: session,
                  controller: scroll,
                  anchored: anchored,
                  padding: const EdgeInsets.all(8),
                  message: (_, row) => Align(
                    alignment: row.newest
                        ? Alignment.centerLeft
                        : Alignment.centerRight,
                    child: Container(
                      key: ValueKey(row.value['id'] as String),
                      height: 36,
                      width: row.running ? 140 : 96,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        color: row.running
                            ? const Color(0xffdae7fa)
                            : const Color(0xfff1efeb),
                      ),
                    ),
                  ),
                  actions: (_) => const SizedBox(height: 8),
                ),
              ),
            ),
          ),
        ),
      );
      for (final anchored in [true, false]) {
        await tester.pumpWidget(surface(anchored));
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('question'))).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('response'))).dy,
          ),
        );
        if (anchored) {
          await expectLater(
            find.byKey(key),
            matchesGoldenFile('goldens/chat_layout.png'),
          );
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
      expect(stops, 0);
      expect(sends, isEmpty);
      await session.stop();
      await session.submit('again', retry: turns.first);
      expect(stops, 1);
      expect(sends.single, same(turns.first));
    },
  );
}
